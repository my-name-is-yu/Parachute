import argparse
import json
from pathlib import Path
import subprocess
import time

import smoke
import takeover_lab as lab

ROOT, PROXY, CLIENT, BIN = smoke.ROOT, smoke.PROXY, smoke.CLIENT, smoke.BIN
EVENTS = ROOT / ".work" / "events"
OPERATIONS = ("click", "right", "hover", "drag", "key", "shortcut", "scroll", "double")


def point(mode, pid, label):
    output = subprocess.check_output([CLIENT, mode, pid, "AXButton", label], text=True, timeout=3)
    return output.split()


def run(out, pid, variant, route, operation):
    identity = lab.rows(out / "identify.jsonl")[-1]
    if variant == "origin":
        x, y = point("origin-point", pid, "Fixture increment")
        xy = (x, str(float(y) + 42))
        if route == "hid-control":
            status = lab.invoke(out / "send.log", EVENTS, route, operation, pid, str(identity["b"]),
                                "Parachute Takeover B", *xy, pid)
            time.sleep(0.25)
            canvas = [r["kind"] for r in lab.rows(out / "page.jsonl") if r["kind"].startswith("canvas-")]
            result = {"route": route, "sendStatus": status, "canvas": canvas}
            (out / "result.json").write_text(json.dumps(result) + "\n")
            print(out.name, json.dumps(result), flush=True)
            return result
        return measure(out, pid, pid, str(identity["b"]), "Parachute Takeover B",
                       xy, route, operation)
    flags = ["--test-input"]
    if variant == "first":
        flags.append("--first-mouse")
    if variant == "pass":
        flags.append("--pass-through")
    if variant == "bridge":
        flags.append("--app-click")
    with lab.child(out / "proxy.jsonl", PROXY, str(identity["b"]), *flags):
        ready = lab.wait_for(out / "proxy.jsonl", lambda r: r["kind"] == "ready")
        proxy = str(ready["pid"])
        xy = point("point", proxy, "Fixture increment")
        return measure(out, pid, proxy, str(ready["wid"]), "Parachute AX Proxy", xy, route, operation)


def measure(out, pid, dst, wid, title, point_xy, route, operation):
    with lab.child(out / "watch.jsonl", BIN, "watch", pid):
        baseline = lab.wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch" and r["aFocused"])
        with lab.child(out / "human.jsonl", BIN, "human", pid) as human:
            start = lab.wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-key" and r["i"] == 3)
            if route == "ax":
                status = lab.invoke(out / "send.log", CLIENT, "press", dst, "AXButton", "Fixture increment")
            else:
                status = lab.invoke(out / "send.log", EVENTS, route, operation, dst, wid, title, *point_xy, pid)
            human.wait(timeout=8)
            time.sleep(0.2)
    page = lab.rows(out / "page.jsonl")
    watch = [r for r in lab.rows(out / "watch.jsonl") if r["t"] >= start["t"]]
    a = sorted((row for row in page if row["role"] == "A" and row["kind"] == "input"), key=lambda r: r["seq"])
    proxy = lab.rows(out / "proxy.jsonl")
    canvas = [r["kind"] for r in page if r["kind"].startswith("canvas-")]
    result = dict(route=route, op=operation, sendStatus=status,
                  app=[r["type"] for r in proxy if r["kind"] == "app-input"],
                  window=[r["type"] for r in proxy if r["kind"] == "window-input"],
                  surface=[r["type"] for r in proxy if r["kind"] == "surface-input"],
                  axRelays=sum(r["kind"] == "relay" and r["status"] == 0 for r in proxy),
                  originClicks=max((r.get("clicks", 0) for r in page if r["role"] == "B"), default=0),
                  canvas=canvas, aExact=[r["human"] for r in a] == ["a" * n for n in range(1, 49)],
                  aBlur=any(r["role"] == "A" and r["kind"] == "blur" and r["received"] >= start["t"] for r in page),
                  aKey7=any(r["role"] == "A" and r.get("testKey") == "7" for r in page),
                  aShortcut=any(r["role"] == "A" and r["kind"] == "shortcut" for r in page),
                  bKey7=any(r["role"] == "B" and r.get("testKey") == "7" for r in page),
                  bShortcut=any(r["role"] == "B" and r["kind"] == "shortcut" for r in page),
                  focusStable=bool(watch) and all(r["aFocused"] and r["front"] == baseline["front"] and r["z"] == baseline["z"]
                                                  for r in watch),
                  cursorStable=bool(watch) and all((r["x"], r["y"]) == (baseline["x"], baseline["y"]) for r in watch))
    (out / "result.json").write_text(json.dumps(result) + "\n")
    print(out.name, json.dumps(result), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("variant", choices=["first", "no-first", "pass", "bridge", "origin"])
    parser.add_argument("route", choices=["pid", "sky", "hid", "hid-control", "ax"])
    parser.add_argument("operation", choices=OPERATIONS)
    args = parser.parse_args()
    if args.route == "hid-control" and (args.variant, args.operation) != ("origin", "click"):
        parser.error("hid-control requires origin click")
    if args.variant == "origin":
        lab.HTML += b"<script>" + (ROOT / "canvas.js").read_bytes() + b"</script>"
    lab.trial(args.out, lambda out, pid: run(out, pid, args.variant, args.route, args.operation), force=False, enhanced=True)
