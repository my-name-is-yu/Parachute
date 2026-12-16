import argparse
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
from pathlib import Path
from runpy import run_path
import shutil
import subprocess
import threading
import time

HERE = Path(__file__).resolve().parent
relay = run_path(str(HERE.parent / "run.py"))
lab, BIN = relay["lab"], relay["BIN"]
NATIVE = HERE.parent / ".work/video-probe"
HTML = (HERE / "video-fixture.html").read_bytes()
CASES = ("covered", "partial", "virtual", "minimized", "separate-covered", "diagnostic-covered", "timer-covered")
CDP_GESTURES = ("ws-virtual", "ws-covered")
GESTURES = ("ax-gesture", "pid-gesture", "hid-gesture", *CDP_GESTURES)


def now():
    return time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path == "/reset":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(str(self.server.generation).encode())
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(HTML)

    def do_POST(self):
        size = int(self.headers.get("Content-Length", 0))
        if self.path != "/event" or not 0 < size < 2048:
            self.send_error(400)
            return
        row = json.loads(self.rfile.read(size))
        row["t"] = now()
        with self.server.lock, self.server.log.open("a") as out:
            out.write(json.dumps(row) + "\n")
        self.send_response(204)
        self.end_headers()


def wait_for(check, description, seconds=15):
    until = time.monotonic() + seconds
    while time.monotonic() < until:
        if result := check():
            return result
        time.sleep(.1)
    raise RuntimeError("not ready: " + description)


def rows(path):
    return lab.rows(path)


def command(*args, timeout=10):
    return subprocess.check_output(args, text=True, timeout=timeout)


def cdp(port, op, role, *args):
    return command("node", HERE / "video-cdp.mjs", port, op, role, *map(str, args))


def windows():
    return json.loads(command(NATIVE, "windows"))


def chosen(snapshot, title, pid):
    return next((w for w in snapshot["rows"]
                 if w.get("kCGWindowName") == title and w["kCGWindowOwnerPID"] == pid), None)


def geometry(snapshot, a, b):
    relevant = [w for w in snapshot["rows"] if w["kCGWindowNumber"] in (a, b)]
    if len(relevant) != 2:
        raise RuntimeError("A or B is not listed")
    w = {item["kCGWindowNumber"]: item for item in relevant}
    def edges(wid):
        r = w[wid]["kCGWindowBounds"]
        return r["X"], r["Y"], r["X"] + r["Width"], r["Y"] + r["Height"]
    a_left, a_top, a_right, a_bottom = edges(a)
    b_left, b_top, b_right, b_bottom = edges(b)
    overlap = max(0, min(a_right, b_right)-max(a_left, b_left)) * max(0, min(a_bottom,b_bottom)-max(a_top,b_top))
    return dict(front=snapshot["front"], aAboveB=relevant[0]["kCGWindowNumber"] == a,
                visibleB=w[b].get("kCGWindowIsOnscreen", False), samePID=w[a]["kCGWindowOwnerPID"] == w[b]["kCGWindowOwnerPID"],
                covered=overlap / ((b_right-b_left) * (b_bottom-b_top)), frames={i: w[i]["kCGWindowBounds"] for i in (a,b)})


def content(port, role, frame):
    viewport = json.loads(cdp(port, "viewport", role))
    return (frame["X"], frame["Y"] + frame["Height"] - viewport["height"], viewport["width"], viewport["height"])


def gesture_trial(out, route, layout, a, b, pid, port, target_url, display, stack, approved=None):
    host_log = out / "host.jsonl"
    ws = route in CDP_GESTURES
    flags = []
    if approved:
        host_log, host, ax, ay, target, page, human_mode = approved
    elif ws:
        flags += ["--chrome-cdp-ws", "--cdp-ws-test-launch-endpoint",
                  f"--cdp-port-file={out / 'b-profile/DevToolsActivePort'}", f"--cdp-target-url={target_url}"]
        if route == "ws-virtual":
            flags += ["--cdp-ws-native-video"]
    if not approved:
        stack.enter_context(lab.child(host_log, BIN, "generic", str(b), f"--reuse-display={display['id']}",
                                      "--intent-trace", "--video-freshness", *flags))
        host = lab.wait_for(host_log, lambda r: r["kind"] == "lab-ready")
        ax, ay, _, _ = content(port, "A", layout["frames"][a])
    if ws and not approved:
        command(NATIVE, "focus", str(ax + 320), str(ay + 27))
        ready_kind = "cdp-ws-attached" if route == "ws-virtual" else "cdp-proxy-frame"
        wait_for(lambda: any(r["kind"] == ready_kind for r in rows(host_log)), ready_kind, 14)
    if route != "ws-covered":
        lab.wait_for(host_log, lambda r: r["kind"] == "video-frame")
    watch = out / "watch.jsonl"
    stack.enter_context(lab.child(watch, BIN, "watch", str(pid), str(host["pid"]), "Parachute Takeover A"))
    if not approved:
        command(NATIVE, "focus", str(ax + 72), str(ay + 27))
    baseline = lab.wait_for(watch, lambda r: r["kind"] == "watch" and r["aFocused"])
    if not approved:
        target = content(port, "B", layout["frames"][b])
    if route in ("ax-gesture", "ws-virtual"):
        frame = layout["frames"][b]
        px, py, pw, ph = host["content"]
        rect = (px, py + (target[1]-frame["Y"])*ph/frame["Height"],
                pw*target[2]/frame["Width"], ph*target[3]/frame["Height"])
        dest_pid, wid = host["pid"], host["wid"]
    elif route == "ws-covered":
        dest_pid, wid, rect = host["pid"], host["wid"], host["content"]
    else:
        dest_pid, wid, rect = (pid if route == "pid-gesture" else 0), b, target
    capture = out / "proxy.jsonl"
    with lab.child(capture, NATIVE, "proxy", str(host["wid"]), "5", out / "proxy") as video:
        lab.wait_for(capture, lambda r: r["kind"] == "screenshot" and "colors" in r)
        start = now()
        status = lab.invoke(out / "driver.jsonl", NATIVE, "drive", str(dest_pid), str(wid),
                            *map(str, (*rect, ax+(320 if approved else 72), ay+27)),
                            *((human_mode,) if approved else ()), timeout=6)
        time.sleep(.75)
        end = now()
        video.wait(timeout=6)
    events = [r for r in rows(page if approved else out / "page.jsonl") if start <= r["t"] <= end]
    samples = [r for r in rows(watch) if r["kind"] == "watch" and start <= r["t"] <= end]
    posts = rows(out / "driver.jsonl")
    b_pointer = sorted((r for r in events if r["role"] == "B" and r["kind"] == "pointer"),
                       key=lambda r: r["seq"])
    b_path = [r for r in b_pointer if r["type"] in ("pointermove","pointerdown","pointerup")]
    sent = [r for r in posts if r["actor"] == "agent" and r["kind"] == "post"]
    types = {5:"pointermove", 1:"pointerdown", 6:"pointermove", 2:"pointerup"}
    expected = [(types[r["type"]], (r["x"]-rect[0])*target[2]/rect[2],
                 (r["y"]-rect[1])*target[3]/rect[3]) for r in sent]
    paired = list(zip(expected,b_path))
    errors = [round(math.hypot(x-r["x"], y-r["y"]), 2)
              for (type_,x,y),r in paired if type_ == r["type"]]
    a_pointer = [r for r in events if r["role"] == "A" and r["kind"] == "pointer"]
    human_posts = [r for r in posts if r["actor"] == "human" and r["kind"] == "post"]
    def near(event, frame, post):
        return math.hypot(event["x"]+frame[0]-post["x"], event["y"]+frame[1]-post["y"]) <= 4
    agent_leak = [r for r in a_pointer if any(near(r, (ax,ay), post) for post in sent)]
    human_leak = [r for r in b_path if any(near(r, target, post) for post in human_posts)]
    screenshots = [r for r in rows(capture) if r["kind"] == "screenshot" and r["t"] >= start and "colors" in r]
    up = next((r["t"] for r in sent if r["type"] == 2), end)
    results = {}
    for stage, color in (("press",1),("trail",2),("release",3)):
        frames = [r for r in screenshots if r["colors"][color] > 8]
        match = next((r for r in b_path if (stage == "press" and r["type"] == "pointerdown") or
                      (stage == "trail" and r["type"] == "pointermove" and r["buttons"] == 1) or
                      (stage == "release" and r["type"] == "pointerup")), None)
        results[stage] = dict(maxPixels=max((r["colors"][color] for r in frames), default=0),
                              first=frames[0]["t"] if frames else None,
                              receiptToFrameMs=round((frames[0]["t"]-match["t"])/1e6,1) if frames and match else None,
                              distinct=len({r["colors"][color] for r in frames}))
    def relevant(row):
        return [w for w in row["z"] if w[0] in (a,b,host["wid"])]
    displacement = [round(math.hypot(after["x"]-before["x"], after["y"]-before["y"]), 2)
                    for before,after in zip(posts,posts[1:])
                    if before["actor"] == "agent" and before["kind"] == "pre-cursor" and after["kind"] == "post-cursor"]
    host_events = [r for r in rows(host_log) if start <= r["t"] <= end]
    return dict(case=route, placement=layout, status=status, posted=len(sent), bEvents=[r["type"] for r in b_pointer],
                start=start, end=end, humanClicks=sum(r["kind"] == "human-click" for r in events),
                humanMoves=sum(r["type"] == "pointermove" and any(near(r, (ax,ay), p) for p in human_posts)
                               for r in a_pointer),
                preUpTrailSizes=len({r["colors"][2] for r in screenshots if r["t"] < up and r["colors"][2] > 8}),
                draftBlurs=sum(r["kind"] == "blur" and r.get("draft") for r in events),
                expected=expected, coordinateErrors=errors,
                orderMatch=len(expected) == len(b_path) == len(errors),
                captureRequested=[r["accepted"] for r in events if r["kind"] == "capture-request"],
                cdpDispatch=[r for r in host_events if r["kind"] == "cdp-ws-test-pointer"],
                receiverEvents=[r["type"] for r in host_events if r["kind"] == "surface-input"],
                appEvents=[r["type"] for r in host_events if r["kind"] == "lab-app-input"],
                bOutsideRelease=any(r["type"] == "pointerup" and r["x"] >= r["w"] for r in b_pointer),
                proxy=results, aText=[r["value"] for r in events if r["role"] == "A" and r["kind"] == "human"],
                aDown=sum(r["type"] == "pointerdown" for r in a_pointer), aUnexpectedPointer=len(agent_leak),
                bUnexpectedPointer=len(human_leak), bKeys=sum(r["kind"] == "unexpected-key" for r in events),
                watchSamples=len(samples), aFocusLost=any(not r["aFocused"] for r in samples),
                frontChanged=any(r["front"] != baseline["front"] for r in samples),
                geometryOrOrderChanged=any(relevant(r) != relevant(baseline) for r in samples),
                helperActivated=any(r["kind"] in ("app-will-active","app-did-active","window-key")
                                    and start <= r["t"] <= end for r in rows(host_log)),
                agentCursorDisplacement=max(displacement, default=None))


def dual_trial(out, mode, layout, a, b, pid, host, host_log, page, human, target):
    px, py, pw, ph = host["content"]
    frame = layout["frames"][b]
    proxy = (px, py + (target[1]-frame["Y"])*ph/frame["Height"],
             pw*target[2]/frame["Width"], ph*target[3]/frame["Height"])
    paths = {"A": out / "human.jsonl", "B": out / "proxy.jsonl"}
    watch = out / "watch.jsonl"
    with ExitStack() as stack:
        stack.enter_context(lab.child(watch, BIN, "watch", str(pid), str(host["pid"]), "Parachute Takeover A"))
        baseline = lab.wait_for(watch, lambda r: r["kind"] == "watch" and r["aFocused"])
        for role, wid, prefix in (("B",host["wid"],"proxy"), ("A",a,"human")):
            path = paths[role]
            stack.enter_context(lab.child(path, NATIVE, "window-samples", str(wid), "6", out / prefix))
            lab.wait_for(path, lambda r: r["kind"] == "screenshot" and "colors" in r
                         and max(r["colors"][1:4]) < 8)
        start = now()
        status = lab.invoke(out / "driver.jsonl", NATIVE, "dual", str(host["pid"]), str(host["wid"]),
                            *map(str, (*proxy, *human)), mode, timeout=6)
        time.sleep(.65)
        end = now()
    posts = rows(out / "driver.jsonl")
    page_events = [r for r in rows(page) if start <= r["t"] <= end]
    receiver = [r for r in rows(host_log) if r["kind"] == "surface-input" and start <= r["t"] <= end]
    windows = [r for r in rows(watch) if r["kind"] == "watch" and start <= r["t"] <= end]
    def relevant(row):
        return [w for w in row["z"] if w[0] in (a,b,host["wid"])]
    result = dict(status=status, start=start, end=end, receiver=receiver, watchSamples=len(windows),
                  aFocusLost=any(not r["aFocused"] for r in windows),
                  frontChanged=any(r["front"] != baseline["front"] for r in windows),
                  geometryOrOrderChanged=any(relevant(r) != relevant(baseline) for r in windows),
                  helperActivated=any(r["kind"] in ("app-will-active","app-did-active","window-key")
                                      and start <= r["t"] <= end for r in rows(host_log)),
                  bKeys=sum(r["kind"] == "unexpected-key" for r in page_events))
    for role, actor, rect, content_rect in (("A","human",human,human),("B","agent",proxy,target)):
        sent = [r for r in posts if r["kind"] == "post" and r["actor"] == actor]
        dom = sorted((r for r in page_events if r["role"] == role and r["kind"] == "pointer"), key=lambda r:r["seq"])
        def aligned(event, post):
            x = (post["x"]-rect[0])*content_rect[2]/rect[2]
            y = (post["y"]-rect[1])*content_rect[3]/rect[3]
            return math.hypot(event["x"]-x,event["y"]-y)
        events = [r for r in dom if r.get("canvas") and r["type"] in ("pointerdown","pointermove","pointerup")]
        owed = {1:("pointerdown",1), 2:("pointerup",0), 5:("pointermove",0), 6:("pointermove",1)}
        matches = [next((r for r in events if (r["type"],r["buttons"]) == owed[p["type"]]
                         and aligned(r,p) < 3), None) for p in sent]
        screenshots = [r for r in rows(paths[role]) if start <= r["t"] <= end and "colors" in r]
        other = [r for r in posts if r["actor"] != actor and r["kind"] == "post"]
        other_down = next((r["t"] for r in other if r["type"] == 1), None)
        other_up = next((r["t"] for r in other if r["type"] == 2), None)
        up = next((r["t"] for r in sent if r["type"] == 2), end)
        clicks = [r for r in page_events if r["role"] == role and r["kind"] == "canvas-click"]
        result[role] = dict(dom=dom, matched=[r["seq"] if r else None for r in matches],
                            outsideRelease=any(r["type"] == "pointerup" and
                                               not (0 <= r["x"] < r["w"] and 0 <= r["y"] < r["h"]) for r in events),
                            clicks=clicks, firstPixels=[next((r["t"] for r in screenshots if r["colors"][i] > 8),None)
                                                       for i in (1,2,3)],
                            trailBeforeUp=sorted({r["colors"][2] for r in screenshots if r["t"] < up and r["colors"][2] > 8}),
                            trailDuringOtherHold=sorted({r["colors"][2] for r in screenshots
                                                        if other_down and other_down <= r["t"] < other_up
                                                        and r["colors"][2] > 8}),
                            unexpectedPointer=[r for r in events if r["buttons"] or r["type"] != "pointermove"
                                               if r not in matches])
    result["agentCursorDisplacement"] = max((math.hypot(v["x"]-u["x"],v["y"]-u["y"])
        for u,v in zip(posts,posts[1:]) if u["actor"] == "agent" and
        u["kind"] == "pre-cursor" and v["kind"] == "post-cursor"), default=None)
    return result


def approved_trials(out, case, browser, base, display, server, reps, dual=False, workload=None, manual_human=False):
    page = out / "page.jsonl"
    server.log = page
    with ExitStack() as stack:
        profile = out / "profile"
        stack.callback(shutil.rmtree, profile, ignore_errors=True)
        flags = ["--no-first-run", "--no-default-browser-check", f"--user-data-dir={profile}"]
        server.generation = 0
        url_b, url_a = base + "?role=B&reset=1", base + "?role=A&marked=1"
        if dual:
            url_a += "&dual=1&reset=1"
        if workload:
            url_a += "&dual=1&reset=1"
            url_b += "&adaptive=1"
        chrome = stack.enter_context(lab.child(out / "chrome.log", browser, *flags, url_b))
        pid = chrome.pid
        wait_for(lambda: any(r["role"] == "B" and r["kind"] == "ready" for r in rows(page)), "B fixture")
        command(browser, *flags, "--new-window", url_a)
        wait_for(lambda: any(r["role"] == "A" and r["kind"] == "ready" for r in rows(page)), "A fixture")
        ids = wait_for(lambda: all((a := chosen(windows(), "Parachute Takeover A", pid),
                                    b := chosen(windows(), "Parachute Takeover B", pid))) and
                                (a["kCGWindowNumber"], b["kCGWindowNumber"]), "A/B window IDs")
        a, b = ids
        command(NATIVE, "place", str(pid), "Parachute Takeover A", "40", "95", "760", "710")
        x, y, _, _ = display["bounds"]
        pos = (x+60, y+90) if case == "ws-virtual" else (100, 150)
        command(NATIVE, "place", str(pid), "Parachute Takeover B", *map(str, (*pos, 600, 500)))
        command(BIN, "refocus", str(pid))
        portfile = profile / "DevToolsActivePort"
        print("In A, open chrome://inspect/#remote-debugging in a new tab, enable remote debugging, "
              f"close settings and run: touch '{out / 'operator-ready'}'", flush=True)
        wait_for(lambda: portfile.exists() and (out / "operator-ready").exists(), "manual debugger toggle", 180)
        def viewport_row(role):
            return next(r for r in reversed(rows(page)) if r["role"] == role and r["kind"] == "viewport")
        before_heights = {role: viewport_row(role)["height"] for role in ("A", "B")}
        host_log = out / "host.jsonl"
        started = now()
        stack.enter_context(lab.child(host_log, BIN, "generic", str(b), f"--reuse-display={display['id']}",
                            "--chrome-cdp-ws", f"--cdp-port-file={portfile}", f"--cdp-target-url={url_b}",
                            "--intent-trace", "--video-freshness", *(("--cdp-ws-native-video",) if case == "ws-virtual" else ())))
        host = lab.wait_for(host_log, lambda r: r["kind"] == "lab-ready")
        print("Tab from the editor to Human click in A, wait for the idle gate, approve Chrome once, "
              f"close its automation bar and run: touch '{out / 'operator-dismissed'}'", flush=True)
        wait_for(lambda: any(r["kind"] == "cdp-ws-attached" for r in rows(host_log)), "approval", 180)
        wait_for(lambda: (out / "operator-dismissed").exists(), "manual bar dismissal", 180)
        wait_for(lambda: all(viewport_row(role)["t"] >= started and viewport_row(role)["height"] == height
                             for role, height in before_heights.items()),
                 "original viewport heights after bar dismissal", 30)
        if not manual_human:
            state = json.loads(command(lab.BIN, "ime-state"))
            stack.callback(command, lab.BIN, "ime-restore", state["current"],
                           *("enabled" if state[k] else "disabled" for k in ("parentEnabled", "paletteEnabled")))
            if not workload:
                command(lab.BIN, "ime-select", str(pid))
        def viewport(role, frame):
            v = viewport_row(role)
            return frame["X"], frame["Y"] + frame["Height"] - v["height"], v["width"], v["height"]
        if workload:
            workload(out, server, display, a, b, pid, host, host_log, page, viewport, reps, stack)
            print(json.dumps({"approvalAttempts": sum(r["kind"] == "cdp-ws-awaiting-approval" for r in rows(host_log)),
                              "attachments": sum(r["kind"] == "cdp-ws-attached" for r in rows(host_log))}), flush=True)
            return
        trials = ([(f"{mode}-{rep}", mode) for mode in ("a-only","a-first","b-first")
                   for rep in range(1,reps+1)] if dual else
                  [(f"drag-{rep}", "marked-move") for rep in range(1,reps+1)] + [("click-control", "marked-click")])
        for n, (name, human_mode) in enumerate(trials, 1):
            trial = out / name
            trial.mkdir()
            server.generation = n
            wait_for(lambda: len({r["role"] for r in rows(page) if r["kind"] == "canvas-reset" and
                                  r["generation"] == n}) == (2 if dual else 1), "Canvas reset")
            wait_for(lambda: any(r["kind"] == "draft-reset" and r["generation"] == n for r in rows(page)),
                     "draft reset")
            layout = geometry(windows(), a, b)
            assert layout["samePID"] and layout["visibleB"] and layout["front"] == pid, layout
            assert (layout["covered"] == 0 if case == "ws-virtual" else
                    layout["covered"] == 1 and layout["aAboveB"]), layout
            ax, ay, _, _ = viewport("A", layout["frames"][a])
            command(NATIVE, "focus", str(ax+72), str(ay+27))
            composed = now()
            command(lab.BIN, "ime-key", str(pid), "compose")
            def marked():
                return next((r for r in rows(page) if r["role"] == "A" and r["t"] >= composed
                             and r.get("composing") and r.get("value") == "か"), None)
            try:
                marker = wait_for(marked, "marked か", 2)
            except RuntimeError:
                print("Select Hiragana and manually compose か (without Return) in A.", flush=True)
                marker = wait_for(marked, "manual marked か", 90)
            target = viewport("B", layout["frames"][b])
            if dual:
                result = dual_trial(trial, human_mode, layout, a, b, pid, host, host_log, page,
                                    viewport("A", layout["frames"][a]), target)
            else:
                with ExitStack() as drag:
                    result = gesture_trial(trial, case, layout, a, b, pid, None, url_b, display, drag,
                                           (host_log, host, ax, ay, target, page, human_mode))
            confirm = now()
            command(lab.BIN, "ime-key", str(pid), "confirm")
            commits = wait_for(lambda: [r for r in rows(page) if r["kind"] == "compositionend" and
                                        r["role"] == "A" and r["t"] >= marker["t"]], "composition end")
            result.update(humanMode=human_mode,
                          imePreserved=len(commits) == 1 and commits[0]["t"] >= confirm and commits[0]["data"] == "か",
                          confirm=confirm, marked=marker, commits=commits)
            (trial / "result.json").write_text(json.dumps(result, indent=2) + "\n")
            print(json.dumps(dict(trial=name, status=result["status"], imePreserved=result["imePreserved"])
                             if dual else result), flush=True)
        print(json.dumps({"approvalAttempts": sum(r["kind"] == "cdp-ws-awaiting-approval" and r["t"] >= started
                                                    for r in rows(host_log)),
                          "attachments": sum(r["kind"] == "cdp-ws-attached" for r in rows(host_log))}), flush=True)


def matrix_trial(out, case, browser, base, display, server, trace=False):
    page = out / "page.jsonl"
    server.log = page
    with ExitStack() as stack:
        def chrome(name, url, diagnose=False):
            profile = out / (name + "-profile")
            stack.callback(shutil.rmtree, profile, ignore_errors=True)
            child = stack.enter_context(lab.child(out / (name + ".log"), browser, "--no-first-run",
                "--no-default-browser-check", "--disable-background-networking", "--force-renderer-accessibility",
                "--remote-debugging-port=0", f"--user-data-dir={profile}",
                *(("--disable-backgrounding-occluded-windows",) if diagnose else ()), url))
            portfile = profile / "DevToolsActivePort"
            port = wait_for(lambda: portfile.exists() and portfile.read_text().splitlines(), name + " debugger")[0]
            return child.pid, port

        paint = "" if case in GESTURES else "&paint=timer" if case == "timer-covered" else "&paint=raf"
        url_b = base + "?role=B" + paint + ("&trace=1" if trace else "")
        url_a = base + "?role=A"
        b_pid, b_port = chrome("b", url_b, case == "diagnostic-covered")
        wait_for(lambda: any(r["role"] == "B" and r["kind"] == "ready" for r in rows(page)), "B fixture")
        if case == "separate-covered":
            a_pid, a_port = chrome("a", url_a)
        else:
            a_pid, a_port = b_pid, b_port
            cdp(a_port, "new", "-", url_a)
        wait_for(lambda: any(r["role"] == "A" and r["kind"] == "ready" for r in rows(page)), "A fixture")
        cdp(a_port, "bounds", "A", 40, 95, 760, 710)
        bounds = (715 if case in GESTURES and case not in CDP_GESTURES else 550 if case == "partial" else 100, 150, 600, 500)
        if case in ("virtual", "ws-virtual"):
            x, y, _, _ = display["bounds"]
            bounds = (x + 60, y + 90, 600, 500)
        cdp(b_port, "bounds", "B", *bounds)
        ids = wait_for(lambda: all((a := chosen(windows(), "Parachute Takeover A", a_pid),
                                    b := chosen(windows(), "Parachute Takeover B", b_pid))) and
                                (a["kCGWindowNumber"], b["kCGWindowNumber"]), "A/B window IDs")
        a, b = ids
        if case == "minimized":
            cdp(b_port, "bounds", "B", "minimized")
        initial = geometry(windows(), a, b)
        ax, ay, _, _ = content(a_port, "A", initial["frames"][a])
        require_a_above = case not in ("minimized", "virtual", "ws-virtual")
        for _ in range(3):
            command(NATIVE, "focus", str(ax + 25), str(ay + 28))
            time.sleep(.7)
            before = geometry(windows(), a, b)
            if before["front"] == a_pid and (before["aAboveB"] or not require_a_above):
                break
        assert before["samePID"] == (case != "separate-covered"), before
        assert before["front"] == a_pid and (before["aAboveB"] or not require_a_above), before
        if case.endswith("covered"):
            assert before["covered"] == 1 and before["visibleB"], before
        elif case in ("virtual", "ws-virtual"):
            assert before["covered"] == 0 and before["visibleB"], before
        elif case in ("partial", *GESTURES):
            assert 0 < before["covered"] < 1 and before["visibleB"], before
        else:
            assert not before["visibleB"], before
        if case in GESTURES:
            return gesture_trial(out, case, before, a, b, a_pid, b_port, url_b, display, stack)
        with ExitStack() as capture:
            if trace:
                trace_log = out / "trace.log"
                trace_process = capture.enter_context(lab.child(trace_log, "node", HERE / "video-cdp.mjs",
                    b_port, "trace", "-", out / "trace.json", "4400"))
                wait_for(lambda: "trace-ready" in trace_log.read_text(), "Chrome trace")
            start = now()
            with (out / "capture.jsonl").open("w") as log:
                subprocess.run([NATIVE, "capture", str(b), "3"], stdout=log, check=True, timeout=8)
            end = now()
            if trace and trace_process.wait(timeout=7):
                raise RuntimeError("Chrome trace did not finish")
        native = rows(out / "capture.jsonl")
        after = geometry(windows(), a, b)
        shots = [out / f"cdp-{i}.png" for i in range(3)]
        cdp(b_port, "snap", "B", *shots)
        after_cdp = geometry(windows(), a, b)
        cdp_end = now()
        reference = [json.loads(line) for line in command(NATIVE, "png", *shots).splitlines()]
        pulses = [r for r in rows(page) if r["role"] == "B" and r["kind"] == "heartbeat" and start <= r["t"] <= end]
        cdp_pulses = [r for r in rows(page) if r["role"] == "B" and r["kind"] == "heartbeat" and end < r["t"] <= cdp_end]
        def summary(kind, source):
            samples = [r["colors"] for r in source if r["kind"] == kind and "colors" in r]
            dominant = {sample.index(max(sample)) for sample in samples if max(sample) > 400}
            return dict(samples=len(samples), colors=len(dominant))
        result = dict(case=case, placement=before, placementStable=before == after, cdpPlacementStable=after == after_cdp,
                      heartbeats=len(pulses),
                      rafDelta=pulses[-1]["raf"]-pulses[0]["raf"] if pulses else None,
                      drawDelta=pulses[-1]["draws"]-pulses[0]["draws"] if pulses else None,
                      cdpRafDelta=cdp_pulses[-1]["raf"]-pulses[-1]["raf"] if pulses and cdp_pulses else None,
                      visible=sorted({r["visible"] for r in pulses}),
                      **{k: summary(k,native) for k in ("stream","screenshot","cgwindow")}, cdp=summary("cdp",reference))
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--browser", type=Path, default=lab.CHROME)
    parser.add_argument("--cases", nargs="+", choices=(*CASES, *GESTURES), default=CASES)
    parser.add_argument("--reps", type=int, default=3)
    parser.add_argument("--serve", action="store_true", help="serve only the manual pointer fixture")
    parser.add_argument("--trace", action="store_true", help="record Chromium compositor trace in capture cases")
    parser.add_argument("--approved", action="store_true", help="manual Chrome approval and marked IME; one socket per placement")
    parser.add_argument("--dual", action="store_true", help="paired held drags and A-only control on the approved virtual route")
    args = parser.parse_args()
    if args.dual and (not args.approved or args.cases != ["ws-virtual"]):
        parser.error("--dual requires --approved --cases ws-virtual")
    if args.approved and any(case not in CDP_GESTURES for case in args.cases):
        parser.error("--approved requires ws-virtual or ws-covered")
    args.out = args.out.resolve()
    args.out.mkdir()
    with ExitStack() as stack, ThreadingHTTPServer(("127.0.0.1",0), Handler) as server:
        server.lock = threading.Lock()
        base = f"http://127.0.0.1:{server.server_port}/"
        if args.serve:
            server.log = args.out / "page.jsonl"
            print(f"A: {base}?role=A\nB: {base}?role=B", flush=True)
            try:
                server.serve_forever()
            except KeyboardInterrupt:
                pass
            return
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stack.callback(server.shutdown)
        display = None
        if any(case in ("virtual", *GESTURES) for case in args.cases):
            path = args.out / "display.log"
            stack.enter_context(lab.child(path, BIN, "hold-display"))
            ready = lab.wait_for(path, lambda r: r["kind"] == "display-ready")
            display = next(s for s in ready["screens"] if s["id"] == ready["display"])
        for case in args.cases:
            if args.approved:
                out = args.out / case
                out.mkdir()
                approved_trials(out, case, args.browser, base, display, server, args.reps, args.dual)
                continue
            for n in range(1, args.reps + 1):
                out = args.out / f"{case}-{n}"
                out.mkdir()
                try:
                    result = matrix_trial(out, case, args.browser, base, display, server, args.trace)
                except (RuntimeError, AssertionError, subprocess.SubprocessError) as e:
                    result = {"case":case, "failure":str(e)}
                (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
                print(json.dumps(result), flush=True)


if __name__ == "__main__":
    main()
