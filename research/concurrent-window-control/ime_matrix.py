import argparse
from contextlib import ExitStack
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import time

from takeover_lab import BIN, ROOT, child, invoke, pages, rows, wait_for

SOURCE = ROOT.parent / "ai-workspace/.work/input-source"
DRIVE = ROOT.parent / "ai-workspace/.work/drive"
FIXTURE = ROOT / ".work/ime-fixture"
ELECTRON = ROOT / ".work/electron-fixture/node_modules/electron/dist/Electron.app/Contents/MacOS/Electron"


def browser(out, kind):
    out.mkdir()
    original = json.loads(subprocess.check_output([SOURCE, "state"]))
    with ExitStack() as stack:
        url = stack.enter_context(pages(out))
        if kind == "electron":
            profile = out / "profile"
            stack.callback(lambda: shutil.rmtree(profile) if profile.is_dir() else None)
            app = stack.enter_context(child(out / "browser.log", ELECTRON, ROOT / "electron-ime.cjs", url, profile.resolve()))
            pid = app.pid
        else:
            if subprocess.run(["pgrep", "-x", "Safari"], capture_output=True).returncode == 0:
                raise RuntimeError("refusing to drive an existing Safari process")
            subprocess.run(["open", "-a", "Safari", url + "?role=B"], check=True)
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                pids = subprocess.run(["pgrep", "-x", "Safari"], capture_output=True, text=True).stdout.split()
                if len(pids) == 1:
                    pid = int(pids[0])
                    stack.callback(lambda: terminate(pid))
                    break
                time.sleep(.1)
            else:
                raise RuntimeError("new Safari process not found")
        page = out / "page.jsonl"

        def matrix(log, window, operation, role="-", name="-"):
            return invoke(out / (log + ".jsonl"), BIN, "matrix", str(pid),
                          "Parachute Takeover " + window, operation, role, name)

        try:
            wait_for(page, lambda r: r["kind"] == "ready" and r["role"] == "B")
            if kind == "safari":
                subprocess.run(["open", "-a", "Safari", url + "?role=A"], check=True)
            wait_for(page, lambda r: r["kind"] == "ready" and r["role"] == "A")
            matrix("focus", "A", "focus", "AXTextField", "Human draft")
            subprocess.run([SOURCE, "japanese"], check=True, capture_output=True)
            time.sleep(.7)
            if matrix("compose", "A", "compose"):
                raise RuntimeError("compose guard refused")
            marked = wait_for(page, lambda r: r["role"] == "A" and r["kind"] == "compositionupdate"
                              and r.get("compositionData") == "か")
            matrix("before", "A", "state")
            status = matrix("link", "B", "press", "AXLink", "Fixture same tab")
            time.sleep(.5)
            matrix("after", "A", "state")
            stop = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            confirm = matrix("confirm", "A", "confirm")
            time.sleep(.2)
            events = [r for r in rows(page) if r["received"] >= marked["received"]]
            early = [r["kind"] for r in events if r["role"] == "A" and r["received"] < stop
                     and r["kind"] in ("compositionend", "blur", "focusout")]
            result = {"status": status, "confirm": confirm, "earlyHumanEvents": early,
                      "destination": any(r["role"] == "C" and r["kind"] == "ready" for r in events)}
        except (RuntimeError, subprocess.SubprocessError) as error:
            result = {"error": str(error)}
        finally:
            subprocess.run([SOURCE, "restore", original["current"], str(int(original["parent"])),
                            str(int(original["palette"]))], check=True, capture_output=True)
        (out / "result.json").write_text(json.dumps(result) + "\n")
        print(kind, "link", result, flush=True)


def terminate(pid):
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        pass


def run(out, route, op):
    out.mkdir()
    original = json.loads(subprocess.check_output([SOURCE, "state"]))
    with ExitStack() as stack:
        if route == "different-pid":
            b = stack.enter_context(child(out / "b.jsonl", FIXTURE, "--background"))
            target = wait_for(out / "b.jsonl", lambda r: r["kind"] == "ready")
        a = stack.enter_context(child(out / "a.jsonl", FIXTURE))
        ready = wait_for(out / "a.jsonl", lambda r: r["kind"] == "ready")
        if route == "same-pid":
            b, target = a, ready

        def matrix(log, pid, window, mode, role="-", name="-"):
            return invoke(out / (log + ".jsonl"), BIN, "matrix", str(pid),
                          "Parachute IME " + window, mode, role, name)

        result = {}
        try:
            if matrix("focus", a.pid, "A", "focus", "AXTextField"):
                raise RuntimeError("AX focus failed")
            subprocess.run([SOURCE, "japanese"], check=True, capture_output=True)
            time.sleep(.7)
            if matrix("compose", a.pid, "A", "compose"):
                raise RuntimeError("compose guard refused")
            marked = wait_for(out / "a.jsonl", lambda r: r["kind"] == "editor" and r["marked"])
            matrix("before", a.pid, "A", "state")
            now = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            if op in ("mouse", "key"):
                command = (["3", "same-click" if route == "same-pid" else "click"] if op == "mouse"
                           else ["3", "route-probe"] if route == "same-pid" else ["1", "combo"])
                args = [str(b.pid), str(target["b"]), str(a.pid), "Parachute IME B", "90", "150"]
                tail = (["plain"] if op == "mouse" and route == "same-pid"
                        else ["z"] if op == "key" and route == "different-pid" else [])
                result["status"] = invoke(out / "drive.jsonl", DRIVE, *command, *args, *tail)
            else:
                result["status"] = matrix("operation", b.pid, "B", op,
                                          "AXButton" if op == "press" else "AXTextField")
            time.sleep(.3)
            matrix("after", a.pid, "A", "state")
            stop = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            result["confirmStatus"] = matrix("confirm", a.pid, "A", "confirm")
            time.sleep(.15)
            human = rows(out / "a.jsonl")
            agent = human if a == b else rows(out / "b.jsonl")
            during = [r for r in human if r["kind"] == "editor" and marked["t"] <= r["t"] < stop]
            result.update(markedThroughout=bool(during) and all(r["marked"] for r in during),
                          markUnchanged=bool(during) and all(r["text"] == "か" for r in during),
                          keyThroughout=bool(during) and all(r["key"] == ready["a"] for r in during),
                          bEvents=[r["kind"] for r in agent if now <= r["t"] < stop
                                   and r.get("role") == "B"],
                          confirmCleared=any(r["kind"] == "editor" and r["t"] >= stop
                                             and not r["marked"] and r["text"] == "か" for r in human))
        except (RuntimeError, subprocess.SubprocessError) as error:
            result["error"] = str(error)
        finally:
            subprocess.run([SOURCE, "restore", original["current"], str(int(original["parent"])),
                            str(int(original["palette"]))], check=True, capture_output=True)
        (out / "result.json").write_text(json.dumps(result) + "\n")
        print(out.name, result, flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--isolated-synthetic-vm", action="store_true", required=True)
    parser.add_argument("--control-only", action="store_true")
    parser.add_argument("--browser", choices=("electron", "safari"))
    args = parser.parse_args()
    args.out.mkdir()
    if args.browser:
        browser(args.out / args.browser, args.browser)
        return
    if args.control_only:
        run(args.out / "same-pid-press", "same-pid", "press")
        return
    for route in ("same-pid", "different-pid"):
        for op in ("press", "value", "mouse", "key"):
            run(args.out / f"{route}-{op}", route, op)


if __name__ == "__main__":
    main()
