import argparse
import json
import sys
from pathlib import Path
from urllib.parse import urlsplit


class Rejected(ValueError):
    pass


def require(ok, reason):
    if not ok:
        raise Rejected(reason)


def identity(row):
    return row["pid"], row["start"]


def loopback_port(endpoint, scheme):
    parsed = urlsplit(endpoint)
    require(parsed.scheme == scheme and parsed.hostname == "127.0.0.1"
            and parsed.netloc == f"127.0.0.1:{parsed.port}"
            and not (parsed.query or parsed.fragment), "invalid loopback endpoint")
    return parsed.port


def verify(expected, observed):
    chrome, relay = expected["chrome"], expected["relay"]
    require(all(type(p["pid"]) is int and p["pid"] > 0 and p["start"]
                for p in (chrome, relay)) and chrome["pid"] != relay["pid"],
            "unidentified processes")
    browsers = observed["chrome_browsers"]
    require(len(browsers) == 1 and identity(browsers[0]) == identity(chrome),
            "expected exactly one Chrome browser, the disposable PID")
    require(identity(observed["relay_process"]) == identity(relay), "wrong relay process")

    root, profile = (Path(expected[key]) for key in ("disposable_root", "profile"))
    require(root.is_absolute() and profile.is_absolute()
            and root == root.resolve() and profile == profile.resolve()
            and root in profile.parents, "profile must be under the dedicated disposable root")
    args = iter(browsers[0]["argv"][1:])
    profiles = []
    for arg in args:
        if arg == "--user-data-dir":
            profiles.append(next(args, None))
        elif arg.startswith("--user-data-dir="):
            profiles.append(arg.split("=", 1)[1])
    require(profiles == [str(profile)], "wrong or ambiguous --user-data-dir")

    require(len(expected["windows"]) == 2, "expected A and B")
    require(all(len({w[k] for w in expected["windows"]}) == 2
                for k in ("windowserver_id", "chrome_id", "nonce")), "A and B must be distinct")
    for wanted in expected["windows"]:
        require(all(type(wanted[k]) is int and wanted[k] > 0
                    for k in ("windowserver_id", "chrome_id")) and wanted["nonce"],
                "invalid target window")
        native = [w for w in observed["native_windows"] if w["id"] == wanted["windowserver_id"]]
        browser = [w for w in observed["browser_windows"] if w["id"] == wanted["chrome_id"]]
        require(len(native) == len(browser) == 1
                and all(identity(rows[0]) == identity(chrome)
                        and rows[0]["nonce"] == wanted["nonce"] for rows in (native, browser)),
                "window-ID/PID correlation failed")

    page = observed["options_page"]
    require(identity(page) == identity(chrome) and page["url"] == expected["options_url"]
            and page["active_in_verified_window"] is True, "wrong or inactive extension page")
    window = [w for w in observed["native_windows"] if w["id"] == page["windowserver_id"]]
    require(len(window) == 1 and identity(window[0]) == identity(chrome)
            and window[0]["nonce"] == page["window_nonce"] and page["window_nonce"],
            "extension page does not match its native window")
    options = urlsplit(page["url"])
    require(options.scheme == "chrome-extension" and len(options.netloc) == 32
            and all("a" <= c <= "p" for c in options.netloc)
            and options.path == "/options.html" and not (options.query or options.fragment),
            "invalid options URL")

    for key, scheme, process in (("browser_socket", "ws", chrome), ("relay_listener", "http", relay)):
        target = expected[key]
        seen = observed[key]
        require(loopback_port(target, scheme) is not None and seen["url"] == target
                and identity(seen) == identity(process), f"wrong {key} owner or endpoint")
        path = urlsplit(target).path
        require(path in ("", "/") if scheme == "http" else
                path.startswith("/devtools/browser/") and len(path.split("/")) == 4
                and bool(path.split("/")[-1]), "unexpected endpoint path")


def guarded_step(expected, observe, step):
    try:
        verify(expected, observe())
    except Rejected:
        raise
    except (KeyError, TypeError, ValueError, AttributeError, OSError):
        raise Rejected("incomplete or unreadable ownership proof") from None
    return step()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", required=True)
    args = parser.parse_args()
    try:
        packet = json.load(sys.stdin) if args.dry_run == "-" else json.loads(Path(args.dry_run).read_text())
        guarded_step(packet["expected"], lambda: packet["observed"], lambda: None)
    except Rejected as error:
        parser.exit(1, f"REFUSED: {error}\n")
    except (OSError, ValueError, KeyError, TypeError):
        parser.exit(1, "REFUSED: unreadable evidence\n")
    print("MATCH: dry-run only; no Chrome or relay action dispatched")


if __name__ == "__main__":
    main()
