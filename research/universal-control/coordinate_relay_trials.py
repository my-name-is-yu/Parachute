import argparse
import json
from pathlib import Path
import secrets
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


def proxy_gray(path, proxy):
    width, height = round(proxy["width"]), round(proxy["height"])
    raw = subprocess.check_output(["ffmpeg", "-loglevel", "error", "-i", path,
                                   "-vf", f"crop={width}:{height}:0:ih-{height},format=gray",
                                   "-f", "rawvideo", "-"])
    return raw, width, width / proxy["targetWidth"], height / proxy["targetHeight"]


def proxy_target(path, proxy):
    raw, width, sx, sy = proxy_gray(path, proxy)
    rightmost = [x for y in range(round(340 * sy), round(390 * sy))
                 for x in range(round(330 * sx), round(510 * sx)) if raw[y * width + x] < 64]
    if rightmost:
        return round(max(rightmost) / sx - 14), 490


def marquee_top(path, before, proxy):
    raw, width, sx, sy = proxy_gray(path, proxy)
    baseline, *_ = proxy_gray(before, proxy)
    for y in range(round(370 * sy), round(437 * sy)):
        if sum(raw[y * width + x] - baseline[y * width + x] >= 45
               for x in range(round(625 * sx), round(671 * sx))) >= 5:
            return round(y / sy)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app")
    parser.add_argument("document")
    parser.add_argument("mode", choices=["a-solo", "b-solo", "overlap"])
    parser.add_argument("output", type=Path)
    parser.add_argument("--tablet-point", action="store_true")
    parser.add_argument("--ink", action="store_true", help="score the prepared white Krita canvas with ffmpeg")
    parser.add_argument("--reveal-strip", type=int, default=0, help="leave this many right-edge points of B uncovered")
    parser.add_argument("--fps", type=int, choices=[1, 15, 60], default=15)
    parser.add_argument("--prime", choices=["none", "focus", "both"], default="both")
    parser.add_argument("--legacy-capture", action="store_true")
    parser.add_argument("--legacy-preview", action="store_true")
    parser.add_argument("--hover-only", action="store_true", help="send two independent hovers with no A or B clicks")
    parser.add_argument("--placement", choices=["uncovered", "covered"], help="put A on the physical display")
    parser.add_argument("--adaptive", action="store_true", help="select B's second stroke from the proxy screenshot")
    parser.add_argument("--held-feedback", action="store_true", help="read the proxy before releasing B's first drag")
    parser.add_argument("--fork", type=int, choices=[0, 1], help="pin the first drag variant for a matched comparison")
    cli = parser.parse_args()
    if cli.adaptive and (cli.app != "Krita" or cli.mode != "overlap" or cli.hover_only):
        parser.error("--adaptive requires a Krita overlap trial with strokes")
    if cli.held_feedback and (cli.app not in {"Krita", "Blender"} or cli.mode == "b-solo"
                              or cli.adaptive or cli.hover_only or cli.placement != "covered"):
        parser.error("--held-feedback requires a covered Krita or Blender overlap/A-only arm")
    if cli.fork is not None and not cli.held_feedback:
        parser.error("--fork requires --held-feedback")
    if cli.hover_only and cli.mode != "b-solo":
        parser.error("--hover-only requires b-solo")
    if cli.placement == "uncovered" and cli.reveal_strip:
        parser.error("--reveal-strip with virtual placement requires --placement covered")
    output = cli.output.resolve()
    output.mkdir()
    targets = [row for row in windows() if row["kCGWindowOwnerName"] == cli.app
               and cli.document in row.get("kCGWindowName", "")]
    if len(targets) != 1:
        raise RuntimeError(f"Expected one {cli.app} window matching {cli.document!r}, found {len(targets)}")
    target = targets[0]
    pid, wid = target["kCGWindowOwnerPID"], target["kCGWindowNumber"]
    box = target["kCGWindowBounds"]
    expected_width = box["Width"] - abs(cli.reveal_strip)
    human_log, relay_log = output / "human.jsonl", output / "relay.jsonl"
    human = relay = None
    first, second = KRITA_FIRST, KRITA_SECOND
    if cli.app == "Blender":
        first, second = [(660, 459), (660, 434), (660, 410), (660, 384), (660, 356)], [(660, 459), (660, 414)]
    elif cli.app == "Tiled":
        first, second = [(450, 270), (480, 290), (510, 315), (550, 350)], [(570, 310), (605, 365)]
    try:
        layout = [cli.placement] if cli.placement else []
        human = start(["--human", pid, wid, box["Width"], box["Height"], cli.reveal_strip, *layout],
                      human_log, output / "human.err")
        a = ready(human, human_log, "human-ready")
        if not cli.placement and (a["level"] <= target["kCGWindowLayer"] or (a["x"], a["y"], a["width"], a["height"]) != (
            box["X"] + max(-cli.reveal_strip, 0), box["Y"], expected_width, box["Height"]
        )):
            raise RuntimeError("A did not cover the intended region of B")
        if cli.placement == "covered":
            cover = a["coverRow"]
            if cover.get("kCGWindowLayer", -1) <= target["kCGWindowLayer"] or cover.get("kCGWindowBounds") != {
                **box, "X": box["X"] + max(-cli.reveal_strip, 0), "Width": expected_width,
            }:
                raise RuntimeError("Virtual cover does not match the requested bounds/level")
        print(json.dumps({"target": wid, "human": a["window"], "cover": a["cover"] if cli.placement else a["window"],
                          "mode": cli.mode, "target_bounds": box, "placement": cli.placement,
                          "reveal_strip": cli.reveal_strip}), flush=True)
        if cli.mode != "a-solo":
            options = ["--tablet-point"] if cli.tablet_point else []
            options.extend([f"--fps={cli.fps}", f"--prime={cli.prime}"])
            if cli.legacy_capture:
                options.append("--legacy-capture")
            if cli.adaptive or cli.legacy_preview or cli.held_feedback:
                options.append("--legacy-preview")
            relay = start([pid, wid, output, *options], relay_log, output / "relay.err")
            b = ready(relay, relay_log, "relay-ready")
            if cli.placement and b["physicalIntersection"]:
                raise RuntimeError("B still intersects the physical display")
            ready(relay, relay_log, "legacy-frame" if cli.held_feedback else "relay-frame")

        def b_point(phase, point):
            if relay:
                send(relay, phase, (point[0] * b["width"] / b["targetWidth"],
                                    point[1] * b["height"] / b["targetHeight"]))

        def snapshot(label):
            if relay:
                subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", output / f"b-{label}.png"], check=True)

        def preview_snapshot(path):
            subprocess.run(["screencapture", "-x", "-o", f"-l{b['window']}", path], check=True)

        def a_point(phase, point):
            if cli.mode != "b-solo":
                send(human, phase, point)

        subprocess.run(["screencapture", "-x", output / "covered-desktop.png"], check=True)
        snapshot("before")
        if relay and (cli.adaptive or cli.legacy_preview or cli.held_feedback):
            preview_snapshot(output / "proxy-before.png")
        if cli.adaptive:
            before = output / "proxy-before.png"
            if proxy_target(before, b) is not None:
                raise RuntimeError("adaptive search region is not blank before stroke 1")
            first = [(270, 325), (285, 360), (310, 343), (325, 365), (secrets.choice([365, 420, 475]), 365)]
        if cli.held_feedback:
            fork = cli.fork if cli.fork is not None else secrets.randbelow(2)
            if cli.app == "Krita":
                first = [(270, 325), (285, 360), (310, 343), (325, 365), ([365, 475][fork], 365)]
                if relay and proxy_target(output / "proxy-before.png", b) is not None:
                    raise RuntimeError("held-feedback search region is not blank before stroke 1")
            else:
                first = [*first[:3], (660, 398), (660, 386)] if fork == 0 else [
                    *first[:3], (660, 414), (660, 410)]
        if cli.hover_only:
            b_point("hover", (275, 355))
            time.sleep(.3)
            snapshot("hover")
            b_point("hover", (300, 470))
            time.sleep(.3)
            snapshot("after")
            return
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
                if cli.adaptive or cli.legacy_preview:
                    preview_snapshot(output / "proxy-held.png")
                a_point("text", (0, 0))
        if cli.held_feedback:
            frame = output / "proxy-feedback-held.png"
            second = None
            detected = None
            if relay:
                preview_snapshot(frame)
                if cli.app == "Krita":
                    detected = proxy_target(frame, b)
                    if detected is not None:
                        x, y = detected
                        direction = 1 if x < 420 else -1
                        second = [detected, (x + 22 * direction, 510), (x + 45 * direction, 485),
                                  (x + 65 * direction, 510)]
                else:
                    detected = marquee_top(frame, output / "proxy-before.png", b)
                    if detected is not None:
                        dx = -25 if detected < 398 else 25
                        second = [(660, 459), (660 + dx, 442), (660 + 2 * dx, 425), (660 + 3 * dx, 408)]
            print(json.dumps({"held_feedback": frame.name if relay else None, "detected": detected,
                              "first": first, "second": second}), flush=True)
        b_point("up", first[-1])
        time.sleep(.30)
        snapshot("first-up")
        if cli.adaptive:
            for index in range(8):
                frame = output / f"proxy-feedback-{index}.png"
                preview_snapshot(frame)
                selected = proxy_target(frame, b)
                if selected is not None:
                    break
                time.sleep(.1)
            if selected is None:
                raise RuntimeError("no first-stroke mark appeared in proxy pixels")
            second = [selected, (selected[0] + 22, 510), (selected[0] + 45, 485), (selected[0] + 65, 510)]
            (output / "adaptive.json").write_text(json.dumps({
                "frame": frame.name, "selected": selected,
                "observed_error": abs(selected[0] - first[-1][0]), "second": second,
            }) + "\n")
        if second:
            b_point("hover", second[0])
        time.sleep(.18)
        if second:
            b_point("down", second[0])
        for index in range(len(second) - 1 if second else 3):
            a_point("move", (245 + index * 25, 255 + index * 15))
            if second:
                b_point("move", second[index + 1])
            time.sleep(.22)
        if cli.held_feedback and second:
            snapshot("second-held")
            preview_snapshot(output / "proxy-second-held.png")
        if second:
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
        if relay and (cli.adaptive or cli.legacy_preview or cli.held_feedback):
            preview_snapshot(output / "proxy-after.png")
        subprocess.run(["screencapture", "-x", output / "after-desktop.png"], check=True)
        stop(human)
        human = None
        time.sleep(.5)
        snapshot("uncovered")
    finally:
        try:
            stop(relay)
        finally:
            stop(human)
    a_rows = rows(human_log)
    b_rows = rows(relay_log) if relay_log.exists() else []
    posts = [row for row in b_rows if row["event"] == "relay-post"]
    def during(event):
        return [row for row in b_rows if row["event"] == event and posts
                and posts[0]["time"] <= row["received"] <= posts[-1]["time"]]

    print(json.dumps({
        "a_sent": [row["phase"] for row in a_rows if row["event"] == "human-post"],
        "a_received": [row["phase"] for row in a_rows if row["event"] == "human-receipt"],
        "a_text": "".join(row["characters"] for row in a_rows if row["event"] == "human-text"),
        "b_events": [row["kind"] for row in posts],
        "b_shared_down": sum(row.get("sharedLeft", False) for row in b_rows),
        "b_frames": sum(row["event"] == "relay-frame" for row in b_rows),
        "b_frames_during": len(during("relay-frame")),
        "b_sck_complete_during": sum(row["status"] == 0 for row in during("relay-sample")),
        "b_legacy_during": len(during("legacy-frame")),
        "ink": {p.stem: ink(p) for p in sorted(output.glob("b-*.png"))} if cli.ink else None,
        "refused": [row for row in a_rows + b_rows if "refused" in row["event"]],
    }))


if __name__ == "__main__":
    main()
