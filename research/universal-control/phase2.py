import argparse
import json
from pathlib import Path
import subprocess
import time
import uuid

from harness import (WORK, capture, continuity, emit, engine, find_node,
                     human_fixture, page, read_log, wait_for, window)

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"


def state(output, commands):
    for command in commands:
        log = output / f"{command}.jsonl"
        with human_fixture(log, "eventprobe") as (proc, ready, marked):
            if not ready or not marked:
                emit(f"fixture/{command}", setup="failed to establish key and mark")
                continue
            start = len(read_log(log))
            proc.stdin.write(f"{command}\n".encode())
            proc.stdin.flush()
            complete = "scoped-text" if command == "scoped-text" else "pid-readback"
            wait_for(lambda: proc.poll() is not None or any(
                row["event"] in {complete, "pid-refused"} for row in read_log(log)[start:]
            ), 2.0)
            time.sleep(0.25)
            records = read_log(log)[start:]
            emit(f"fixture/{command}", windows=ready, human=continuity(records), exit=proc.poll(),
                 events=[event for event in records if event["event"] != "human"])


def browser(output, owner, argv):
    log = output / "human.jsonl"
    journal = output / "journal"
    journal.mkdir(mode=0o700)
    profile = output / "profile"
    profile.mkdir(mode=0o700)
    with page() as (url, events, _), (output / "browser.log").open("w") as browser_log:
        cmd = [part.replace("{url}", url).replace("{profile}", str(profile)) for part in argv]
        with subprocess.Popen(cmd, stdout=browser_log, stderr=browser_log) as proc:
            try:
                target = wait_for(lambda: window(owner, "Universal Control Canvas"), 20)
                if not target or not wait_for(lambda: any(row["event"] == "ready" for row in events)):
                    emit(owner, setup="window or page ready not reached", window=target, process=proc.poll())
                    return
                with human_fixture(log, "appkit") as (_, _, marked):
                    if not marked:
                        emit(owner, setup="marked-text gate not reached")
                        return
                    inspection = engine(journal, target, "inspect")
                    (output / "ax.json").write_text(json.dumps(inspection, indent=2))
                    button = find_node(inspection, "AXButton", "Count")
                    name = {"role": "AXButton", "name": "Count"}
                    coordinate = {"x": button["x"], "y": button["y"]} if button and button.get("x") is not None else None
                    ops = [
                        ("button/name", "click", {"element": name}),
                        ("button/coordinate", "click", {"element": coordinate}),
                        ("text", "replaceText", {"element": {"role": "AXTextField", "name": "Editor"}, "text": "雪😀"}),
                        ("selection", "selectText", {"element": {"role": "AXTextField", "name": "Editor"},
                                                    "selection": {"location": 1, "length": 2}}),
                        ("canvas", "click", {"element": {"role": "AXImage", "name": "Canvas"}}),
                    ]
                    for label, op, request in ops:
                        if request["element"] is None:
                            emit(f"{owner}/{label}", outcome="not sent: coordinate anchor missing")
                            continue
                        start = len(read_log(log))
                        before = len(events)
                        pixels = {}
                        if label.startswith("button"):
                            a = capture(target, output / f"{label.replace('/', '-')}-before.png")
                            b = capture(target, output / f"{label.replace('/', '-')}-idle.png")
                            pixels["idleStable"] = a == b if a and b else None
                        response = engine(journal, target, op, id=str(uuid.uuid4()), **request)
                        if label.startswith("button"):
                            c = capture(target, output / f"{label.replace('/', '-')}-after.png")
                            pixels["changed"] = b != c if b and c else None
                        emit(f"{owner}/{label}", target=target, engine=response, pixels=pixels,
                             internal=events[before:], human=continuity(read_log(log)[start:]))
            finally:
                if proc.poll() is None:
                    proc.terminate()


def automation(output, variant):
    suffix = uuid.uuid4().hex[:8]
    with page() as (url, events, _):
        proc = None
        try:
            if variant == "chrome":
                profile = output / "profile"
                owner, title, canary = "Google Chrome", "Universal Control Canvas", url
                proc = subprocess.Popen(
                    [CHROME, f"--user-data-dir={profile}", "--no-first-run", url],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                )
            elif variant == "safari":
                owner, title, canary = "Safari", "Universal Control Canvas", url
                subprocess.run(["open", "-a", owner, url], check=True)
            else:
                owner = "TextEdit" if variant == "textedit" else "Finder"
                title = f"Parachute AE {suffix}"
                item = output / title
                if variant == "textedit":
                    item = item.with_suffix(".txt")
                    item.write_text("Synthetic Apple Event canary\n")
                    canary = item.name
                else:
                    item.mkdir()
                    (item / "Synthetic.txt").write_text("Synthetic Apple Event canary\n")
                    canary = str(item)
                subprocess.run(["open", "-a", owner, item], check=True)
            target = wait_for(lambda: window(owner, title), 15)
            if not target:
                emit(f"{owner}/apple-event", setup="target window not identified")
                return
            if variant == "chrome":
                emit(f"{owner}/debug-endpoint", explicitDebugLaunch=False,
                     endpointPublished=(profile / "DevToolsActivePort").exists())
            log = output / "human.jsonl"
            with human_fixture(log, "appkit") as (_, _, marked):
                if not marked:
                    emit(f"{owner}/apple-event", setup="marked-text gate not reached")
                    return
                start, before = len(read_log(log)), len(events)
                probe = subprocess.run([WORK / "automation-probe", variant, str(target["pid"]), canary],
                                       capture_output=True, text=True, timeout=15)
                result = json.loads(probe.stdout) if probe.returncode == 0 else {"exit": probe.returncode, "error": probe.stderr}
                time.sleep(0.3)
                filesystem = None
                if variant == "finder":
                    renamed = item / "Renamed.txt"
                    filesystem = renamed.is_file() and not (item / "Synthetic.txt").exists() and (
                        renamed.read_text() == "Synthetic Apple Event canary\n"
                    )
                emit(f"{owner}/apple-event", target=target, result=result, filesystem=filesystem,
                     internal=events[before:], human=continuity(read_log(log)[start:]))
        finally:
            if proc is not None and proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)


def chrome_startup(output):
    with page() as (url, events, _):
        normal = output / "normal"
        cold = output / "cold"
        extension = output / "extension"
        extension.mkdir()
        manifest = {"manifest_version": 3, "name": "Synthetic canary", "version": "1.0.0",
                    "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["canary.js"]}]}
        (extension / "manifest.json").write_text(json.dumps(manifest))
        (extension / "canary.js").write_text(
            f"if (location.href === {json.dumps(url)}) "
            "fetch('event', {method:'POST', body:JSON.stringify({event:'extension-canary'})});\n"
        )
        base = [CHROME, "--no-first-run"]
        debug = ["--remote-debugging-address=127.0.0.1", "--remote-debugging-port=0"]
        with (output / "chrome.log").open("w") as log, subprocess.Popen(
            [*base, f"--user-data-dir={normal}", f"--load-extension={extension}", url], stdout=log, stderr=log
        ) as proc:
            try:
                ready = wait_for(lambda: any(row["event"] == "ready" for row in events))
                extension_ran = wait_for(lambda: any(row["event"] == "extension-canary" for row in events), 2)
                extension_errors = [line for line in (output / "chrome.log").read_text().splitlines()
                                    if "--load-extension" in line]
                emit("chrome/startup-extension", pageReady=bool(ready), extensionRan=bool(extension_ran),
                     browserErrors=extension_errors)
                human_log = output / "human.jsonl"
                with human_fixture(human_log, "appkit") as (_, _, marked):
                    if not marked or not ready:
                        emit("chrome/warm-debug", setup="no verified human mark or page")
                    else:
                        start = len(read_log(human_log))
                        completed = subprocess.run([*base, f"--user-data-dir={normal}", *debug, "--no-startup-window"],
                                                   stdout=log, stderr=log, timeout=8)
                        time.sleep(0.4)
                        emit("chrome/warm-debug", reentryExit=completed.returncode, originalAlive=proc.poll() is None,
                             endpointPublished=(normal / "DevToolsActivePort").exists(),
                             human=continuity(read_log(human_log)[start:]))
            finally:
                proc.terminate()
        with (output / "cold.log").open("w") as log, subprocess.Popen(
            [*base, f"--user-data-dir={cold}", *debug, url], stdout=log, stderr=log
        ) as proc:
            try:
                active = wait_for(lambda: (cold / "DevToolsActivePort").is_file())
                emit("chrome/cold-debug", independentProfile=True, endpointPublished=bool(active))
            finally:
                proc.terminate()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("mode", choices=["state", "skylight", "browser", "automation", "chrome-startup"])
    parser.add_argument("parameters", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir()
    if args.mode == "state":
        state(output, ["scoped-text", "pid-session", "pid-private", "pid-key"])
    elif args.mode == "skylight":
        state(output, ["skylight-key", "skylight-focus-key", "skylight-mouse"])
    elif args.mode == "browser":
        owner, *command = args.parameters
        browser(output, owner, command)
    elif args.mode == "automation":
        variant, = args.parameters
        automation(output, variant)
    else:
        chrome_startup(output)


if __name__ == "__main__":
    main()
