import argparse
from contextlib import ExitStack
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import time

from takeover_lab import BIN, CHROME, ROOT, child, invoke, pages, rows, wait_for

SOURCE = ROOT.parent / "ai-workspace/.work/input-source"
DRIVE = ROOT.parent / "ai-workspace/.work/drive"
FIXTURE = ROOT / ".work/ime-fixture"
ELECTRON = ROOT / ".work/electron-fixture/node_modules/electron/dist/Electron.app/Contents/MacOS/Electron"
PLACEMENTS = ("screen", "occlusion", "space-only", "sticky", "born-virtual")


def remove_profile(profile):
    for attempt in range(3):
        try:
            shutil.rmtree(profile)
            return
        except FileNotFoundError:
            if not profile.exists():
                return
            if attempt == 2:
                raise
            time.sleep(.1)


def browser(out, kind, link="same", variant=None, cross=False, covered=False, popup_x=None):
    out.mkdir()
    original = json.loads(subprocess.check_output([SOURCE, "state"]))
    with ExitStack() as stack:
        url = stack.enter_context(pages(out))
        if kind in ("chrome", "electron"):
            profile = out / "profile"
            stack.callback(remove_profile, profile)
            if kind == "electron":
                command = [ELECTRON, ROOT / "electron-ime.cjs", url, profile.resolve(), variant or "default"]
                if popup_x is not None:
                    command.append(str(popup_x))
            else:
                flags = ["--no-first-run", "--no-default-browser-check", "--disable-background-networking",
                         f"--user-data-dir={profile.resolve()}"]
                if variant:
                    flags.append("--" + variant)
                command = [CHROME, *flags, url + "?role=B"]
            app = stack.enter_context(child(out / "browser.log", *command))
            pid = app.pid
        else:
            if subprocess.run(["pgrep", "-x", "Safari"], capture_output=True).returncode == 0:
                raise RuntimeError("refusing to drive an existing Safari process")
            subprocess.run(["open", "-a", "Safari", url + ("?role=A" if cross else "?role=B")], check=True)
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

        def params(window, operation, role="-", name="-"):
            return ["matrix", str(pid), "Parachute Takeover " + window, operation, role, name]

        def matrix(log, window, operation, role="-", name="-"):
            return invoke(out / (log + ".jsonl"), BIN, *params(window, operation, role, name))

        try:
            if kind != "safari" or not cross:
                wait_for(page, lambda r: r["kind"] == "ready" and r["role"] == "B")
            if kind == "safari" and not cross:
                if matrix("new-window", "B", "new-window"):
                    raise RuntimeError("Safari new-window guard refused")
                time.sleep(.3)
                subprocess.run(["open", "-a", "Safari", url + "?role=A"], check=True)
            elif kind == "chrome":
                subprocess.run([CHROME, *flags, "--new-window", url + "?role=A"], check=True,
                               timeout=5, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            wait_for(page, lambda r: r["kind"] == "ready" and r["role"] == "A")
            if kind == "chrome":
                if invoke(out / "enable.jsonl", BIN, "enable", str(pid), "enhanced", timeout=7):
                    raise RuntimeError("Chrome runtime AX readiness failed")
            if kind != "safari":
                for window in ("A" if cross else "BA"):
                    if matrix("layout-" + window, window, "layout-covered" if covered else "layout"):
                        raise RuntimeError("layout failed")
            if cross:
                agent = stack.enter_context(child(out / "agent.jsonl", FIXTURE, "--background"))
                wait_for(out / "agent.jsonl", lambda r: r["kind"] == "ready")
            if matrix("focus", "A", "focus", "AXTextField", "Human draft"):
                if kind == "safari":
                    matrix("inventory-A", "A", "inventory")
                    matrix("inventory-B", "B", "inventory")
                raise RuntimeError("A AX focus failed")
            subprocess.run([SOURCE, "japanese"], check=True, capture_output=True)
            time.sleep(.7)
            if matrix("compose", "A", "compose"):
                raise RuntimeError("compose guard refused")
            marked = wait_for(page, lambda r: r["role"] == "A" and r["kind"] == "compositionupdate"
                              and r.get("compositionData") == "か")
            watch = out / "watch.jsonl"
            stack.enter_context(child(watch, BIN, *params("A", "watch")))
            baseline = wait_for(watch, lambda r: r["kind"] == "matrix-watch" and r["targetFocused"])
            if kind != "safari" and not cross:
                expected = [[40, 70, 800, 730], [85, 100, 700, 650]] if covered else [
                    [40, 100, 700, 650], [790, 100, 700, 650]]
                if [window[1:] for window in baseline["windows"]] != expected:
                    raise RuntimeError("AX layout did not settle to the comparison geometry")
            start = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            status = (invoke(out / "link.jsonl", BIN, "matrix", str(agent.pid), "Parachute IME B",
                             "press", "AXButton", "Fixture action") if cross else
                      matrix("link", "B", "press", "AXLink", "Fixture " + link + " tab"))
            time.sleep(.5)
            matrix("after", "A", "state")
            stop = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            confirm = matrix("confirm", "A", "confirm")
            time.sleep(.25)
            events = [r for r in rows(page) if r["received"] >= marked["received"]]
            human = sorted((r for r in events if r["role"] == "A"), key=lambda r: r["seq"])
            enter = next((r["seq"] for r in human if r.get("testKey") == "Enter"), float("inf"))
            early = [r["kind"] for r in human if r["seq"] < enter and r["kind"] in ("compositionend", "blur", "focusout")]
            confirmed = any(r["kind"] == "compositionend" and r["compositionData"] == "か" and r["seq"] > enter for r in human)
            interval = [r for r in rows(watch) if start <= r["t"] < stop]
            samples = [baseline] + [r for r in interval if r["kind"] == "matrix-watch"]
            keys = ("front", "focused", "role", "title", "pointer", "windows", "source")
            result = {"status": status, "confirm": confirm, "earlyHumanEvents": early, "confirmed": confirmed,
                      "samples": len(samples), "maxGapMs": round(max((b["t"] - a["t"] for a, b in zip(samples, samples[1:])), default=0) / 1e6, 2),
                      "changed": [k for k in keys if any(r.get(k) != baseline.get(k) for r in samples)],
                      "focusNotices": [r["name"] for r in interval if r["kind"] == "matrix-focus-notice"],
                      "inputSourceNotices": sum(r["kind"] == "matrix-input-source-notice" for r in interval),
                      "candidateWindowChanged": any(r["inputWindows"] != baseline["inputWindows"] for r in samples),
                      "destination": (any(r["kind"] == "swiftui-action" and r.get("role") == "B" for r in rows(out / "agent.jsonl"))
                                      if cross else any(r["role"] == "C" and r["kind"] == "ready" and r["received"] >= start for r in events))}
        except (RuntimeError, subprocess.SubprocessError) as error:
            result = {"error": str(error)}
        finally:
            subprocess.run([SOURCE, "restore", original["current"], str(int(original["parent"])),
                            str(int(original["palette"]))], check=True, capture_output=True)
        (out / "result.json").write_text(json.dumps(result) + "\n")
        print(kind, "link", result, flush=True)
        return result


def terminate(pid):
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        pass


def native(out, kind, cross):
    out.mkdir()
    original = json.loads(subprocess.check_output([SOURCE, "state"]))
    result = {}
    with ExitStack() as stack:
        def call(file, pid, title, op, role="-", label="-"):
            return invoke(out / (file + ".jsonl"), BIN, "matrix", str(pid), title, op, role, label)

        def pids():
            return set(map(int, subprocess.run(["pgrep", "-x", kind], text=True,
                                               capture_output=True).stdout.split()))

        try:
            titles = [f"ParachuteProbe-{out.name}-{role}" for role in "AB"]
            role = "AXTextArea" if kind == "TextEdit" else "AXTextField"
            before = pids()
            if kind == "TextEdit":
                files = [out / (title + ".txt") for title in titles]
                for file in files:
                    file.write_text("")
                if len(before) > 1:
                    raise RuntimeError("TextEdit PID not unique")
                subprocess.run(["open", "-a", kind, *(str(file.resolve()) for file in files)], check=True)
                deadline = time.monotonic() + 3
                while not (running := pids()) and time.monotonic() < deadline:
                    time.sleep(.1)
                if len(running) != 1:
                    raise RuntimeError("TextEdit PID not unique after opening synthetic documents")
                pid, = running
                for title in titles:
                    stack.callback(call, "close-" + title, pid, title, "close")
            else:
                if len(before) != 1:
                    raise RuntimeError("Finder PID not unique")
                pid, = before
                for title in reversed(titles):
                    folder = out / title
                    folder.mkdir()
                    subprocess.run(["open", "-a", kind, str(folder)], check=True)
                    time.sleep(.5)
                    stack.callback(call, "close-" + title, pid, title, "close")
                    if call("search-" + title, pid, title, "search"):
                        raise RuntimeError("Finder search setup refused")
            time.sleep(.5)
            if cross:
                agent = stack.enter_context(child(out / "agent.jsonl", FIXTURE, "--background"))
                wait_for(out / "agent.jsonl", lambda r: r["kind"] == "ready")
            a, b = titles
            if call("focus", pid, a, "focus", role):
                call("inventory", pid, a, "inventory")
                raise RuntimeError("native editor focus unavailable")
            subprocess.run([SOURCE, "japanese"], check=True, capture_output=True)
            time.sleep(.7)
            if call("compose", pid, a, "compose"):
                raise RuntimeError("native composition guard refused")
            watch = out / "watch.jsonl"
            stack.enter_context(child(watch, BIN, "matrix", str(pid), a, "watch", "-", "-"))
            baseline = wait_for(watch, lambda r: r.get("targetFocused"))
            call("before", pid, a, "state")
            if rows(out / "before.jsonl")[0].get("editorValue") != "か":
                raise RuntimeError("synthetic Japanese text not observed")
            t0 = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            status = (call("operation", agent.pid, "Parachute IME B", "press", "AXButton", "Fixture action")
                      if cross else call("operation", pid, b, "value", role))
            time.sleep(.35)
            call("after", pid, a, "state")
            t1 = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            cancel = call("cancel", pid, a, "cancel")
            time.sleep(.15)
            call("after-cancel", pid, a, "state")
            samples = [r for r in rows(watch) if r["kind"] == "matrix-watch" and t0 <= r["t"] <= t1]
            operation = rows(out / "operation.jsonl")
            post = rows(out / "after-cancel.jsonl")
            changed = [k for k in ("front", "focused", "role", "title", "pointer", "windows", "source")
                       if any(r.get(k) != baseline.get(k) for r in samples)]
            result = {"status": status, "cancel": cancel, "samples": len(samples), "changed": changed,
                      "markedRange": baseline.get("markedRange"),
                      "stillMarked": bool(samples) and (bool(baseline.get("markedRange", [0, 0])[1])
                          and all(r.get("markedRange") == baseline["markedRange"] for r in samples)
                          or cancel == 0 and bool(post) and post[0].get("editorValue") == ""),
                      "destination": (any(r["kind"] == "swiftui-action" and r.get("role") == "B" for r in rows(out / "agent.jsonl"))
                                      if cross else bool(operation) and operation[-1].get("value") == "sample1")}
        except (RuntimeError, subprocess.SubprocessError) as error:
            result = {"error": str(error)}
        finally:
            subprocess.run([SOURCE, "restore", original["current"], str(int(original["parent"])),
                            str(int(original["palette"]))], check=True, capture_output=True)
    (out / "result.json").write_text(json.dumps(result) + "\n")
    print(kind, "cross" if cross else "same-pid", result, flush=True)
    return result


def run(out, route, op, creation=None):
    out.mkdir()
    original = json.loads(subprocess.check_output([SOURCE, "state"]))
    with ExitStack() as stack:
        if route == "cross-app":
            url = stack.enter_context(pages(out))
            profile = out / "profile"
            stack.callback(remove_profile, profile)
            b = stack.enter_context(child(out / "browser.log", ELECTRON, ROOT / "electron-ime.cjs",
                                          url, profile.resolve(), "background"))
            wait_for(out / "page.jsonl", lambda r: r["kind"] == "ready" and r["role"] == "B")
        elif route == "different-pid":
            b = stack.enter_context(child(out / "b.jsonl", FIXTURE, "--background"))
            target = wait_for(out / "b.jsonl", lambda r: r["kind"] == "ready")
        fixture_args = ("--new-window", "key" if creation == "reassert" else creation) if creation else ()
        a = stack.enter_context(child(out / "a.jsonl", FIXTURE, *fixture_args))
        ready = wait_for(out / "a.jsonl", lambda r: r["kind"] == "ready")
        if route == "same-pid":
            b, target = a, ready

        def matrix(log, pid, window, mode, role="-", name="-"):
            return invoke(out / (log + ".jsonl"), BIN, "matrix", str(pid),
                          "Parachute IME " + window, mode, role, name)

        result = {}
        try:
            for attempt in range(4 if creation in PLACEMENTS else 1):
                if matrix(f"focus-{attempt}" if creation in PLACEMENTS else "focus",
                          a.pid, "A", "focus", "AXTextField") == 0:
                    break
                time.sleep(.25)
            else:
                raise RuntimeError("AX focus failed")
            subprocess.run([SOURCE, "japanese"], check=True, capture_output=True)
            time.sleep(.7)
            if matrix("compose", a.pid, "A", "compose"):
                raise RuntimeError("compose guard refused")
            marked = wait_for(out / "a.jsonl", lambda r: r["kind"] == "editor" and r["marked"] and r["text"] == "か")
            matrix("before", a.pid, "A", "state")
            now = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            if op in ("mouse", "key"):
                command = (["3", "same-click" if route == "same-pid" else "click"] if op == "mouse"
                           else ["3", "route-probe"] if route == "same-pid" else ["1", "combo"])
                args = [str(b.pid), str(target["b"]), str(a.pid), "Parachute IME B", "90", "150"]
                tail = (["plain"] if op == "mouse" and route == "same-pid"
                        else ["z"] if op == "key" and route == "different-pid" else [])
                result["status"] = invoke(out / "drive.jsonl", DRIVE, *command, *args, *tail)
            elif route == "cross-app":
                result["status"] = invoke(out / "operation.jsonl", BIN, "matrix", str(b.pid),
                                          "Parachute Takeover B", "press", "AXButton", "Fixture increment")
            elif creation == "reassert":
                with ThreadPoolExecutor(max_workers=1) as pool:
                    press = pool.submit(matrix, "operation", b.pid, "B", op, "AXButton")
                    wait_for(out / "a.jsonl", lambda r: r["kind"] == "created")
                    result["reassertStatus"] = matrix("reassert", a.pid, "A", "reassert")
                    result["status"] = press.result()
            else:
                result["status"] = matrix("operation", b.pid, "B", op,
                                          "AXButton" if op == "press" else "AXTextField")
            time.sleep(.3)
            matrix("after", a.pid, "A", "state")
            stop = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            if creation:
                before_confirm = rows(out / "a.jsonl")
                created = next((r for r in before_confirm if r["kind"] == "created"), {})
                created.update(next(({"order": r["order"]} for r in before_confirm
                                     if r["kind"] == "created-order"), {}))
                resigns = [r for r in before_confirm if r["kind"] == "a-resigned-key" and marked["t"] <= r["t"] < stop]
                result.update(created=created, aResigned=len(resigns))
                if creation in PLACEMENTS:
                    result["notifications"] = [r["kind"] for r in before_confirm
                                               if r["kind"].startswith("b-") and now <= r["t"] < stop]
                    result["placement"] = next((r for r in before_confirm if r["kind"] == "placement"), {})
            result["confirmStatus"] = matrix("confirm", a.pid, "A", "confirm")
            if result["confirmStatus"] == 0 and creation in PLACEMENTS:
                try:
                    wait_for(out / "a.jsonl", lambda r: r["kind"] == "editor" and r["t"] >= stop
                             and not r["marked"] and r["text"] == "か")
                except RuntimeError:
                    pass
            else:
                time.sleep(.15)
            human = rows(out / "a.jsonl")
            agent = human if a == b else rows(out / ("page.jsonl" if route == "cross-app" else "b.jsonl"))
            during = [r for r in human if r["kind"] == "editor" and marked["t"] <= r["t"] < stop]
            result.update(markedThroughout=bool(during) and all(r["marked"] for r in during),
                          markUnchanged=bool(during) and all(r["text"] == "か" for r in during),
                          keyThroughout=bool(during) and all(r["key"] == ready["a"] for r in during),
                          bEvents=[r["kind"] for r in agent if now <= r.get("received", r.get("t", 0)) < stop
                                   and r.get("role") == "B"],
                          confirmCleared=any(r["kind"] == "editor" and r["t"] >= stop
                                             and not r["marked"] and r["text"] == "か" for r in human))
            if creation:
                states = during + [r for r in human if r["kind"] in ("before-create", "after-create")]
                result.update(firstResponderThroughout=bool(states) and all(r["firstResponder"] for r in states),
                              environmentIntact=bool(states) and all(r["front"] == a.pid and r["pointer"] == marked["pointer"]
                                                                    for r in states),
                              markedImmediatelyAfter=next((r["marked"] for r in states if r["kind"] == "after-create"), None))
        except (RuntimeError, subprocess.SubprocessError) as error:
            result["error"] = str(error)
        finally:
            subprocess.run([SOURCE, "restore", original["current"], str(int(original["parent"])),
                            str(int(original["palette"]))], check=True, capture_output=True)
        (out / "result.json").write_text(json.dumps(result) + "\n")
        print(out.name, result, flush=True)
        return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--isolated-synthetic-vm", action="store_true", required=True)
    parser.add_argument("--control-only", action="store_true")
    parser.add_argument("--browser", choices=("chrome", "electron", "safari"))
    parser.add_argument("--link", choices=("same", "new"), default="same")
    parser.add_argument("--variant", choices=("process-per-site", "popup-pixel"))
    parser.add_argument("--popup-x", type=int)
    parser.add_argument("--cross-app", action="store_true")
    parser.add_argument("--native", choices=("Finder", "TextEdit"))
    parser.add_argument("--covered", action="store_true")
    parser.add_argument("--window-creation", action="store_true")
    parser.add_argument("--window-placement", choices=PLACEMENTS)
    args = parser.parse_args()
    if args.variant == "popup-pixel" and (args.browser != "electron" or args.link != "new"
                                         or args.cross_app or args.popup_x is None):
        parser.error("popup-pixel requires --browser electron --link new --popup-x X")
    if args.popup_x is not None and args.variant != "popup-pixel":
        parser.error("--popup-x requires popup-pixel")
    args.out.mkdir()
    if args.window_placement:
        original = json.loads(subprocess.check_output([SOURCE, "state"]))
        try:
            subprocess.run([SOURCE, "japanese"], check=True, capture_output=True)
            time.sleep(1)
            with ExitStack() as stack:
                if args.window_placement != "occlusion":
                    log = args.out / "display.jsonl"
                    stack.enter_context(child(log, ROOT / ".work/takeover-display", "--persistent"))
                    wait_for(log, lambda row: row["kind"] == "virtual")
                for i in range(1, 4):
                    result = run(args.out / f"{args.window_placement}-{i}", "same-pid", "press", args.window_placement)
                    expected = {"screen": "b-changed-screen", "occlusion": "b-changed-occlusion",
                                "sticky": "b-changed-screen"}.get(args.window_placement)
                    placement = result.get("placement", {})
                    reached = (placement.get("spaceCall") and placement.get("frameUnchanged")
                               and placement.get("spaces") != placement.get("beforeSpaces")
                               if args.window_placement == "space-only"
                               else result.get("created", {}).get("onVirtual") and result.get("created", {}).get("visible")
                               if args.window_placement == "born-virtual" else expected in result.get("notifications", []))
                    if (result.get("status") != 0 or result.get("confirmStatus") != 0 or result.get("aResigned") != 0
                            or not reached
                            or not all(result.get(key) for key in ("markedThroughout", "markUnchanged", "keyThroughout",
                                                                   "firstResponderThroughout", "environmentIntact", "confirmCleared"))):
                        break
        finally:
            subprocess.run([SOURCE, "restore", original["current"], str(int(original["parent"])),
                            str(int(original["palette"]))], check=True, capture_output=True)
        return
    if args.window_creation:
        original = json.loads(subprocess.check_output([SOURCE, "state"]))
        try:
            subprocess.run([SOURCE, "japanese"], check=True, capture_output=True)
            time.sleep(1)
            for mode in ("key", "front", "back", "below", "panel", "reassert"):
                for repetition in range(1, 4):
                    result = run(args.out / f"{mode}-{repetition}", "same-pid", "press", mode)
                    created = result.get("created", {})
                    if (result.get("status") != 0 or result.get("confirmStatus") != 0 or result.get("aResigned") != 0
                            or result.get("reassertStatus", 0) != 0
                            or not created.get("visible") or created.get("wid") not in created.get("order", [])
                            or not all(result.get(key) for key in ("markedThroughout", "markUnchanged", "keyThroughout",
                                                                   "firstResponderThroughout", "environmentIntact", "confirmCleared"))):
                        break
        finally:
            subprocess.run([SOURCE, "restore", original["current"], str(int(original["parent"])),
                            str(int(original["palette"]))], check=True, capture_output=True)
        return
    if args.native:
        for repetition in range(1, 4):
            result = native(args.out / f"native-{repetition}", args.native, args.cross_app)
            if not result.get("destination") or not result.get("stillMarked") or result.get("changed") or result.get("status"):
                break
        return
    if args.browser:
        for repetition in range(1, 4):
            result = browser(args.out / f"{args.browser}-{args.link}-{repetition}", args.browser,
                             args.link, args.variant, args.cross_app, args.covered, args.popup_x)
            if (not result.get("destination") or not result.get("confirmed") or result.get("earlyHumanEvents")
                    or result.get("changed") or result.get("focusNotices") or result.get("status") or result.get("confirm")):
                break
        return
    if args.control_only:
        run(args.out / "same-pid-press", "same-pid", "press")
        return
    if args.cross_app:
        for repetition in range(1, 4):
            result = run(args.out / f"swiftui-cross-{repetition}", "cross-app", "press")
            if (result.get("status") != 0 or "count" not in result.get("bEvents", [])
                    or not all(result.get(key) for key in ("markedThroughout", "markUnchanged", "keyThroughout", "confirmCleared"))):
                break
        return
    for route in ("same-pid", "different-pid"):
        for op in ("press", "value", "mouse", "key"):
            run(args.out / f"{route}-{op}", route, op)


if __name__ == "__main__":
    main()
