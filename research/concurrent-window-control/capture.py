import argparse
import contextlib
import pathlib
import signal
import time

from run import FIXTURE, PROBE, ROOT, child, invoke, records, wait_for


DISPLAY = ROOT / ".work/display-probe"
VIRTUAL = ROOT / ".work/virtual-display"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True, type=pathlib.Path)
    parser.add_argument("--virtual", action="store_true")
    parser.add_argument("--other-space", action="store_true")
    args = parser.parse_args()
    out = args.out
    out.mkdir(parents=True)
    with contextlib.ExitStack() as stack:
        def launch(log, *cmd):
            return stack.enter_context(child(out / log, *cmd))
        def ready(log, role):
            return wait_for(out / log, lambda v: v["kind"] == "ready" and v["role"] == role)
        launch("B.jsonl", FIXTURE, "B")
        b = ready("B.jsonl", "B")
        wait_for(out / "B.jsonl", lambda v: v["kind"] == "ui" and v["key"])
        if invoke(out / "draft.jsonl", PROBE, "agent", "ax", str(b["pid"]), str(b["wid"]),
                  "text", *map(str, b["entry"])):
            raise RuntimeError("could not set B's test draft")
        target = [str(b["pid"]), str(b["wid"])]
        def call(log, command, *coords):
            invoke(out / f"{log}.jsonl", DISPLAY, command, *target, *map(str, coords),
                   timeout=8 if command == "capture" else 4)
            return records(out / f"{log}.jsonl")
        def capture(label, clock):
            log = call(label, "capture", *clock)
            frames = [r for r in log if r["kind"] == "capture"]
            unique = len({r["clockHash"] for r in frames if r["clockHash"] != "missing"})
            print(label, "frames:", len(frames), "unique clock crops:", unique, flush=True)
            return frames
        initial = capture("front", b["clock"])
        if not initial:
            raise RuntimeError("foreground capture failed; see front.jsonl")
        launch("A.jsonl", FIXTURE, "A")
        a = ready("A.jsonl", "A")
        time.sleep(.22)
        capture("behind-visible", b["clock"])
        with child(out / "cover.jsonl", FIXTURE, "Cover"):
            cover = ready("cover.jsonl", "Cover")
            x, y, w, h = b["frame"]
            cx, cy, cw, ch = cover["frame"]
            if not (cx <= x and cy <= y and cx + cw >= x + w and cy + ch >= y + h):
                raise RuntimeError("cover does not overlap B")
            time.sleep(.22)
            capture("fully-occluded", b["clock"])
        if args.other_space:
            input("Switch to a different macOS Space without moving B, then wait for the timer after Enter. ")
            time.sleep(5)
            capture("other-space-manual", b["clock"])
        call("minimize", "minimize")
        try:
            time.sleep(.25)
            capture("minimized", b["clock"])
        finally:
            call("restore-minimize", "restore")
        if args.virtual:
            before = initial[0]
            new_log = out / "virtual.jsonl"
            with child(new_log, VIRTUAL):
                v = wait_for(new_log, lambda r: r["kind"] == "virtual")
                launch("observer.jsonl", PROBE, "observe", str(a["wid"]), str(b["wid"]))
                new = (v["x"] + 100, v["y"] + 100)
                try:
                    call("move-virtual", "move", *new)
                    time.sleep(.22)
                    capture("virtual-window", (b["clock"][0] + new[0] - before["x"],
                                               b["clock"][1] + new[1] - before["y"]))
                finally:
                    call("restore-position", "move", before["x"], before["y"])
                    capture("after-restore", b["clock"])
            invoke(out / "environment-after-teardown.jsonl", PROBE, "env")


if __name__ == "__main__":
    def stop(_sig, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)
    main()
