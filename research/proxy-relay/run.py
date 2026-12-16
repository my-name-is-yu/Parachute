import argparse
import ctypes
import json
import os
import signal
from contextlib import ExitStack
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / "concurrent-window-control"))
import takeover_lab as lab

APP = ROOT / ".work/Parachute Relay Research.app"
BIN = APP / "Contents/MacOS/RelayLab"
CLIENT = ROOT.parent / "proxy-window/.work/client"
METHODS = ("none", "running", "ignoring", "ax", "open", "script", "hid", "session")
OPERATIONS = ("click", "drag", "scroll", "key", "text")


class Point(ctypes.Structure):
    _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double)]


def park_test_cursor():
    graphics = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    graphics.CGWarpMouseCursorPosition.argtypes = [Point]
    graphics.CGWarpMouseCursorPosition.restype = ctypes.c_int32
    if graphics.CGWarpMouseCursorPosition(Point(50, 70)):
        raise RuntimeError("could not park synthetic cursor before sampling")


def now():
    return time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)


def video_stages(host, effects, captures):
    def first(stage, step):
        return next((row for row in captures if row["stage"] == stage and row.get("step") == step
                     and row.get("expectedPixels", True)), None)

    result = []
    for step in range(1, 4):
        ready = first("pixel", step)
        prior = first("pixel", step - 1)
        if not prior:
            break
        def record(stage, **evidence):
            result.append(dict(step=step, intent=identity, stage=stage, **evidence))

        incoming = [r for r in host if r["kind"] == "relay-intent" and r["t"] >= prior["t"]
                    and (not ready or r["t"] < ready["t"])]
        identity = next((r["intent"] for r in reversed(incoming) if r["stage"] == "executor-ran"), None)
        if identity is None:
            identity = next((r["intent"] for r in incoming if r["stage"] == "received"), None)
        for row in incoming:
            if row["intent"] == identity and row["stage"] != "dispatch-returned":
                record(row["stage"], t=row["t"], **{k: row[k] for k in ("operation", "status") if k in row})
        state = next((r for r in effects if r.get("clicks") == step), None)
        if state:
            record("app-state-changed", t=state["received"], source="fixture-dom")
        for stage, capture in (("app-rendered", "target-screenshot"), ("proxy-video-reflected", "window-screenshot")):
            current, previous = first(capture, step), first(capture, step - 1)
            if current and previous and current["hash"] != previous["hash"]:
                record(stage, t=current["t"], hash=current["hash"], source=capture)
        observed = {row["stage"] for row in result if row["step"] == step}
        if ready and {"received", "target-resolved", "executor-ran", "app-state-changed",
                      "app-rendered", "proxy-video-reflected"} <= observed:
            record("ready", t=ready["t"], source="two-matching-proxy-frames")
        else:
            record("unknown", replayed=False)
    return result


def run(out, chrome, series, variant, route, operation, draft_only, video_target=None, workspace=None, workflow=None,
        agent_warp=False):
    data = lab.rows(out / "identify.jsonl")[-1]
    target = 0 if variant in ("fixture", "background-fixture") else data["b"]
    owner, separator, mode = variant.partition("-")
    policy = (variant if series == "activation" else "regular" if not target else
              owner if separator and owner in ("regular", "prohibited", "toggle") else "accessory")
    mode = "key" if variant == "fixture" else mode if policy in ("prohibited", "regular", "toggle") and target and separator else variant
    if series in ("pixels", "listing") and mode not in ("generic-video-freshness", "generic-restore-cursor"):
        mode = "pixels-" + mode

    def invoke(name, *args, timeout=6):
        return lab.invoke(out / f"{name}.log", *map(str, args), timeout=timeout)

    if video_target == "covered":
        if invoke("refocus-coverage", BIN, "refocus", chrome) or invoke(
            "place-behind", lab.BIN, "place-behind", chrome, "occluded"
        ):
            raise RuntimeError("could not place B behind A")
        if not any(r.get("occluded") for r in lab.rows(out / "place-behind.log")):
            raise RuntimeError("B is not fully occluded by A")
    host_args = ("generic", str(target), f"--reuse-display={workspace}", "--intent-trace", "--video-freshness",
                 *(("--extra", "--edit-intents") if workflow else ()),
                 *(("--agent-cursor-warp",) if agent_warp else ()),
                 *(("--agent-cursor-warp-hid",) if agent_warp and route == "hid" else ()),
                 *(("--tap-redelivery",) if route.startswith("intercept-") else ())) if workspace else (
                     "host", policy, chrome, str(target), mode)
    with ExitStack() as stack:
        if agent_warp:
            park_test_cursor()
        host = stack.enter_context(lab.child(out / "host.log", BIN, *host_args))
        ready = lab.wait_for(out / "host.log", lambda row: row["kind"] == "lab-ready")
        x, y, w, h = ready["frame"]
        if not w or not h:
            raise RuntimeError("host did not publish a visible window")
        wid = ready["wid"]
        front = host.pid if variant == "fixture" else chrome
        marked = confirm = after_key = None
        with stack:
            if variant != "fixture" and not draft_only:
                if invoke("source-before", lab.BIN, "ime-state"):
                    raise RuntimeError("could not read IME state")
                previous = lab.rows(out / "source-before.log")[-1]

                def restore():
                    status = invoke("source-after", lab.BIN, "ime-restore", previous["current"],
                                    *("enabled" if previous[key] else "disabled"
                                      for key in ("parentEnabled", "paletteEnabled")))
                    if status:
                        raise RuntimeError("IME restore refused; stop batch")

                stack.callback(restore)
                if invoke("source-select", lab.BIN, "ime-select", chrome):
                    raise RuntimeError("IME selection failed")
                if invoke("compose", lab.BIN, "ime-key", chrome, "compose"):
                    raise RuntimeError("IME compose refused")
                try:
                    marked = lab.wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and
                        r.get("inputType") == "insertCompositionText" and r["human"] == "か")
                except RuntimeError:
                    draft = [r for r in lab.rows(out / "page.jsonl") if r["role"] == "A"][-1]
                    if draft["human"] != "ka" or not draft["focused"]:
                        raise
            if draft_only and variant != "fixture":
                draft = [r for r in lab.rows(out / "page.jsonl") if r["role"] == "A"][-1]
                if not draft.get("human"):
                    if invoke("draft", BIN, "post", "hid", "key", 0, 0, 0, 0, chrome):
                        raise RuntimeError("draft input refused")
                    lab.wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and r.get("human") == "7")
            if target and series == "mouse" and operation != "key":
                role, name = (("AXSlider", "Fixture range") if mode == "extended" and operation == "drag" else
                              ("AXTextField", "Fixture text") if operation == "text" else
                              ("AXButton", "Fixture increment"))
                if invoke("point", CLIENT, "point", host.pid, role, name):
                    raise RuntimeError("cannot locate test coordinates")
                x, y = map(float, (out / "point.log").read_text().split())
            else:
                x, y = x + w / 2, y + h / 2

            if not agent_warp and (series in ("mouse", "pixels") or route in ("hid", "session")):
                park_test_cursor()
            stack.enter_context(lab.child(out / "watch.log", BIN, "watch", chrome, str(host.pid),
                                          "Parachute Takeover A"))
            lab.wait_for(out / "watch.log", lambda r: r["kind"] == "watch" and r["front"] == int(front)
                         and (variant == "fixture" or r["aFocused"]))
            time.sleep(0.15)
            start = now()
            if policy == "toggle":
                if series == "listing":
                    invoke("before-switch", ROOT / ".work/discover",
                           "Parachute Relay Research", "Parachute Video Proxy")
                host.send_signal(signal.SIGUSR1)
                switched = lab.wait_for(out / "host.log", lambda r: r["kind"] == "policy-switch")
                if not switched["accepted"] or switched["policy"] != 2:
                    raise RuntimeError("regular-to-prohibited transition refused")
            if series == "activation":
                if route in ("running", "ignoring", "ax"):
                    status = invoke("sender", BIN, "activate", host.pid, route)
                elif route == "open":
                    status = invoke("sender", "/usr/bin/open", "-a", APP)
                elif route == "script":
                    status = invoke("sender", "/usr/bin/osascript", "-e", f'tell application "{APP}" to activate')
                elif route == "none":
                    status = 0
                else:
                    status = invoke("sender", BIN, "post", route, "click", 0, x, y, 0, front)
                time.sleep(1.0)
                invoke("front", BIN, "front")
                sample = lab.rows(out / "front.log")[-1]
                if sample["front"] == host.pid:
                    after_key = invoke("after-key", BIN, "post", "hid", "key", 0, x, y, 0, host.pid)
            elif series == "mouse":
                status = invoke("sender", BIN, "post", route, operation,
                                host.pid if route.startswith("pid") else 0,
                                x, y, wid if route == "pid-fields" else 0, front)
                time.sleep(0.25)
            elif series in ("pixels", "listing"):
                discover = ROOT / ".work/discover"
                app, title = "Parachute Relay Research", "Parachute Video Proxy"
                if series == "listing":
                    status = invoke("sender", discover, app, title)
                else:
                    capture = "--pixels-metrics" if mode == "generic-video-freshness" else "--pixels"
                    metrics_args = [target] if video_target and not agent_warp else []
                    if workflow:
                        metrics_args.append(0 if workflow == "catalog" else 1)
                    status = invoke("sender", discover, app, title, capture, f"warp-{route}" if agent_warp else route,
                                    *metrics_args, timeout=90 if agent_warp and "PARACHUTE_WARP_HUMAN_GATE" in os.environ
                                    else 25 if video_target else 15)
            else:
                app, title = (("Google Chrome", "Parachute Takeover B") if route == "direct" else
                              ("Parachute Relay Research", "Parachute AX Proxy"))
                status = invoke("sender", ROOT / ".work/discover", app, title, "Fixture increment", timeout=8)
            end = now()
            if marked:
                confirm = invoke("confirm", lab.BIN, "ime-key", chrome, "confirm")
                time.sleep(0.22)

        host_rows = [r for r in lab.rows(out / "host.log") if start <= r["t"] <= end]
        page = lab.rows(out / "page.jsonl")
        sender = lab.rows(out / "sender.log")
        watch = [r for r in lab.rows(out / "watch.log") if r["kind"] == "watch"]
        baseline = next((r for r in reversed(watch) if r["t"] < start), {})
        watch = [r for r in watch if start <= r["t"] <= end]
        changes = {field: any(r.get(field) != baseline.get(field) for r in watch) for field in
                   ("front", "focusedWindow", "aFocused", "z", "x", "y")}
        workspace = [r for r in lab.rows(out / "watch.log") if r["kind"] == "workspace-activation" and start <= r["t"] <= end]
        human = [r for r in page if r["role"] == "A" and start <= r["received"]]
        commit = [r for r in human if r["kind"] == "compositionend"]
        confirm_log = lab.rows(out / "confirm.log")
        confirm_t = next((r["t"] for r in confirm_log if r["kind"] == "ime-key"), None)
        preserved = bool(len(commit) == 1 and confirm == 0 and confirm_t and
                         commit[0]["received"] >= confirm_t and commit[0]["compositionData"] == "か")
        effects = [r for r in page if r["role"] == "B" and start <= r["received"] <= end and
                   (r["kind"] == "count" or (r["kind"] == "scroll" and r["scroll"]) or r.get("testKey") == "7" or
                    (mode == "extended" and
                     ((operation == "drag" and r.get("relayRange") not in (None, "50")) or
                      (operation == "text" and r.get("value") == "7"))))]
        arrivals = lambda name: [r["type"] for r in host_rows if r["kind"] == name]
        posted = [r["t"] for r in sender if r.get("kind") == "posted" and
                  (operation != "text" or r.get("type") == 10)]
        if series == "discovery" and sender and "start" in sender[-1]:
            posted.append(sender[-1]["start"])
        effect_ms = (effects[0]["received"] - posted[-1]) / 1e6 if effects and posted else None
        activation = [r for r in host_rows if r["kind"] == "app-did-active"]
        departure = [r for r in watch if r["front"] != int(chrome)]
        restoration = next((r for r in watch if departure and r["t"] > departure[0]["t"] and
                            r["front"] == int(chrome)), None)
        result = dict(status=status, policy=ready["policy"], visible=ready["visible"], samples=len(watch), changed=changes,
                      policySwitch=next((r for r in host_rows if r["kind"] == "policy-switch"), None),
                      willActivate=any(r["kind"] == "app-will-active" for r in host_rows),
                      beforeSwitch=lab.rows(out / "before-switch.log"),
                      activated=bool(activation), proxyKey=any(r["kind"] == "window-key" for r in host_rows + activation),
                      activationMs=(activation[0]["t"] - start) / 1e6 if activation else None,
                      frontPIDs=sorted({r["front"] for r in watch + workspace}), imePrepared=bool(marked),
                      imePreserved=preserved if marked else None,
                      imeEarly=any(r["received"] <= end for r in commit),
                      aBlur=any(r["kind"] == "blur" for r in human),
                      aKey7=any(r.get("testKey") == "7" for r in human), afterKeyStatus=after_key,
                      app=arrivals("lab-app-input"), window=arrivals("window-input"),
                      surface=arrivals("surface-input"), fixture=arrivals("fixture-input"),
                      effects=[r["kind"] for r in effects], effectMs=effect_ms,
                      discovery=sender if series in ("pixels", "listing", "discovery") else None,
                      restoredMs=(restoration["t"] - departure[0]["t"]) / 1e6 if restoration else None)
        (out / "result.json").write_text(json.dumps(result, ensure_ascii=False) + "\n")
        if video_target:
            stages = video_stages(host_rows, effects, sender)
            (out / "stages.jsonl").write_text("".join(json.dumps(row) + "\n" for row in stages))
        print(out.name, json.dumps(result, ensure_ascii=False), flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("series", choices=("activation", "mouse", "discovery", "pixels", "listing", "manual"))
    parser.add_argument("--variants", nargs="+")
    parser.add_argument("--routes", nargs="+")
    parser.add_argument("--operations", nargs="+", choices=OPERATIONS, default=OPERATIONS[:-1])
    parser.add_argument("--reps", type=int, default=3)
    parser.add_argument("--draft-only", action="store_true")
    parser.add_argument("--mixed", action="store_true")
    parser.add_argument("--reuse-chrome", action="store_true")
    parser.add_argument("--video-target", choices=("background", "covered", "virtual"))
    parser.add_argument("--workflow", choices=("catalog", "travel"))
    parser.add_argument("--agent-cursor-warp", action="store_true")
    args = parser.parse_args()
    if args.reuse_chrome and not args.draft_only:
        parser.error("--reuse-chrome requires --draft-only")
    if args.reuse_chrome and args.series == "pixels":
        parser.error("pixel trials require a fresh fixture per run")
    if args.video_target and (args.series != "pixels" or args.variants != ["regular-generic-video-freshness"]):
        parser.error("--video-target requires pixels --variants regular-generic-video-freshness")
    if args.workflow and (not args.video_target or not args.routes or
                          not set(args.routes) <= {"pid", "intercept-hid", "intercept-session"}):
        parser.error("--workflow requires --video-target and PID or interception routes")
    if args.agent_cursor_warp and (args.workflow or not args.video_target or not args.routes or
                                   not set(args.routes) <= {"hid", "session"}):
        parser.error("--agent-cursor-warp requires --video-target and HID or session routes")
    args.out.mkdir(parents=True, exist_ok=True)
    if args.series in ("pixels", "manual"):
        fixture = "generic/task-fixture.js" if args.workflow else "generic/mixed-fixture.js" if args.mixed else "pixel-fixture.js"
        script = (ROOT / fixture).read_bytes()
        if args.workflow:
            script = script.replace(b"TASK_NAME", json.dumps(args.workflow).encode())
        lab.HTML = lab.HTML.replace(b"</script>", b"\n" + script + b"\n</script>")
    if args.series == "manual":
        with lab.pages(args.out) as url:
            print(f"A: {url}?role=A\nB: {url}?role=B", flush=True)
            try:
                while True:
                    time.sleep(1)
            except KeyboardInterrupt:
                return
    variants = args.variants or {
        "activation": ("accessory", "yield", "regular", "prohibited"),
        "mouse": ("fixture", "background-fixture", "baseline", "bridge"),
        "discovery": ("baseline",),
        "pixels": ("bridge", "regular-bridge"),
        "listing": ("baseline", "regular-baseline", "prohibited-baseline"),
    }[args.series]
    routes = args.routes or {"activation": METHODS, "mouse": ("pid", "pid-fields", "hid", "session"),
                            "discovery": ("proxy", "direct"), "pixels": ("pid",), "listing": ("listing",)}[args.series]
    if args.series == "mouse" and any(v == "extended" or v.endswith("-extended") for v in variants):
        lab.HTML = lab.HTML.replace(b'<form id="form">', b'<label>Fixture range <input id="relay-range" type="range" min="0" max="100" value="50" style="width: 240px"></label><form id="form">')
        lab.HTML = lab.HTML.replace(b'  human: valid(', b'  relayRange: element("relay-range")?.value,\n  human: valid(')

    def cases(common=None, chrome=None, display=None):
        for variant in variants:
            for route in routes:
                operations = args.operations if args.series == "mouse" else (args.series,)
                for operation in operations:
                    if operation == "key" and variant != "fixture" and route in ("hid", "session"):
                        continue
                    if operation == "text" and not (variant.endswith("extended") and route.startswith("pid")):
                        continue
                    for i in range(args.reps):
                        out = args.out / f"{variant}-{route}-{operation}-{i + 1}"
                        try:
                            if common:
                                out.mkdir()
                                for name in ("identify.jsonl", "page.jsonl"):
                                    (out / name).symlink_to((common / name).resolve())
                                if lab.invoke(out / "refocus.log", BIN, "refocus", chrome):
                                    raise RuntimeError("could not restore Chrome A between trials")
                                run(out, chrome, args.series, variant, route, operation, args.draft_only)
                            else:
                                lab.trial(out, lambda path, pid: run(path, pid, args.series, variant, route,
                                          operation, args.draft_only, args.video_target, display, args.workflow,
                                          args.agent_cursor_warp), force=True,
                                          enhanced=False, cover=args.video_target == "covered",
                                          display=display if args.video_target == "virtual" else None)
                        except (RuntimeError, subprocess.TimeoutExpired) as error:
                            (out / "result.json").write_text(json.dumps({"setupFailure": str(error)}) + "\n")
                            print(out.name, str(error), flush=True)
                            if "stop batch" in str(error):
                                return

    if args.reuse_chrome:
        lab.trial(args.out / "browser", cases, force=True, enhanced=False)
    elif args.video_target:
        with lab.child(args.out / "display.log", BIN, "hold-display"):
            ready = lab.wait_for(args.out / "display.log", lambda r: r["kind"] == "display-ready")
            cases(display=ready["display"])
    else:
        cases()


if __name__ == "__main__":
    main()
