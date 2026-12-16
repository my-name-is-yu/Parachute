import argparse
import json
from pathlib import Path
import subprocess
import time

from coordinate_relay_trials import WORK, proxy_gray, ready, rows, send, start, stop, windows


def held_change(before, after, proxy, region):
    baseline, width, sx, sy = proxy_gray(before, proxy)
    held, *_ = proxy_gray(after, proxy)
    x, y, w, h = region
    return sum(abs(held[row * width + col] - baseline[row * width + col]) >= 24
               for row in range(round(y * sy), round((y + h) * sy))
               for col in range(round(x * sx), round((x + w) * sx)))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app")
    parser.add_argument("title")
    parser.add_argument("output", type=Path)
    parser.add_argument("plan", type=Path, help="JSON array of [phase, x, y] in B-window points")
    parser.add_argument("--overlap", action="store_true")
    parser.add_argument("--tablet-trial", choices=["enter", "no-enter"])
    parser.add_argument("--tablet-log", type=Path)
    parser.add_argument("--identity", type=int, nargs=3, metavar=("PID", "WINDOW", "DISPLAY"))
    parser.add_argument("--feedback", type=Path,
                        help="JSON: held phase index, region, minimum changed pixels, continuation")
    parser.add_argument("--held-dwell", nargs=2, metavar=("INDEX", "SECONDS"),
                        help="override the pre-capture wait at one move in a fixed tablet plan")
    args = parser.parse_args()
    if args.tablet_trial and (not args.identity or not args.tablet_log or not args.tablet_log.is_file()):
        parser.error("tablet trials require a verified PID, window, display and receiver log")
    tablet_log_offset = args.tablet_log.stat().st_size if args.tablet_trial else 0
    plan = json.loads(args.plan.read_text())
    dwell_index = None
    if args.held_dwell is not None:
        try:
            dwell_index, dwell_seconds = int(args.held_dwell[0]), float(args.held_dwell[1])
        except ValueError:
            parser.error("--held-dwell expects an integer index and numeric seconds")
        if (args.tablet_trial != "enter" or args.feedback is not None
                or not 0 <= dwell_index < len(plan) or plan[dwell_index][0] != "move"
                or not 0 < dwell_seconds <= 1):
            parser.error("--held-dwell requires a registered fixed plan, a move index and 0 < seconds <= 1")
    feedback = json.loads(args.feedback.read_text()) if args.feedback else None
    alternate = None
    if feedback is not None:
        index = feedback["index"]
        if not 0 < index < len(plan) or plan[index][0] != "move":
            parser.error("feedback must sample a held move")
        alternate = plan[:index + 1] + feedback["continuation"]
        plan = plan[:index + 1] + [["up", *plan[index][1:]]]
    for candidate in (plan, alternate) if alternate is not None else (plan,):
        held = False
        for phase, _, _ in candidate:
            if args.tablet_trial and phase in {"tablet-enter", "tablet-leave"} and not held:
                continue
            if phase not in ({"move", "up"} if held else {"hover", "down"}):
                parser.error("plan must alternate complete press/drag/release cycles")
            held = phase != "up" if held else phase == "down"
        if held or not candidate:
            parser.error("plan must be nonempty and end unpressed")

    matches = [r for r in windows() if r["kCGWindowOwnerName"] == args.app
               and args.title in r.get("kCGWindowName", "")]
    if len(matches) != 1:
        raise RuntimeError("target window is not unique")
    target = matches[0]
    pid, wid = target["kCGWindowOwnerPID"], target["kCGWindowNumber"]
    if args.identity and [pid, wid] != args.identity[:2]:
        raise RuntimeError("verified target PID/window changed")
    box = target["kCGWindowBounds"]
    if feedback is not None:
        x, y, w, h = feedback["region"]
        if not (0 <= x < x + w <= box["Width"] and 0 <= y < y + h <= box["Height"]
                and feedback["minimum"] > 0):
            parser.error("feedback region and minimum must be positive and in bounds")
    output = args.output.resolve()
    output.mkdir()
    a_log, b_log = output / "human.jsonl", output / "relay.jsonl"
    a = b = tap = None
    try:
        a = start(["--human-local" if args.tablet_trial else "--human",
                   pid, wid, box["Width"], box["Height"], 1, "covered"], a_log, output / "human.err")
        human = ready(a, a_log, "human-ready")
        if human["coverRow"]["kCGWindowBounds"] != {**box, "Width": box["Width"] - 1}:
            raise RuntimeError("one-point cover did not match B")
        options = [f"--tablet-trial={args.tablet_trial}"] if args.tablet_trial else []
        b = start([pid, wid, output, "--legacy-preview", *options], b_log, output / "relay.err")
        proxy = ready(b, b_log, "relay-ready")
        if proxy["physicalIntersection"]:
            raise RuntimeError("B intersects the physical display")
        if args.identity and not any(screen["id"] == args.identity[2]
                                     and screen["overlapWidth"] == box["Width"]
                                     and screen["overlapHeight"] == box["Height"] for screen in proxy["screens"]):
            raise RuntimeError("B is not completely on the verified display")
        ready(b, b_log, "legacy-frame")
        with (output / "tap.jsonl").open("w") as trace:
            tap = subprocess.Popen([WORK / "mouse-tap", str(pid), "12"], stdout=trace, stderr=trace)

        def capture(index):
            for name, window in (("proxy", proxy["window"]), ("target", wid)):
                subprocess.run(["screencapture", "-x", "-o", f"-l{window}", output / f"{name}-{index}.png"],
                               check=True, timeout=3)

        def check_proximity(expected):
            with args.tablet_log.open("rb") as trace:
                trace.seek(tablet_log_offset)
                data = trace.read()
            if data.count(b"proximity change on tablet 59041:") != expected:
                raise RuntimeError("receiver did not confirm the expected proximity transition")
            if expected == 2 and b"event on tablet 59041 " not in data:
                raise RuntimeError("receiver did not confirm tablet stroke processing before exit")

        send(a, "hover", (85, 155))
        time.sleep(.2)
        if args.overlap:
            send(a, "down", (85, 155))
        capture("before")
        index = 0
        while index < len(plan):
            phase, x, y = plan[index]
            if args.overlap:
                send(a, "move", (110 + index * 12, 170 + index * 8))
            send(b, phase, (x * proxy["width"] / box["Width"], y * proxy["height"] / box["Height"]))
            wait = .75 if feedback is not None and index == feedback["index"] else .28
            time.sleep(dwell_seconds if index == dwell_index else wait)
            capture(index)
            if args.tablet_trial == "enter" and phase == "tablet-enter":
                check_proximity(1)
            if args.tablet_trial and phase == "tablet-leave":
                check_proximity(2 if args.tablet_trial == "enter" else 1)
            if feedback is not None and index == feedback["index"]:
                changed = held_change(output / "proxy-before.png", output / f"proxy-{index}.png",
                                      proxy, feedback["region"])
                reroute = changed >= feedback["minimum"]
                if reroute:
                    plan = alternate
                elif args.tablet_trial:
                    plan = [*plan, ["tablet-leave", x, y]]
                print(json.dumps({"held_phase": index, "changed_pixels": changed,
                                  "reroute": reroute, "executed_plan": plan}), flush=True)
            index += 1
        if args.overlap:
            send(a, "text", (0, 0))
            send(a, "up", (310, 290))
            time.sleep(.2)
        for phase in ("hover", "down", "up"):
            send(a, phase, (320, 300))
            time.sleep(.2)
        posts = [row["kind"] for row in rows(b_log) if row["event"] == "relay-post"]
        kinds = {"hover": 5, "down": 1, "move": 6, "up": 2}
        expected = [kinds[r[0]] for r in plan if r[0] in kinds]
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
