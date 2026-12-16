import json
from pathlib import Path
import subprocess as sp
import sys
import time


def emit(row):
    print(json.dumps(row, ensure_ascii=False), flush=True)


def ready(path, process, kind, timeout=5):
    end = time.monotonic() + timeout
    while time.monotonic() < end and process.poll() is None:
        for line in path.read_text().splitlines():
            if line.startswith("{") and (row := json.loads(line)).get("kind") == kind:
                return row
        time.sleep(.05)
    raise RuntimeError(f"{kind} not ready: {path}")


def spawn(args, path):
    with path.open("w") as output:
        return sp.Popen(args, stdout=output, stderr=sp.DEVNULL)


def stop(process):
    if process.poll() is None:
        process.terminate()
        process.wait(timeout=3)


def main():
    panel, drive, display, windows, out = map(Path, sys.argv[1:])
    display_log = out / "display.jsonl"
    display_proc = spawn([display, "--persistent"], display_log)
    try:
        virtual = ready(display_log, display_proc, "virtual")
        emit(virtual)
        control_log = out / "control.jsonl"
        control = spawn([panel, "control"], control_log)
        try:
            human = ready(control_log, control, "ready")
            for screen in ("physical", "virtual"):
                for tracking in ("dispatch", "track"):
                    trial_panel(panel, drive, windows, out, human["pid"], virtual, screen, tracking)
        finally:
            stop(control)
    finally:
        stop(display_proc)


def trial_panel(panel, drive, windows, out, human, virtual, screen, tracking):
    path = out / f"{screen}-{tracking}.jsonl"
    target = spawn([panel, screen, tracking], path)
    try:
        window = ready(path, target, "ready")
        emit({"screen": screen, "tracking": tracking, **window})
        x, y, width, height = window["frame"]
        vx, vy = virtual["x"], virtual["y"]
        contained = (vx <= x and x + width <= vx + virtual["width"] and
                     vy <= y and y + height <= vy + virtual["height"])
        if contained != (screen == "virtual"):
            raise RuntimeError("unexpected panel placement")
        deadline = time.monotonic() + 5
        while True:
            result = sp.check_output([windows, "state", str(target.pid)], text=True, timeout=15)
            current = json.loads(result)
            if any(w["wid"] == window["wid"] and w["title"] == "Parachute Cursor B"
                   for w in current["windows"]):
                break
            if time.monotonic() >= deadline:
                raise RuntimeError("panel not available in CGWindowList")
            time.sleep(.05)
        for mode in (1, 2, 7):
            offset = path.stat().st_size
            result = sp.run([drive, str(mode), "drag", str(target.pid), str(window["wid"]),
                             str(human), "Parachute Cursor B", "145", "160", "110,10"],
                            capture_output=True, text=True, timeout=12)
            time.sleep(.5)
            with path.open() as log:
                log.seek(offset)
                observed = [json.loads(line) for line in log if line.startswith("{")]
            emit({"screen": screen, "tracking": tracking, "mode": mode, "exit": result.returncode,
                  "sender": json.loads(result.stdout) if result.stdout else None, "observed": observed})
    finally:
        stop(target)


if __name__ == "__main__":
    main()
