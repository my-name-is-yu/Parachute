import argparse
from contextlib import nullcontext
from ctypes import CDLL, Structure, c_double
import json
from pathlib import Path
import subprocess
import time

from continuity import fixture
from harness import WORK, emit, read_log, wait_for


class Point(Structure):
    _fields_ = [("x", c_double), ("y", c_double)]


def park(x, y):
    warp = CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics").CGWarpMouseCursorPosition
    warp.argtypes = [Point]
    if warp(Point(x, y)):
        raise RuntimeError("Could not position the experimental cursor")


def matrix(output):
    cases = (
        ("baseline", "inactive", "accept", "always", "none", False),
        ("first-mouse", "inactive", "reject", "always", "none", False),
        ("physical-inside", "inactive", "accept", "always", "none", True),
        ("receiver-enter", "inactive", "accept", "always", "synth", False),
        ("tracking-option", "inactive", "accept", "key", "none", False),
        ("active-nonkey", "nonkey", "accept", "always", "none", False),
        ("active-key", "key", "accept", "always", "none", False),
        ("always-inside-key", "key", "accept", "always", "none", True),
        ("key-option-inside-key", "key", "accept", "key", "none", True),
        ("always-inside-nonkey", "nonkey", "accept", "always", "none", True),
        ("key-option-inside-nonkey", "nonkey", "accept", "key", "none", True),
        ("app-option-inside-nonkey", "nonkey", "accept", "app", "none", True),
        ("app-option-inside-inactive", "inactive", "accept", "app", "none", True),
    )
    binary = WORK / "fixture-tracking"
    for name, active, first, options, synth, inside in cases:
        path = output / f"{name}.target"
        with path.open("w") as log:
            receiver = subprocess.Popen([binary, "tracking-gate", active, first, options, synth], stdout=log, stderr=log)
            try:
                ready = wait_for(lambda: next((r for r in read_log(path) if r["event"] == "tracking-ready"), None))
                assert ready, path
                human = fixture(output / f"{name}.human", "mark") if active == "inactive" else nullcontext()
                with human:
                    x, y = ready["x"], ready["y"]
                    park(x + 200 if inside else x - 30, y + 140)
                    time.sleep(0.25)
                    result = subprocess.check_output([binary, "tracking-send", str(ready["pid"]), str(ready["wid"])],
                                                     text=True, timeout=5)
                    time.sleep(0.20)
                    trace = read_log(path)
                    before = next((r for r in trace if r["event"] == "tracking-before"), None)
                    valid = bool(before and [before[c] for c in ("active", "key", "inside")]
                                 == [active != "inactive", active == "key", inside])
                    emit(name, setup=dict(expectedActive=active != "inactive", expectedKey=active == "key",
                                         expectedInside=inside), before=before, valid=valid,
                         post=json.loads(result), trace=trace[1:])
                    assert valid, (name, before)
            finally:
                receiver.terminate()
                receiver.wait(timeout=5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir()
    matrix(args.output)
