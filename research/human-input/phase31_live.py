import argparse
import functools
import http.server
import json
import os
from pathlib import Path
import secrets
import signal
import subprocess
import tempfile
import threading
import time

from phase31 import REGIONS
from run import CHROME, HERE, WORK, Page, build_binary, start_reading, stop


def cell(probe, display, did, app, arm, region, moves, repeat, output):
    token = secrets.token_hex(8)
    path = f"/?phase31={token}"
    rows = []
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Page, rows=rows))
    server.phase31_path = path
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}{path}"
    chrome = launcher = None
    text_pid = None
    log_rows = []
    status = 3
    directory = tempfile.TemporaryDirectory(prefix="phase31-", dir=WORK.resolve())
    try:
        root = Path(directory.name)
        if app == "Chrome":
            profile = f"--user-data-dir={root / 'profile'}"
            fixture = f"--app={url}"
            chrome = subprocess.Popen([str(CHROME), profile, fixture, "--no-first-run",
                "--no-default-browser-check", "--disable-sync", "--disable-background-networking",
                "--disable-extensions", "--window-size=920,520", "--window-position=200,350"],
                start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            pid = chrome.pid
            deadline = time.monotonic() + 12
            page = None
            while time.monotonic() < deadline and chrome.poll() is None:
                page = next((r for r in rows if r["kind"] == "ready" and r.get("fixture") == token), None)
                if page:
                    break
                time.sleep(.1)
            args = subprocess.run(["ps", "-ww", "-p", str(pid), "-o", "command="],
                capture_output=True, text=True).stdout.split()
            gates = {"spawnedPid": chrome.poll() is None, "dedicatedProfile": profile in args,
                     "fixtureArgument": fixture in args, "fixtureCallback": page is not None}
            identity = f"Parachute Human Input Fixture {token}"
        else:
            absent = subprocess.run(["pgrep", "-x", "TextEdit"], capture_output=True).returncode == 1
            gates = {"noExistingTextEdit": absent, "spawnedPid": False}
            if absent:
                doc = root / "Phase 31 disposable.txt"
                doc.write_text("Start marker alpha bravo charlie end")
                launcher = subprocess.Popen([str(probe), "--phase31-textedit", str(doc.resolve())],
                    text=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
                candidate = launcher.stdout.readline().strip()
                if candidate.isdecimal():
                    pid = text_pid = int(candidate)
                    gates["spawnedPid"] = launcher.poll() is None
                identity = str(doc.resolve())
            page = {}
        gates["displayOwnerAlive"] = display.poll() is None
        if page:
            page = {key: page[key] for key in ("viewport", "outer", "start", "end", "phase31Follow", "ime")}
        log_rows.append({"kind": "phase31-runner-gate", **gates})
        if all(gates.values()):
            config = root / "probe.json"
            config.write_text(json.dumps({"mode": "phase31-live", "pid": pid, "display": did,
                "displayOwner": display.pid, "text": app == "TextEdit", "identity": identity,
                "page": page, "arm": arm, "region": region, "moves": moves}))
            result = subprocess.run([str(probe), str(config)], capture_output=True, text=True, timeout=20)
            status = result.returncode
            log_rows.extend(json.loads(line) for line in result.stdout.splitlines())
            time.sleep(.15)
    finally:
        if text_pid and launcher.poll() is None:
            try:
                os.kill(text_pid, signal.SIGTERM)
                launcher.wait(timeout=2)
            except ProcessLookupError:
                pass
            except subprocess.TimeoutExpired:
                pass
        stop(launcher)
        stop(chrome, tree=True)
        directory.cleanup()
        server.shutdown()
        server.server_close()
        data = {"app": app, "arm": arm, "region": region, "moves": moves, "repeat": repeat,
                "status": status, "probe": log_rows, "dom": [r for r in rows if r["kind"] != "ready"]}
        output.write(json.dumps(data) + "\n")
        output.flush()
        print(f"{app} {arm} {region} moves={moves} repeat={repeat}: exit={status}", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", choices=("Chrome", "TextEdit"), action="append")
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--ime", action="store_true")
    args = parser.parse_args()
    probe = WORK / "phase31-probe"
    helper = WORK / "phase31-display"
    build_binary(HERE / "Probe.mm", probe, ["AppKit", "Carbon", "CoreServices", "ScreenCaptureKit", "CoreMedia", "CoreVideo"])
    build_binary(HERE.parent / "concurrent-window-control" / "VirtualDisplay.mm", helper, ["AppKit"])
    display = subprocess.Popen([str(helper), "--persistent"], text=True, stdout=subprocess.PIPE)
    try:
        info = start_reading(display).get(timeout=6)
        if not info or info.get("kind") != "virtual":
            raise RuntimeError("Phase 31 virtual display did not start")
        with args.output.open("x") as output:
            for app in args.app or ("Chrome", "TextEdit"):
                if args.ime and app != "Chrome":
                    continue
                arms = [("ime", None, False)] if args.ime else [
                    (arm, region, moves) for moves in (True, False)
                    for arm, regions in (("solo", (None,)), ("local", REGIONS), ("normal", REGIONS))
                    for region in regions
                ]
                for arm, region, moves in arms:
                    for repeat in range(1, args.repeats + 1):
                        cell(probe, display, info["did"], app, arm, region, moves, repeat, output)
    finally:
        stop(display)


if __name__ == "__main__":
    main()
