import argparse
import json
from pathlib import Path
import subprocess
import time

from coordinate_relay_trials import WORK, ready, rows, send, start, stop, windows


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app")
    parser.add_argument("title")
    parser.add_argument("output", type=Path)
    parser.add_argument("plan", type=Path, help="JSON array of [phase, x, y] in B-window points")
    parser.add_argument("--overlap", action="store_true")
    args = parser.parse_args()
    plan = json.loads(args.plan.read_text())
    held = False
    for phase, _, _ in plan:
        if phase not in ({"move", "up"} if held else {"hover", "down"}):
            parser.error("plan must alternate complete press/drag/release cycles")
        held = phase != "up" if held else phase == "down"
    if held or not plan:
        parser.error("plan must be nonempty and end unpressed")

    matches = [r for r in windows() if r["kCGWindowOwnerName"] == args.app
               and args.title in r.get("kCGWindowName", "")]
    if len(matches) != 1:
        raise RuntimeError("target window is not unique")
    target = matches[0]
    pid, wid = target["kCGWindowOwnerPID"], target["kCGWindowNumber"]
    box = target["kCGWindowBounds"]
    output = args.output.resolve()
    output.mkdir()
    a_log, b_log = output / "human.jsonl", output / "relay.jsonl"
    a = b = tap = None
    try:
        a = start(["--human", pid, wid, box["Width"], box["Height"], 1, "covered"], a_log, output / "human.err")
        human = ready(a, a_log, "human-ready")
        if human["coverRow"]["kCGWindowBounds"] != {**box, "Width": box["Width"] - 1}:
            raise RuntimeError("one-point cover did not match B")
        b = start([pid, wid, output, "--legacy-preview"], b_log, output / "relay.err")
        proxy = ready(b, b_log, "relay-ready")
        if proxy["physicalIntersection"]:
            raise RuntimeError("B intersects the physical display")
        ready(b, b_log, "legacy-frame")
        with (output / "tap.jsonl").open("w") as trace:
            tap = subprocess.Popen([WORK / "mouse-tap", str(pid), "12"], stdout=trace, stderr=trace)

        def capture(index):
            for name, window in (("proxy", proxy["window"]), ("target", wid)):
                subprocess.run(["screencapture", "-x", "-o", f"-l{window}", output / f"{name}-{index}.png"],
                               check=True, timeout=3)

        send(a, "hover", (85, 155))
        time.sleep(.2)
        if args.overlap:
            send(a, "down", (85, 155))
        capture("before")
        for index, (phase, x, y) in enumerate(plan):
            if args.overlap:
                send(a, "move", (110 + index * 12, 170 + index * 8))
            send(b, phase, (x * proxy["width"] / box["Width"], y * proxy["height"] / box["Height"]))
            time.sleep(.28)
            capture(index)
        if args.overlap:
            send(a, "text", (0, 0))
            send(a, "up", (310, 290))
            time.sleep(.2)
        for phase in ("hover", "down", "up"):
            send(a, phase, (320, 300))
            time.sleep(.2)
        posts = [row["kind"] for row in rows(b_log) if row["event"] == "relay-post"]
        expected = [{"hover": 5, "down": 1, "move": 6, "up": 2}[r[0]] for r in plan]
        if posts != expected or any("refused" in r["event"] for log in (a_log, b_log) for r in rows(log)):
            raise RuntimeError("phase dispatch or continuity guard failed")
        tap.wait(timeout=13)
        ingress = [r for r in rows(output / "tap.jsonl") if r["fields"]["45"] != 0]
        if [r["type"] for r in ingress] != expected:
            raise RuntimeError("tagged PID tap did not observe the complete phase sequence")
        print(json.dumps({"posted": posts, "target_bounds": box, "overlap": args.overlap}))
    finally:
        try:
            stop(b)
        finally:
            stop(a)
            if tap is not None:
                tap.terminate()
                tap.wait(timeout=3)


if __name__ == "__main__":
    main()
