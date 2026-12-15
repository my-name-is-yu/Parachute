import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import statistics
import subprocess
import time

import smoke
import takeover_lab as lab

STATES = ("normal", "behind", "occluded", "offscreen", "other-space", "virtual", "virtual-proxy", "minimized", "multiple")


def median(values):
    return round(statistics.median(values), 3) if values else None


def measure(out, pid, state, still):
    identity = lab.rows(out / "identify.jsonl")[-1]
    a, b = str(identity["a"]), str(identity["b"])
    placement = None
    with ExitStack() as stack:
        flags = ("--also=" + a,) if state == "multiple" else ()
        if state in ("occluded", "offscreen"):
            placement = lab.invoke(out / "placement.jsonl", smoke.BIN, "place-behind", pid, state)
        elif state in ("virtual", "virtual-proxy"):
            path = out / "display.jsonl"
            stack.enter_context(lab.child(path, lab.ROOT / ".work/virtual-display", "30"))
            display = lab.wait_for(path, lambda r: r["kind"] == "virtual")
            time.sleep(.6)
            lab.invoke(out / "virtual-layout.jsonl", smoke.BIN, "layout", pid)
            lab.invoke(out / "displays-before.jsonl", smoke.BIN, "display-spaces")
            if state == "virtual":
                placement = lab.invoke(out / "placement.log", smoke.CLIENT, "video-place", pid, "display", str(display["did"]))
                time.sleep(.6)
            else:
                flags += ("--display=" + str(display["did"]),)
            lab.invoke(out / "windows-after.jsonl", smoke.BIN, "identify", pid)
        elif state == "normal":
            placement = lab.invoke(out / "placement.log", smoke.CLIENT, "video-place", pid, "front")
        path = out / "proxy.jsonl"
        proxy = stack.enter_context(lab.child(path, smoke.PROXY, b, "--video", "--metrics", *flags))
        panel = lab.wait_for(path, lambda r: r["kind"] == "ready")
        try:
            lab.wait_for(path, lambda r: r["kind"] in ("video-start", "video-missing", "video-error", "video-permission"))
        except RuntimeError:
            pass
        if still:
            lab.wait_for(path, lambda r: r["kind"] == "video-frame" and r["queued"])
            time.sleep(0.3)
            subprocess.run(["screencapture", "-x", "-o", "-l", str(panel["wid"]), str(out / "proxy.png")], check=True)
        if state == "minimized":
            placement = lab.invoke(out / "placement.log", smoke.CLIENT, "video-place", pid, "minimize")
            time.sleep(0.35)
        if state == "other-space":
            original = subprocess.check_output([smoke.CLIENT, "space-state", b], text=True)
            (out / "space-before.json").write_text(original)
            stack.callback(lab.invoke, out / "exit-space.log", smoke.CLIENT, "video-place", pid, "exit-space")
            placement = lab.invoke(out / "placement.log", smoke.CLIENT, "video-place", pid, "enter-space")
            time.sleep(1.25)
            lab.invoke(out / "space-after.json", smoke.CLIENT, "space-state", b)
            lab.invoke(out / "active-spaces.jsonl", smoke.BIN, "display-spaces")
        lab.invoke(out / "window-state.jsonl", smoke.BIN, "identify", pid)
        start = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
        samples = []
        for index in range(12):
            if index == 4:
                before = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
                lab.invoke(out / "press.log", smoke.CLIENT, "press", str(proxy.pid), "AXButton", "Fixture increment")
            sample = subprocess.check_output(["ps", "-o", "%cpu=,rss=", "-p", str(proxy.pid)], text=True)
            cpu, rss = map(float, sample.split())
            samples.append({"cpu": cpu, "rssKiB": rss})
            time.sleep(0.25)
        end = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
        events = lab.rows(path)
        pages = lab.rows(out / "page.jsonl")
        clicked = next((r["received"] for r in pages if r["kind"] == "count" and r["received"] >= before), None)
        frames = {}
        for wid in (b, a) if state == "multiple" else (b,):
            delivered = [r for r in events if r.get("origin") == int(wid) and r["kind"] == "video-frame"
                         and start <= r["t"] <= end]
            queued = [r for r in delivered if r["queued"]]
            frames[wid] = {"queuedFps": round(len(queued) * 1e9 / (end - start), 2),
                           "delivered": len(delivered), "queued": len(queued),
                           "captureAgeMsMedian": median([r["captureAgeMs"] for r in queued if r["captureAgeMs"] >= 0])}
        refresh = [r["elapsedMs"] for r in events if r["kind"] in ("branch-refresh", "branch-diff")]
        (out / "resources.json").write_text(json.dumps(samples) + "\n")
        result = {"state": state, "placementStatus": placement, "frames": frames,
                  "proxyCpuPercentMedian": median([r["cpu"] for r in samples]),
                  "proxyRssMiBMedian": median([r["rssKiB"] / 1024 for r in samples]),
                  "branchRefreshMsMedian": median(refresh), "branchRefreshSamples": len(refresh),
                  "invokeToDomMs": round((clicked - before) / 1e6, 3) if clicked else None}
        (out / "result.json").write_text(json.dumps(result) + "\n")
        print(out.name, json.dumps(result), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--states", nargs="+", choices=STATES, default=STATES)
    parser.add_argument("--reps", type=int, default=3)
    parser.add_argument("--still", action="store_true")
    args = parser.parse_args()
    args.out.mkdir()
    for state in args.states:
        for rep in range(1, args.reps + 1):
            try:
                lab.trial(args.out / f"{state}-{rep}", lambda out, pid: measure(out, pid, state, args.still),
                          force=False, enhanced=True, cover=state == "occluded")
            except (RuntimeError, TimeoutError, subprocess.SubprocessError) as error:
                print(f"{state}-{rep} setup or measurement failure: {error}", flush=True)
