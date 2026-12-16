import argparse
import ctypes
import http.client
import json
import struct
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import urlsplit

from chrome_trial_preflight import Rejected, guarded_step, identity, loopback_port, require


CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"


def output(*args, allowed=(0,)):
    result = subprocess.run(tuple(map(str, args)), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                            text=True, timeout=5)
    require(result.returncode in allowed, "read-only observation failed or requires permission")
    return result.stdout


def process(pid):
    started = output("/bin/ps", "-p", pid, "-o", "lstart=").strip()
    require(started, "process not running")
    return dict(pid=pid, start=started)


def argv(pid):
    libc = ctypes.CDLL(None)
    mib = (ctypes.c_int * 3)(1, 49, pid)
    capacity = ctypes.c_size_t(int(output("/usr/sbin/sysctl", "-n", "kern.argmax")))
    data = ctypes.create_string_buffer(capacity.value)
    require(libc.sysctl(mib, len(mib), data, ctypes.byref(capacity), None, 0) == 0,
            "process argv unavailable")
    raw = data.raw[:capacity.value]
    count, = struct.unpack_from("=i", raw)
    separator = raw.index(b"\0", 4)
    return [item.decode() for item in raw[separator + 1:].lstrip(b"\0").split(b"\0")[:count]]


def browser_process(expected):
    candidates = output("/usr/bin/pgrep", "-x", "Google Chrome", allowed=(0, 1)).split()
    wanted = expected["chrome"]
    require(candidates == [str(wanted["pid"])],
            "expected exactly one Chrome browser, the disposable PID")
    current = process(wanted["pid"])
    require(identity(current) == identity(wanted), "wrong Chrome process identity")
    args = argv(current["pid"])
    require(args and args[0] == CHROME, "not the pinned Chrome executable")
    require(args.count("--user-data-dir=" + expected["profile"]) == 1
            and sum(arg == "--user-data-dir" or arg.startswith("--user-data-dir=")
                    for arg in args) == 1, "wrong or ambiguous --user-data-dir")
    root, profile = (Path(expected[key]) for key in ("disposable_root", "profile"))
    require(root.is_absolute() and profile.is_absolute() and root == root.resolve()
            and profile == profile.resolve() and root in profile.parents,
            "profile must be under the dedicated disposable root")
    return dict(current, argv=args)


def listener(port, pid, state):
    rows = output("/usr/sbin/lsof", "-nP", "-iTCP:" + str(port), "-sTCP:" + state,
                  "-FpPn", allowed=(0, 1)).splitlines()
    owners = set()
    current = None
    for row in rows:
        if row.startswith("p"):
            current = int(row[1:])
        if row == f"n127.0.0.1:{port}" or row.startswith(f"n127.0.0.1:{port}->"):
            owners.add(current)
    return owners == {pid}


def approved_browser_url(expected, chrome):
    port = loopback_port(expected["browser_socket"], "ws")
    require(listener(port, chrome["pid"], "LISTEN")
            and listener(port, chrome["pid"], "ESTABLISHED"),
            "no existing approved browser connection; no connection attempted")
    server = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
    try:
        server.request("GET", "/json/version")
        reply = server.getresponse()
        require(reply.status == 200, "browser identity discovery unavailable")
        url = json.loads(reply.read(65536)).get("webSocketDebuggerUrl")
    finally:
        server.close()
    require(url == expected["browser_socket"], "browser endpoint mismatch")
    return url


def collect(expected, inventory):
    chrome = browser_process(expected)
    browser_url = approved_browser_url(expected, chrome)
    relay = process(expected["relay"]["pid"])
    relay_url = expected["relay_listener"]
    relay_port = loopback_port(relay_url, "http")
    require(identity(relay) == identity(expected["relay"])
            and listener(relay_port, relay["pid"], "LISTEN"), "wrong relay listener owner")
    inventory_rows = json.loads(output(inventory, chrome["pid"]))

    def one(predicate):
        matches = [row for row in inventory_rows if predicate(row)]
        require(len(matches) == 1, "window or selected extension page unavailable or ambiguous")
        return matches[0]

    native, browser = [], []
    for target in expected["windows"]:
        row = one(lambda r: r["title"] == target["nonce"] and r["url"] == target["fixture_url"])
        native.append(dict(chrome, id=row["windowserver_id"], nonce=row["title"]))
        browser.append(dict(chrome, id=row["chrome_id"], nonce=row["title"]))
    page = one(lambda r: r["url"] == expected["options_url"])
    require(page["windowserver_id"] not in {w["id"] for w in native},
            "options page must have a distinct verified window")
    native.append(dict(chrome, id=page["windowserver_id"], nonce=page["title"]))
    require(browser_process(expected) == chrome and process(relay["pid"]) == relay
            and listener(relay_port, relay["pid"], "LISTEN")
            and listener(urlsplit(browser_url).port, chrome["pid"], "ESTABLISHED"),
            "process or socket changed during collection")
    return dict(chrome_browsers=[chrome], relay_process=relay, native_windows=native, browser_windows=browser,
                options_page=dict(chrome, url=page["url"], windowserver_id=page["windowserver_id"],
                                  window_nonce=page["title"], active_in_verified_window=True),
                browser_socket=dict(chrome, url=browser_url), relay_listener=dict(relay, url=relay_url))


def run_guarded(expected, inventory, action):
    try:
        return guarded_step(expected, lambda: collect(expected, inventory), action)
    except (subprocess.SubprocessError, http.client.HTTPException):
        raise Rejected("read-only observation failed") from None


def dispatch_fixture_command(expected, inventory, raw_command, send):
    try:
        command = json.loads(raw_command)
        require(command["op"] in ("park", "edit", "restore")
                and command["windowId"] == expected["windows"][1]["chrome_id"],
                "command is not addressed to fixture B")
    except Rejected:
        raise
    except (TypeError, ValueError, KeyError):
        raise Rejected("invalid fixture command") from None

    def dispatch():
        return send(raw_command, time.clock_gettime_ns(time.CLOCK_UPTIME_RAW))

    return run_guarded(expected, inventory, dispatch)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--expected", required=True)
    parser.add_argument("--inventory", type=Path, required=True)
    args = parser.parse_args()
    try:
        expected = json.load(sys.stdin) if args.expected == "-" else json.loads(Path(args.expected).read_text())
        run_guarded(expected, args.inventory.resolve(), lambda: None)
    except Rejected as error:
        parser.exit(1, f"REFUSED: {error}\n")
    except (ValueError, OSError):
        parser.exit(1, "REFUSED: unreadable expectations\n")
    print("MATCH: live ownership readback; no action dispatched")


if __name__ == "__main__":
    main()
