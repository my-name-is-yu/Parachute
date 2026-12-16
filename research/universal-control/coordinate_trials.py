import argparse
import json
from pathlib import Path
import subprocess
import time

from continuity import run
from harness import WORK, emit, window
from presentation import windows


def trial(output, app, title, bundle, gesture, points, route, mode):
    target = window(app, title)
    if not target:
        return emit(f"{route}-{gesture}", result=dict(trace=[
            {"event": "coordinate-refused", "reason": "target window not unique or unavailable"}
        ]))
    wid = target["windowID"]
    pid = target["pid"]
    name = f"{route}-{gesture}"
    images = {frame: output / f"{name}-{mode}-{frame}.png" for frame in ("before", "during", "after")}

    def capture(frame):
        return subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", images[frame]],
                              capture_output=True, timeout=5).returncode == 0 and images[frame].is_file()

    def invoke():
        for image in images.values():
            image.unlink(missing_ok=True)
        before = capture("before")
        command = [WORK / "fixture-coordinate", "coordinate-probe", str(pid), str(wid), bundle,
                   route, gesture, images["during"], *points]
        result = subprocess.run(command, capture_output=True, text=True, timeout=7, check=True)
        trace = [json.loads(line) for line in result.stdout.splitlines()]
        time.sleep(0.14)
        after = capture("after")
        return dict(before=before, during=images["during"].is_file(), after=after, trace=trace,
                    windowTitle=windows(app).get(wid, {}).get("kCGWindowName"))

    if route == "targeted":
        run(output, output, name, mode, target, None, {}, tap=True, invoke=invoke)
    else:
        emit(name, result=invoke())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("app")
    parser.add_argument("title")
    parser.add_argument("bundle")
    parser.add_argument("route", choices=["native", "targeted", "targeted-front"])
    parser.add_argument("gesture", choices=["hover", "drag"])
    parser.add_argument("mode", choices=["type", "mark"])
    parser.add_argument("points", nargs="+")
    options = parser.parse_args()
    options.output.mkdir(exist_ok=True)
    trial(**vars(options))
