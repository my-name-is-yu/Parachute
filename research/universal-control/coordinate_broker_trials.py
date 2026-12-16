import argparse
from pathlib import Path
import subprocess
import uuid

from continuity import run
from harness import capture, emit, engine, window
from tracking_trials import park


def trial(output, app, title, pointer, points):
    target = window(app, title)
    if not target:
        return emit("coordinate-setup-refused", reason="target window unavailable or ambiguous")
    output.mkdir()
    journal = output / "journal"
    journal.mkdir(mode=0o700)
    park(*pointer)

    def dispatch():
        before = capture(target, output / "before.png")
        request = dict(id=str(uuid.uuid4()), points=[dict(x=x, y=y) for x, y in points])
        result = engine(journal, target, "coordinateDrag", **request)
        after = capture(target, output / "after.png")
        replay = engine(journal, target, "coordinateDrag", **request) if result.get("focusRecordsSent") else None
        if replay:
            assert replay["outcome"] == "duplicate", replay
        return dict(result=result, replay=replay, before=before, after=after)

    return run(output, journal, "coordinate-broker", "type", target, None, {}, tap=True, invoke=dispatch)


def pair(value):
    x, y = value.split(",")
    return float(x), float(y)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("app")
    parser.add_argument("title")
    parser.add_argument("pointer", type=pair)
    parser.add_argument("points", nargs="+", type=pair)
    trial(**vars(parser.parse_args()))
