import argparse
import json
from pathlib import Path
import subprocess
import time

from continuity import run
from harness import WORK, emit, read_log, window
from presentation import windows
from focus_gate_trials import FULL
from tracking_trials import park


def trial(output, app, title, bundle, gesture, points, minimal=False, no_fields=False, pointer=None, frames=False,
          diagnostic=None):
    target = window(app, title)
    if not target:
        return emit(f"{app}-refused", reason="target window unavailable")
    pid, wid = target["pid"], target["windowID"]
    prefix = output / app.lower()
    images = {name: prefix.with_name(f"{prefix.name}-{name}.png")
              for name in ("before", "primed", "during", "after")}

    def capture(name):
        result = subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", images[name]],
                                capture_output=True, timeout=5)
        return result.returncode == 0 and images[name].is_file()

    steps = ("focus", "key1") if minimal else FULL

    arm = f"{app}-focus-{gesture}"

    def invoke():
        human_log = output / f"{arm}-type.fixture"
        for image in images.values():
            image.unlink(missing_ok=True)
        if diagnostic in ("borrow", "borrow-control", "borrow-overlap"):
            pad = next((r for r in read_log(human_log) if r["event"] == "human-pad-position"), None)
            if not pad:
                return dict(refused="owned human window unavailable")
            park(pad["x"], pad["y"])
        elif pointer is not None:
            park(*pointer)
        before = capture("before")
        records = subprocess.run([WORK / "fixture-tracking", "tracking-focus-stock", str(pid),
                                  str(wid), bundle, *steps],
                                 capture_output=True, text=True, timeout=3, check=True)
        trace = [json.loads(line) for line in records.stdout.splitlines()]
        if len([r for r in trace if r["event"] == "skylight-focus" and r["status"] == 0]) != len(steps):
            return dict(before=before, records=trace, probe=[], refused="focus sequence did not complete")
        primed = capture("primed")
        route = ("focused-" + diagnostic if diagnostic else "focused-no-fields" if no_fields else
                 "focused-frames" if frames else "focused")
        if diagnostic == "borrow-control":
            route = "focused-frames"
        command = [WORK / "fixture-coordinate", "coordinate-probe", str(pid), str(wid), bundle,
                   route, gesture, images["during"], *points]
        began = time.clock_gettime(time.CLOCK_UPTIME_RAW)
        probe = subprocess.run(command, capture_output=True, text=True, timeout=7)
        time.sleep(0.14)
        after = capture("after")
        hover = [r for r in read_log(human_log) if r["event"].startswith("human-pad-") and r["time"] >= began]
        return dict(before=before, primed=primed, records=trace, probeExit=probe.returncode,
                    probe=[json.loads(line) for line in probe.stdout.splitlines()
                           if line.startswith("{")], during=images["during"].is_file(),
                    after=after, title=windows(app).get(wid, {}).get("kCGWindowName"), hover=hover)

    return run(output, output, arm, "type", target, None, {}, tap=True, invoke=invoke,
               mouse=diagnostic in ("borrow", "borrow-control", "borrow-overlap"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("app")
    parser.add_argument("title")
    parser.add_argument("bundle")
    parser.add_argument("gesture", choices=["hover", "drag"])
    parser.add_argument("points", nargs="+")
    parser.add_argument("--minimal", action="store_true")
    parser.add_argument("--no-fields", action="store_true")
    parser.add_argument("--pointer", nargs=2, type=float)
    parser.add_argument("--frames", action="store_true")
    parser.add_argument("--diagnostic", choices=["repeat", "perturb", "borrow", "borrow-control", "borrow-overlap"])
    options = parser.parse_args()
    if options.frames and options.no_fields:
        parser.error("--frames and --no-fields are mutually exclusive")
    if options.diagnostic and (options.gesture != "drag" or options.frames or options.no_fields):
        parser.error("--diagnostic requires drag and cannot be combined with --frames or --no-fields")
    options.output.mkdir(exist_ok=True)
    trial(**vars(options))
