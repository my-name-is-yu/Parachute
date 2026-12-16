import argparse
import json
from pathlib import Path
import subprocess
import time


ROOT = Path(__file__).resolve().parent
WORK = ROOT / ".work"
KRITA_FIRST = [(300, 325), (325, 370), (365, 330), (410, 370), (455, 330)]
KRITA_SECOND = [(300, 470), (335, 505), (385, 490), (430, 530)]


def rows(path):
    return [json.loads(line) for line in path.read_text().splitlines() if line.endswith("}")]


def ready(process, log, event):
    for _ in range(160):
        for row in rows(log):
            if row["event"] == event:
                return row
        if process.poll() is not None:
            break
        time.sleep(.05)
    raise RuntimeError(f"{event} unavailable; see {log}")


def send(process, phase, point):
    process.stdin.write(json.dumps(dict(phase=phase, x=point[0], y=point[1])) + "\n")
    process.stdin.flush()


def start(args, log, stderr):
    with log.open("w") as stdout, stderr.open("w") as errors:
        return subprocess.Popen([WORK / "coordinate-relay", *map(str, args)], stdin=subprocess.PIPE,
                                stdout=stdout, stderr=errors, text=True)


def stop(process):
    if process is not None:
        process.stdin.close()
        process.wait(timeout=8)


def windows():
    return json.loads(subprocess.check_output([WORK / "control", "--windows"]))


def ink(path):
    raw = subprocess.check_output(["ffmpeg", "-loglevel", "error", "-i", path,
                                   "-vf", "crop=180:250:285:305", "-f", "rawvideo", "-pix_fmt", "gray", "-"])
    points = KRITA_FIRST + KRITA_SECOND
    hits = sum(any(raw[(y - 305 + dy) * 180 + x - 285 + dx] < 64
                   for dx in range(-3, 4) for dy in range(-3, 4)) for x, y in points)
    return {"dark_pixels": sum(value < 64 for value in raw), "waypoints": hits}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app")
    parser.add_argument("document")
    parser.add_argument("mode", choices=["a-solo", "b-solo", "overlap"])
    parser.add_argument("output", type=Path)
    parser.add_argument("--tablet-point", action="store_true")
    parser.add_argument("--ink", action="store_true", help="score the prepared white Krita canvas with ffmpeg")
    parser.add_argument("--reveal-strip", type=int, default=0, help="leave this many right-edge points of B uncovered")
    cli = parser.parse_args()
    output = cli.output.resolve()
    output.mkdir()
    targets = [row for row in windows() if row["kCGWindowOwnerName"] == cli.app
               and cli.document in row.get("kCGWindowName", "")]
    if len(targets) != 1:
        raise RuntimeError(f"Expected one {cli.app} window matching {cli.document!r}, found {len(targets)}")
    target = targets[0]
    pid, wid = target["kCGWindowOwnerPID"], target["kCGWindowNumber"]
    box = target["kCGWindowBounds"]
    expected_width = box["Width"] - cli.reveal_strip
    human_log, relay_log = output / "human.jsonl", output / "relay.jsonl"
    human = relay = None
    first, second = KRITA_FIRST, KRITA_SECOND
    if cli.app == "Blender":
        first, second = [(660, 459), (660, 434), (660, 410), (660, 384), (660, 356)], [(660, 459), (660, 414)]
    elif cli.app == "Tiled":
        first, second = [(450, 270), (480, 290), (510, 315), (550, 350)], [(570, 310), (605, 365)]
    try:
        human = start(["--human", pid, wid, box["Width"], box["Height"], cli.reveal_strip],
                      human_log, output / "human.err")
        a = ready(human, human_log, "human-ready")
        if a["level"] <= target["kCGWindowLayer"] or (a["x"], a["y"], a["width"], a["height"]) != (
            box["X"], box["Y"], expected_width, box["Height"]
        ):
            raise RuntimeError("A did not cover the intended region of B")
        print(json.dumps({"covered": wid, "cover": a["window"], "cover_level": a["level"], "mode": cli.mode,
                          "reveal_strip": cli.reveal_strip}), flush=True)
        if cli.mode != "a-solo":
            options = ["--tablet-point"] if cli.tablet_point else []
            relay = start([pid, wid, output, *options], relay_log, output / "relay.err")
            b = ready(relay, relay_log, "relay-ready")
            ready(relay, relay_log, "relay-frame")

        def b_point(phase, point):
            if relay:
                send(relay, phase, (point[0] * b["width"] / b["targetWidth"],
                                    point[1] * b["height"] / b["targetHeight"]))

        def snapshot(label):
            if relay:
                subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", output / f"b-{label}.png"], check=True)

        def a_point(phase, point):
            if cli.mode != "b-solo":
                send(human, phase, point)

        subprocess.run(["screencapture", "-x", output / "covered-desktop.png"], check=True)
        snapshot("before")
        a_point("hover", (85, 155))
        time.sleep(.18)
        a_point("down", (85, 155))
        time.sleep(.18)
        b_point("hover", (first[0][0] - 25, first[0][1] + 30))
        time.sleep(.27)
        snapshot("hover")
        b_point("down", first[0])
        for index, point in enumerate(first[1:]):
            a_point("move", (115 + index * 30, 175 + index * 20))
            b_point("move", point)
            time.sleep(.22 if index != 1 else .55)
            if index == 1:
                snapshot("held")
                a_point("text", (0, 0))
        b_point("up", first[-1])
        time.sleep(.30)
        snapshot("first-up")
        b_point("hover", second[0])
        time.sleep(.18)
        b_point("down", second[0])
        for index, point in enumerate(second[1:]):
            a_point("move", (245 + index * 25, 255 + index * 15))
            b_point("move", point)
            time.sleep(.22)
        b_point("up", second[-1])
        time.sleep(.12)
        a_point("up", (310, 290))
        time.sleep(.22)
        a_point("hover", (320, 300))
        time.sleep(.22)
        a_point("down", (320, 300))
        time.sleep(.16)
        a_point("up", (320, 300))
        time.sleep(.3)
        snapshot("after")
        subprocess.run(["screencapture", "-x", output / "after-desktop.png"], check=True)
    finally:
        try:
            stop(relay)
        finally:
            stop(human)
    snapshot("uncovered")
    a_rows = rows(human_log)
    b_rows = rows(relay_log) if relay_log.exists() else []
    print(json.dumps({
        "a_sent": [row["phase"] for row in a_rows if row["event"] == "human-post"],
        "a_received": [row["phase"] for row in a_rows if row["event"] == "human-receipt"],
        "a_text": "".join(row["characters"] for row in a_rows if row["event"] == "human-text"),
        "b_events": [row["kind"] for row in b_rows if row["event"] == "relay-post"],
        "b_shared_down": sum(row.get("sharedLeft", False) for row in b_rows),
        "b_frames": sum(row["event"] == "relay-frame" for row in b_rows),
        "ink": {p.stem: ink(p) for p in sorted(output.glob("b-*.png"))} if cli.ink else None,
        "refused": [row for row in a_rows + b_rows if "refused" in row["event"]],
    }))


if __name__ == "__main__":
    main()
