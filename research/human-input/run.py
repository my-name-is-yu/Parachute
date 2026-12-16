#!/usr/bin/env python3
import argparse
import base64
import collections
import functools
import hashlib
import http.server
import json
import math
import os
from pathlib import Path
import plistlib
import queue
import signal
import socket
import statistics
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request

HERE = Path(__file__).resolve().parent
WORK = HERE / ".work"
CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
CHROME_LAB = Path.home() / "repos/ext/ChromeLab.app/Contents/MacOS/Google Chrome"
ELECTRON_LAB = Path.home() / "repos/ext/electron-lab/Contents/MacOS/Electron"
FIREFOX_LAB = Path.home() / "repos/ext/FirefoxLab.app/Contents/MacOS/firefox"
TEXT_LAB = WORK / "text-lab"
LAB_TARGETS = {"electron": ELECTRON_LAB, "firefox": FIREFOX_LAB, "text": TEXT_LAB}
EXPECTED = "青い空に白い雲が流れる"
MODES = ("native", "pid", "sky", "rewrite", "alternative", "cdp")
COMPARISON_MODES = tuple(f"compare-{gesture}-{arm}" for gesture in
                         ("drag", "hover", "capture", "drop", "scrollbar", "idle", "textedit-drag", "textedit-scrollbar",
                          "finder-chrome", "finder-text")
                         for arm in ("human", "only-ai-proxy", "only-ai-stream", "proxy", "stream"))
COMPARISON_MODES += ("compare-geometry-stream", "compare-finder-ai-human",
                     "compare-finder-ai-native", "compare-finder-ai-only-ai-native", "compare-finder-ai-targeted")
COMPARISON_MODES += ("compare-proxy-file-chrome-human",) + tuple(
    f"compare-proxy-file-{destination}-{arm}" for destination in ("chrome", "text", "finder")
    for arm in ("native", "solo", "overlap"))
COMPARISON_MODES += ("compare-proxy-file-chrome-core-solo", "compare-proxy-file-chrome-core-overlap",
                     "compare-proxy-file-text-semantic-overlap", "compare-proxy-file-finder-semantic-overlap")
COMPARISON_MODES += tuple(f"compare-proxy-file-finder-promise-{arm}" for arm in ("native", "solo", "overlap"))
COMPARISON_MODES += tuple(f"compare-proxy-file-{destination}-input-{arm}"
                          for destination in ("chrome", "text", "finder") for arm in ("solo", "overlap"))
COMPARISON_MODES += tuple(f"compare-proxy-file-text-{arm}" for arm in
                          ("drag-human", "input-drag-overlap", "input-drag-after-overlap",
                           "selection-human", "input-selection-overlap", "input-selection-after-overlap"))
COMPARISON_MODES += ("compare-proxy-file-text-thumb-human",) + tuple(
    f"compare-proxy-file-text-{route}-thumb-{start}-{release}-overlap"
    for route in ("input", "same") for start in ("before", "after") for release in ("early", "late"))
COMPARISON_MODES += tuple(f"compare-proxy-file-text-phase20-{route}-{gesture}-{arm}"
                          for gesture in ("selection", "drag")
                          for route, arm in (("solo", "human"), ("input-logical", "overlap"),
                                             ("input", "overlap"), ("input-primed", "overlap"),
                                             ("input", "after-overlap"),
                                             ("input-deferred", "after-overlap")))
COMPARISON_MODES += ("compare-proxy-file-text-phase20-input-peer-solo",
                     "compare-proxy-file-text-phase20-input-peer-overlap")
COMPARISON_MODES += tuple(f"compare-proxy-file-text-phase21-{arm}" for arm in (
    "appkit-selection-human", "appkit-input-logical-selection-overlap",
    "appkit-input-primed-selection-overlap", "appkit-input-primed-sameapp-selection-overlap",
    "input-primed-selection-overlap", "input-deferred-logical-motion-selection-after-overlap",
    "input-virtual-dest-solo", "input-virtual-dest-primed-selection-overlap",
))
COMPARISON_MODES += tuple(f"compare-proxy-file-finder-phase21-{arm}" for arm in (
    "native", "promise-native", "foreground-native",
    "input-solo", "input-overlap", "promise-input-solo", "promise-input-overlap",
))
SNAPSHOT_DRAG_MODES = (
    "compare-proxy-file-text-phase22-solo-selection-human",
    "compare-proxy-file-text-phase22-input-primed-selection-overlap",
)
PHASE25_DRAG_MODES = tuple(f"compare-proxy-file-text-phase25-input-{arm}" for arm in (
    "solo-selection-human", "baseline-selection-overlap", "records-selection-overlap",
    "legacy-selection-overlap", "options-selection-overlap",
)) + ("compare-proxy-file-text-phase25-input-timing-solo-selection-human",) + tuple(
    f"compare-proxy-file-text-phase25-input-timing-{source}-{when}-selection-overlap"
    for source in ("local", "os") for when in ("early", "inside", "after", "late")
) + (
    "compare-proxy-file-text-phase25-input-timing-compose-solo-selection-human",
    "compare-proxy-file-text-phase25-input-timing-compose-local-selection-overlap",
    "compare-proxy-file-text-phase25-input-timing-compose-os-selection-overlap",
)
COMPARISON_MODES += SNAPSHOT_DRAG_MODES
COMPARISON_MODES += PHASE25_DRAG_MODES
PHASE25_FOLLOWUP_MODES = tuple(
    f"compare-proxy-file-{target}-phase25-input-timing-{arm}"
    for target, prefix in (("text", ""), ("chrome", "text-human-"))
    for arm in (f"{prefix}compose-two-solo-selection-human",
                f"{prefix}compose-two-local-selection-overlap", f"{prefix}compose-two-os-selection-overlap")
) + ("compare-proxy-file-chrome-phase25-input-timing-text-human-solo-selection-human",) + tuple(
    f"compare-proxy-file-chrome-phase25-input-timing-text-human-{source}-{when}-selection-overlap"
    for source in ("local", "os") for when in ("early", "inside", "after", "late")
)
COMPARISON_MODES += PHASE25_FOLLOWUP_MODES
PHASE26_MODES = tuple(f"compare-proxy-file-chrome-phase26-input-timing-text-human-{arm}" for arm in (
    "compose-two-solo-selection-human", "compose-two-local-selection-overlap",
    "compose-two-os-selection-overlap", "compose-cancel-solo-selection-human",
    "compose-two-kana-solo-selection-human", "compose-two-kana-local-selection-overlap",
    "compose-two-kana-os-selection-overlap",
    "os-early-selection-overlap", "os-early-no-animation-selection-overlap",
    "os-early-reject-selection-overlap",
)) + ("compare-proxy-file-text-phase26-input-timing-solo-selection-human",
      "compare-proxy-file-chrome-phase26-input-timing-compose-two-owned-selection-human")
COMPARISON_MODES += PHASE26_MODES
PHASE27_REFERENCE = "compare-proxy-file-chrome-phase27-input-timing-compose-two-owned-selection-human"
PHASE27_DROP_MODES = tuple(f"compare-proxy-file-chrome-phase27-input-timing-text-human-os-early-{arm}selection-overlap"
                           for arm in ("", "reject-", "refront-", "ax-"))
PHASE27_SHARED_MODES = tuple(f"compare-proxy-file-text-phase27-input-timing-text-human-os-early-{arm}selection-overlap"
                             for arm in ("", "ax-"))
PHASE27_MODES = tuple(f"compare-proxy-file-chrome-phase27-input-timing-text-human-compose-two-{arm}"
                      for arm in ("solo-selection-human", "local-selection-overlap", "os-selection-overlap"))
COMPARISON_MODES += (*PHASE27_MODES, *PHASE27_DROP_MODES, *PHASE27_SHARED_MODES, PHASE27_REFERENCE)
PHASE28_IME = tuple(
    f"compare-proxy-file-chrome-phase28-input-timing-compose-two-owned-{tap}-{layout}-selection-human"
    for tap in ("hid", "session") for layout in ("ansi", "jis")
)
PHASE28_DROP = "compare-proxy-file-chrome-phase28-input-timing-text-human-os-early-passive-ax-selection-overlap"
PHASE28_RELEASE = tuple(
    f"compare-proxy-file-chrome-phase28-input-timing-text-human-os-early-release-{offset}-selection-overlap"
    for offset in ("m100", "m30", "p0", "p10", "p30", "p60", "p150")
)
COMPARISON_MODES += (*PHASE28_IME, PHASE28_DROP, *PHASE28_RELEASE)
PHASE29_MODES = tuple(
    f"compare-proxy-file-chrome-phase29-timing-{app}{arm}"
    for app in ("", "text-human-") for arm in ("solo", "held", "inside", "between")
)
COMPARISON_MODES += PHASE29_MODES
COMPARISON_MODES += (
    "compare-proxy-file-text-phase22-input-separate-peer-solo",
    "compare-proxy-file-text-phase22-input-separate-peer-primed-selection-overlap",
    "compare-proxy-file-text-phase22-input-pause-feed-primed-selection-overlap",
    "compare-proxy-file-finder-phase22-centered-native",
    "compare-proxy-file-finder-phase22-centered-input-solo",
    "compare-proxy-file-finder-phase22-centered-input-overlap",
    "compare-finder-phase23-finder-source",
    "compare-finder-phase23-textedit-source",
    "compare-proxy-file-text-phase23-appkit-selection-human",
    "compare-proxy-file-text-phase23-appkit-input-primed-selection-overlap",
    "compare-proxy-file-text-phase23-input-primed-reactivate-selection-overlap",
    "compare-proxy-file-text-phase24-input-solo-selection-human",
    "compare-proxy-file-text-phase24-input-nonactivating-selection-overlap",
    "compare-proxy-file-text-phase24-input-level-selection-overlap",
    "compare-proxy-file-text-phase24-input-no-animation-selection-overlap",
    "compare-proxy-file-text-phase24-input-formation-selection-overlap",
    "compare-proxy-file-text-phase24-input-reassert-selection-overlap",
    "compare-proxy-file-text-phase24-background-input-selection-overlap",
    "compare-proxy-file-text-phase24-nonkey-input-selection-overlap",
)
EXTRA_MODES = ("sky-flags", "sky-meta", "sky-annotated", "sky-psn", "sky-record", "sky-dual", "sky-hover-dual",
               "cdp-dual", "alternative-dual", "alternative-hover", "alternative-handover", "alternative-hover-handover",
               "sky-logical", "sky-logical-hover", "sky-dnd", "sky-dnd-sequence", "sky-dnd-after-native-start", "sky-dnd-proxy",
               "cdp-dnd", "sky-menu", "native-menu", "broad-hover-native", "broad-hover-native-zero",
               "broad-hover-native-shifted", "broad-hover-sky", "broad-hover-sky-zero",
               "broad-hover-native-unobstructed", "broad-hover-sky-unobstructed", "alternative-hover-unobstructed",
               "alternative-stream", "alternative-hover-stream", "alternative-motion-stream",
               "shim-click", "shim-hover", "shim-click-view", "shim-hover-view", "shim-fault-view", "shim-wheel-view",
               "shim-cursor-view", "shim-cursor-native", "shim-tooltip-view", "shim-tooltip-native",
               "shim-menu-native", "shim-dnd-view", "shim-dnd-native", "native-dnd", "shim-click-hit", "shim-hover-hit",
               "shim-click-post", "shim-hover-post", "shim-fault-post", "shim-click-key-hit", "shim-hover-key-hit")


def build_binary(source, output, frameworks, flags=()):
    command = ["xcrun", "clang++", "-O2", "-fobjc-arc", "-Wall", "-Wextra", "-Wno-unused-parameter",
               *flags, str(source)]
    for framework in frameworks:
        command.extend(("-framework", framework))
    subprocess.run([*command, "-o", str(output)], check=True)


class Page(http.server.BaseHTTPRequestHandler):
    def __init__(self, *args, rows, **kwargs):
        self.rows = rows
        super().__init__(*args, **kwargs)

    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path not in ("/", "/?clickHistory") and self.path != getattr(self.server, "phase31_path", None):
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write((HERE / "fixture.html").read_bytes())

    def do_POST(self):
        if self.path != "/observe":
            self.send_error(404)
            return
        size = int(self.headers.get("Content-Length", "0"))
        if not 0 < size < 8192:
            self.send_error(400)
            return
        row = json.loads(self.rfile.read(size))
        self.rows.append({"stage": "dom", "receiveNs": time.clock_gettime_ns(time.CLOCK_UPTIME_RAW), **row})
        self.send_response(204)
        self.end_headers()


def start_reading(proc):
    rows = queue.Queue()

    def read():
        try:
            for line in proc.stdout:
                rows.put(json.loads(line))
        finally:
            rows.put(None)

    threading.Thread(target=read, daemon=True).start()
    return rows


def stop(proc, tree=False):
    if proc is not None and proc.poll() is None:
        if tree:
            os.killpg(proc.pid, signal.SIGTERM)
        else:
            proc.terminate()
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            if tree:
                os.killpg(proc.pid, signal.SIGKILL)
            else:
                proc.kill()
            proc.wait(timeout=2)


def only(rows, stage, kind):
    return [row for row in rows if row["stage"] == stage and row["kind"] == kind]


def summarize_comparison(rows):
    human = [r for r in rows if r["kind"] == "comparison-human"]
    proxy = [r for r in rows if r["kind"] == "comparison-proxy"]
    end = next((r for r in rows if r["kind"] == "comparison-end"), None)
    if not end:
        return None
    begin = next(r["ns"] for r in rows if r["kind"] == "comparison-begin")
    dom = sorted((r for r in rows if r["stage"] == "dom" and begin <= r["receiveNs"] < end["ns"]),
                 key=lambda r: r["serial"])
    kinds = {1: "mousedown", 2: "mouseup", 5: "mousemove", 6: "mousemove"}
    claimed = set()
    matched = []
    for index, sent in enumerate(human):
        cutoff = human[index+1]["sendNs"] if index+1 < len(human) else end["ns"]
        receiver = next((r for r in dom if r["serial"] not in claimed and r["kind"] == kinds[sent["type"]]
                         and sent["sendNs"] <= r["receiveNs"] < cutoff and r["trusted"]
                         and math.dist(r["point"], sent["client"]) <= 1), None)
        if receiver:
            claimed.add(receiver["serial"])
        matched.append({"step": sent["step"], "event": receiver and
                        [receiver[k] for k in ("kind", "point", "target", "buttons", "captured", "focused")],
                        "receiveMs": (receiver["receiveNs"]-sent["sendNs"])/1e6 if receiver else None})
    drop = next((r for r in rows if r["kind"] == "comparison-drop-readback"), None)
    return {
        "humanTrajectory": matched,
        "humanExactSelectionOnRelease": any(r["kind"] == "mouseup" and r["target"] == "text" and
                                            r.get("inLine") and r["text"] == EXPECTED for r in dom),
        "tracking": [[r["kind"], r.get("screen"), r.get("target"), r["focused"]] for r in dom
                     if r["kind"] in {"mouseover", "mouseout", "mouseleave", "pointercancel",
                                     "gotpointercapture", "lostpointercapture", "focus", "blur"}],
        "sourceDrag": [[r["kind"], r.get("point"), r.get("target")] for r in dom
                       if r["kind"] in {"dragstart", "drag", "dragend"}],
        "scrollTrajectory": [[r["top"], r["receiveNs"]-begin] for r in dom if r["kind"] == "scroll"],
        "textEditTrajectory": [[r["step"], r["phase"], r["range"], r["scroll"], r["readMs"]]
                               for r in rows if r["kind"] == "comparison-textedit"],
        "humanExtraMouseEvents": sum(r["kind"] in kinds.values() and r["serial"] not in claimed for r in dom),
        "humanNext": any(r["kind"] == "recovery-click" for r in dom),
        "proxyNext": any(r["next"] and r["type"] == 2 and r["handled"] for r in proxy),
        "proxyTrajectory": [[r[k] for k in ("step", "type", "local", "held", "outside", "handled", "buttons")]
                            for r in proxy],
        "maxProxyDisplacementPt": max((r["displacementPt"] for r in proxy), default=None),
        "maxPostDispatchErrorPt": max((math.dist(r["system"], r["home"]) for r in proxy), default=None),
        "proxyMedianDispatchMs": statistics.median(r["latencyMs"] for r in proxy) if proxy else None,
        "dropPayload": drop["exactPayload"] if drop else None,
        "fileDrop": [r["exact"] for r in dom if r["kind"] == "file-drop" and r["trusted"]],
        "filePathInserted": drop.get("filePath", False) if drop else None,
    }


def summarize(mode, rows, status):
    before = only(rows, "probe", "setup")
    events = only(rows, "probe", "human")
    sent = {"moved": [], "dragged": [], "mousedown": [], "mouseup": []}
    for entry in events:
        sent[{5: "moved", 6: "dragged", 1: "mousedown", 2: "mouseup"}[entry["type"]]].append(entry)
    dom = sorted((row for row in rows if row["stage"] == "dom"), key=lambda row: row["serial"])
    restores = only(rows, "probe", "restored")
    if restores:
        dom = [row for row in dom if row["receiveNs"] < restores[0]["ns"]]
    final_drag = [row for row in dom if row["kind"] == "sample" and "text" in row]
    final = final_drag[-1] if final_drag else {}
    counts = collections.Counter(row["kind"] for row in dom if row["kind"] not in ("sample", "ready"))
    motions = [x for x in dom if x["kind"] == "mousemove"]
    unmatched_motion = motions[:]
    active = {"moved": unmatched_motion, "dragged": unmatched_motion, "mousedown": [x for x in dom if x["kind"] == "mousedown"],
              "mouseup": [x for x in dom if x["kind"] == "mouseup"]}
    errors = []
    missing = 0
    extras = 0
    dragButtonsWrong = 0
    for kind, wanted in sent.items():
        received = active[kind]
        for event in wanted:
            if not received:
                missing += 1
                continue
            distance, index = min((math.dist(event["client"], value["point"]), i)
                                  for i, value in enumerate(received))
            if kind in ("moved", "dragged") and distance > 6:
                missing += 1
            else:
                errors.append(distance)
                if kind == "dragged" and received[index]["buttons"] != 1:
                    dragButtonsWrong += 1
                received.pop(index)
        if kind != "moved":
            extras += len(received)
    overlaps = only(rows, "probe", "overlap")
    clicks = only(rows, "probe", "ai-click")
    leaks = 0
    for event in events:
        if not (mode.startswith(("sky", "cdp", "shim")) or mode in ("pid", "rewrite")) or not before:
            continue
        prior = [row for row in overlaps if row["ns"] < event["ns"]]
        expected = prior[-1]["target"] if prior else before[0]["ai"]
        leaks += math.dist(expected, event["system"]) > 1
    overlay_errors = [math.dist(row["overlay"], row["point"]) for row in events if row["overlay"] is not None]
    focus = all(row["front"] for row in events + overlaps) and final.get("focused") is True and not counts["blur"]
    exact = (final.get("text"), final.get("anchor"), final.get("focus"), final.get("inLine")) == (EXPECTED, 4, 15, True)
    calibrated = bool(before and before[0]["markerCalibrated"])
    frames = only(rows, "probe", "frame-changed")
    latency = ((frames[0]["ns"] - sent["dragged"][0]["sendNs"]) / 1e6
               if calibrated and frames and sent["dragged"] else None)
    resource = only(rows, "runner", "resources")
    recovery = only(rows, "probe", "recovery")
    acquired = [row for row in dom if row["kind"] == "selection" and row["inLine"] and row["text"]]
    releases = [row for row in dom if row["kind"] == "mouseup"]
    actual_overlap = sum(bool(acquired and acquired[0]["receiveNs"] < click["ns"] and
                              not any(up["receiveNs"] < click["ns"] for up in releases)) for click in clicks)
    ai_downs = only(rows, "probe", "ai-down")
    hover_matches = [r for r in motions if r["target"] == "text" and r["hovered"] and r["buttons"] == 0 and r["trusted"]
                     and ai_downs and clicks and ai_downs[0]["ns"] <= r["receiveNs"] < clicks[-1]["ns"]
                     and any(x["globalHeld"] and math.dist(r["point"], x["client"]) <= 1 for x in events)]
    logical_hover = [r for r in motions if r["target"] == "text" and r["hovered"] and r["buttons"] == 0 and r["trusted"]
                     and ai_downs and clicks and ai_downs[0]["ns"] <= r["receiveNs"] < clicks[-1]["ns"]
                     and any(not x["globalHeld"] and math.dist(r["point"], x["client"]) <= 1 for x in events)]
    if mode in ("alternative-hover-stream", "alternative-hover-unobstructed") and ai_downs and clicks:
        logical_hover = [event for index, event in enumerate(events) if not event["globalHeld"] and
                         ai_downs[0]["ns"] <= event["sendNs"] < clicks[-1]["ns"] and
                         any(event["sendNs"] <= motion["receiveNs"] <
                             (events[index + 1]["sendNs"] if index + 1 < len(events) else clicks[-1]["ns"]) and
                             math.dist(motion["point"], event["client"]) <= 1 for motion in logical_hover)]
    fault = only(rows, "runner", "shim-controller-killed")
    after_fault = only(rows, "probe", "shim-native-after")
    post_fault = [r for r in dom if fault and r["receiveNs"] > fault[0]["ns"]]
    return {"stage": "runner", "kind": "summary", "status": status, "mode": mode, "exactSelection": exact,
            "shimFaultRecovered": bool(after_fault and not after_fault[0]["globalHeld"]
                                       and math.dist(after_fault[0]["system"], after_fault[0]["expected"]) <= 1
                                       and any(r["kind"] == "recovery-click" for r in post_fault)
                                       and any(r["kind"] == "mousedown" and r["target"] == "recover" and
                                               r["trusted"] and r["buttons"] == 1 for r in post_fault)),
            "wheelDeltas": [r["dy"] for r in dom if r["kind"] == "wheel" and r["trusted"]],
            "scrollTop": max((r["top"] for r in dom if r["kind"] == "scroll"), default=0),
            "exactTrustedDrops": sum(r["kind"] == "drop" and r["exact"] and r["trusted"] for r in dom),
            "selection": {k: final.get(k) for k in ("text", "anchor", "focus", "inLine", "hovered")},
            "focusPreserved": focus, "humanPosted": len(events), "humanMissing": missing,
            "extraMouseCallbacks": extras, "dragButtonsWrong": dragButtonsWrong,
            "extraMouseMoves": len(unmatched_motion),
            "queuedFiltered": max((r["reply"].get("filtered", 0) for r in only(rows, "runner", "shim-reply")), default=0),
            "maxPointErrorPt": max(errors, default=None), "domCounts": dict(counts),
            "aiClicks": len(clicks), "aiWhileHumanHeld": len([r for r in overlaps if r["humanHeld"]]),
            "aiDuringObservedSelection": actual_overlap,
            "aiDragCallbacks": len(only(rows, "probe", "ai-drag")),
            "hoverDuringRealHold": len(hover_matches) if mode.startswith("shim-hover") or mode == "sky-hover-dual" else None,
            "hoverDuringLogicalHold": len(logical_hover) if mode in
            ("alternative-hover", "alternative-hover-stream", "alternative-hover-unobstructed", "sky-logical-hover") else None,
            "aiAimMaxPt": max((math.dist(x["system"], x["target"]) for x in overlaps if not mode.startswith("alternative")),
                             default=None),
            "nativeCursorMaxPt": max((math.dist(x["system"], x["point"]) for x in events
                                      if mode.startswith("alternative") or mode in ("native", "hold")), default=None),
            "humanGlobalHeldSamples": sum(row["globalHeld"] for row in events),
            "systemLeaks": leaks, "overlayMaxPointErrorPt": max(overlay_errors, default=None),
            "markerCalibrated": calibrated, "firstSelectionCaptureMs": latency,
            "probeCpuPct": statistics.median([r["cpuPct"] for r in resource]) if resource else None,
            "probeRssKiB": max((r["rssKiB"] for r in resource), default=None),
            "normalRestore": bool(restores and restores[0]["status"] == 0 and
                                  math.dist(restores[0]["system"], restores[0]["initial"]) <= 1),
            "forcedRecoveryVerified": bool(recovery and recovery[0]["cleared"] and recovery[0]["afterClickReleased"]
                                           and recovery[0]["restoreStatus"] == 0
                                           and math.dist(recovery[0]["actual"], recovery[0]["expected"]) <= 1
                                           and counts["recovery-click"] == 1)}


def resource(pid):
    sample = subprocess.run(["ps", "-p", str(pid), "-o", "%cpu=,rss="],
                            capture_output=True, text=True, timeout=1)
    if sample.returncode == 0 and sample.stdout.strip():
        cpu, rss = sample.stdout.split()
        return {"stage": "runner", "kind": "resources", "cpuPct": float(cpu), "rssKiB": int(rss)}
    return None


def open_cdp(profile, page_url):
    port_file = Path(profile) / "DevToolsActivePort"
    if not port_file.is_file():
        raise RuntimeError("Disposable Chrome did not expose its CDP port")
    port = int(port_file.read_text().splitlines()[0])
    with urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list", timeout=2) as response:
        targets = [row for row in json.load(response) if row.get("url") == page_url]
    if len(targets) != 1:
        raise RuntimeError("Could not identify the sole disposable fixture tab")
    driver = subprocess.Popen(["node", str(HERE / "cdp.mjs"), targets[0]["webSocketDebuggerUrl"]],
                              text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    messages = start_reading(driver)
    try:
        if messages.get(timeout=3) != {"ready": True}:
            raise RuntimeError("Chrome rejected the CDP connection")
    except BaseException:
        stop(driver)
        raise
    return driver, messages


def trial(mode, display, ordinal, output, snapshot, lab_no_sandbox=False, chromium_snapshot=None, shim_screen_y_offset=0,
          source_state=None, target=None, text_widget="text", stream_policy="restore", trace_chromium_drag=False):
    dom = []
    probe_rows = []
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Page, rows=dom))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    proc = None
    driver = None
    status = None
    setup = None
    chrome = None
    stream = None
    textedit = None
    listener = control = shim_input = None
    with tempfile.TemporaryDirectory(prefix="chrome-", dir=WORK) as profile, output.open("a") as log:
        def record(row):
            probe_rows.append(row)
            log.write(json.dumps({"trial": ordinal, "mode": mode, **row}, ensure_ascii=False) + "\n")
            log.flush()

        def recover():
            if not setup:
                return
            record({"stage": "runner", "kind": "watchdog-recover"})
            config.update(mode=("recover-shim" if mode.startswith("shim-") else
                                "recover-comparison" if mode in COMPARISON_MODES else "recover"),
                          repairAssociation=mode == "alternative-motion-stream" or stream_policy == "disassociate",
                          window=setup["chromeWindow"], initial=setup["initial"], ai=setup["ai"])
            settings.write_text(json.dumps(config))
            recovery = subprocess.run([str(WORK / "probe"), str(settings)], stdout=subprocess.PIPE,
                                      text=True, timeout=8)
            for line in recovery.stdout.splitlines():
                record({"stage": "probe", **json.loads(line)})
            record({"stage": "runner", "kind": "recovery-exit", "code": recovery.returncode})
            time.sleep(.30)

        launch = None
        try:
            finder_native_source = mode.startswith("compare-finder-phase23-")
            proxy_file = mode.startswith("compare-proxy-file-")
            file_destination = mode.split("-")[3] if proxy_file else None
            text_human = "-timing-text-human-" in mode
            use_textedit = (text_human or mode.startswith(("compare-drop-", "compare-textedit-", "compare-finder-text-")) or
                            file_destination == "text" or mode == "compare-finder-phase23-textedit-source")
            use_finder = mode.startswith("compare-finder-") and not (finder_native_source and use_textedit)
            if use_textedit:
                if subprocess.run(["pgrep", "-x", "TextEdit"], capture_output=True).returncode != 1:
                    raise RuntimeError("TextEdit must be closed before the disposable inter-app probe")
                text_gesture = text_human or mode.startswith("compare-textedit-")
                destination = Path(profile) / ("Parachute gesture.txt" if text_gesture else "Parachute drop destination.txt")
                contents = "前置き｜青い空に白い雲が流れる｜後書き" if text_gesture else "Parachute drop destination\n"
                if mode in PHASE29_MODES:
                    contents = "Start marker alpha bravo charlie end"
                if mode.startswith("compare-textedit-scrollbar-"):
                    contents += "".join(f"\nSynthetic line {i:03}" for i in range(150))
                destination.write_text(contents)
                flags = ["--args", "-AppleShowScrollBars", "Always"] if text_gesture else []
                subprocess.run(["open", "-a", "TextEdit", str(destination), *flags], check=True, timeout=5)
                for _ in range(20):
                    found = subprocess.run(["pgrep", "-x", "TextEdit"], capture_output=True, text=True, timeout=1)
                    pids = found.stdout.split()
                    if len(pids) == 1:
                        textedit = int(pids[0])
                        break
                    time.sleep(.1)
                if textedit is None:
                    raise RuntimeError("Could not identify the disposable TextEdit process")
                time.sleep(.5)
            if use_finder:
                folder = Path(profile) / f"Parachute Finder {Path(profile).name}"
                folder.mkdir()
                finder_file = folder / "ParachuteFile.txt"
                finder_file.write_text("Parachute synthetic file token")
                subprocess.run(["open", "-R", str(finder_file)], check=True, timeout=5)
                time.sleep(.5)
            if finder_native_source:
                receive = Path(profile) / f"Parachute Receive {Path(profile).name}"
                receive.mkdir()
                finder_marker = receive / f"Fixture {Path(profile).name}"
                finder_marker.touch()
                subprocess.run(["open", "-R", str(finder_marker)], check=True, timeout=5)
                time.sleep(.5)
            if proxy_file:
                payload = Path(profile) / (f"ParachuteFile-{Path(profile).name}.txt"
                                           if file_destination == "finder" else "ParachuteFile.txt")
                traced_finder = mode.startswith(("compare-proxy-file-finder-phase21-", "compare-proxy-file-finder-phase22-"))
                payload.write_text(f"Parachute synthetic file token {Path(profile).name}" if
                                   traced_finder else "Parachute synthetic file token")
                if file_destination == "finder":
                    receive = Path(profile) / f"Parachute Receive {Path(profile).name}"
                    receive.mkdir()
                    finder_marker = receive / f"Fixture {Path(profile).name}"
                    finder_marker.touch()
                    subprocess.run(["open", "-R", str(finder_marker)], check=True, timeout=5)
                    time.sleep(.5)
            url = f"http://127.0.0.1:{server.server_port}/"
            if mode in PHASE29_MODES:
                url += "?clickHistory"
            extra = ["--remote-debugging-port=0", "--remote-debugging-address=127.0.0.1"] if mode.startswith("cdp") else []
            executable = LAB_TARGETS.get(target, chromium_snapshot or CHROME)
            if target == "electron":
                launch = [str(HERE / "electron-harness.cjs"), profile, url]
            elif target == "firefox":
                (Path(profile) / "user.js").write_text(
                    'user_pref("browser.shell.checkDefaultBrowser", false);\n'
                    'user_pref("browser.aboutwelcome.enabled", false);\n'
                    'user_pref("browser.aboutwelcome.experimentsGate.enabled", false);\n'
                    'user_pref("browser.preonboarding.enabled", false);\n'
                    'user_pref("browser.startup.homepage_override.mstone", "ignore");\n')
                launch = ["--no-remote", "--profile", profile, url]
            elif target == "text":
                launch = [str(Path(profile) / "text.ndjson"), text_widget]
            env = None
            diagnostic_path = WORK / "chrome.log"
            if mode.startswith("shim-"):
                executable = (chromium_snapshot or CHROME_LAB) if target is None else executable
                extra += ["--disable-breakpad", "--no-proxy-server", "--use-mock-keychain",
                          "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost, EXCLUDE 127.0.0.1"]
                if lab_no_sandbox:
                    extra.append("--no-sandbox")
                control_path = str(Path(profile) / "ctl")
                listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                listener.bind(control_path)
                listener.listen(1)
                listener.settimeout(10)
                env = {**os.environ, "DYLD_INSERT_LIBRARIES": str(WORK / "chrome-lab.dylib"),
                       "PARACHUTE_CHROME_LAB_CONTROL": control_path, "PARACHUTE_CHROME_LAB_EXECUTABLE": str(executable)}
                diagnostic_path = output.parent / (output.stem + ".browser.log")
            if trace_chromium_drag:
                env = {**os.environ, "DYLD_INSERT_LIBRARIES": str(WORK / "chromium-drag-trace.dylib")}
                diagnostic_path = output.parent / (output.stem + ".browser.log")
            with diagnostic_path.open("ab") as diagnostic:
                if launch is None:
                    launch = [f"--user-data-dir={profile}", "--no-first-run",
                    "--no-default-browser-check", "--disable-sync", "--disable-background-networking",
                    "--disable-extensions", "--window-size=920,520",
                    "--window-position=210,500" if mode.endswith("-unobstructed") or mode.startswith("compare-") else
                    "--window-position=330,220" if mode.endswith("-shifted") else "--window-position=210,220",
                    *extra, f"--app={url}"]
                chrome = subprocess.Popen([str(executable), *launch],
                    stdout=diagnostic, stderr=diagnostic, start_new_session=True, env=env)
            if listener:
                control, _ = listener.accept()
                control.settimeout(2)
                shim_input = control.makefile("rb")
                handshake = json.loads(shim_input.readline())
                record({"stage": "runner", "kind": "shim-loaded", "reply": handshake})
                if handshake != {"ready": True, "pid": chrome.pid}:
                    raise RuntimeError("No shim acknowledgement from the disposable browser PID")
            ready = None
            deadline = time.monotonic() + 12
            while time.monotonic() < deadline and chrome.poll() is None:
                if target == "text":
                    path = Path(launch[0])
                    if path.is_file():
                        first = path.read_text().partition("\n")
                        if first[1]:
                            ready = json.loads(first[0])
                            break
                ready = next((row for row in dom if row["kind"] == "ready"), None)
                if ready and target == "firefox":
                    samples = [row for row in dom if row["kind"] == "sample" and "viewportOrigin" in row][-5:]
                    if (len(samples) < 5 or samples[-1]["browserMs"] - ready["browserMs"] < 6000 or
                        any((row["viewportOrigin"], row["viewport"]) !=
                            (samples[-1]["viewportOrigin"], samples[-1]["viewport"]) for row in samples)):
                        ready = None
                    else:
                        ready = {**ready, **{key: samples[-1][key] for key in ("viewportOrigin", "viewport")}}
                if ready and mode in SNAPSHOT_DRAG_MODES + PHASE25_DRAG_MODES + PHASE27_DROP_MODES:
                    samples = [row for row in dom if row["kind"] == "sample"][-5:]
                    if (len(samples) < 5 or samples[-1]["browserMs"] - ready["browserMs"] < 1200 or
                            any(row["viewport"] != samples[-1]["viewport"] for row in samples)):
                        ready = None
                    else:
                        ready = {**ready, "viewport": samples[-1]["viewport"]}
                if ready:
                    break
                time.sleep(.1)
            if not ready:
                raise RuntimeError("Disposable fixture did not load" if target else "Chrome fixture did not load")
            if mode.startswith("cdp"):
                driver, messages = open_cdp(profile, url)
            config = {"mode": mode, "pid": chrome.pid, "display": display, "page": ready,
                      "chromiumSnapshot": bool(chromium_snapshot), "shimScreenYOffset": shim_screen_y_offset,
                      "generic": target is not None, "target": target}
            if use_textedit:
                config["comparisonDropTitle"] = destination.name
            if text_human:
                config["humanTitle"] = destination.name
            if use_finder:
                config.update(finderTitle=folder.name, finderFile=finder_file.name)
            if finder_native_source:
                config.update(finderDestination=str(receive), finderMarker=str(finder_marker),
                              sourcePath=str(destination if use_textedit else finder_file))
            if proxy_file:
                config.update(proxyFile=str(payload), fileDestination=file_destination)
                if file_destination == "finder":
                    config.update(finderDestination=str(receive), finderMarker=str(finder_marker))
                elif file_destination == "text":
                    config["destinationTitle"] = destination.name
                    if mode in PHASE27_SHARED_MODES:
                        second = Path(profile) / "Parachute second document.txt"
                        second.write_text("Parachute drop destination\n")
                        subprocess.run(["open", "-a", "TextEdit", str(second)], check=True, timeout=5)
                        config["destinationTitle"] = second.name
            if mode.endswith("-stream"):
                worker = ("--ai-stream-roundtrip" if mode == "compare-geometry-stream" else
                          "--ai-stream-zero" if stream_policy == "zero-suppression" else "--ai-stream")
                stream = subprocess.Popen([str(WORK / "probe"), worker], text=True, stdin=subprocess.PIPE,
                                          stdout=subprocess.PIPE)
                config.update(aiStreamPID=stream.pid, streamPolicy=stream_policy)
                if mode == "compare-geometry-stream":
                    warp_results = start_reading(stream)
                elif stream_policy == "zero-suppression":
                    result = start_reading(stream).get(timeout=2)
                    record({"stage": "emitter", **result})
            if source_state is not None:
                config["sourceState"] = source_state
            if mode.startswith("shim-cursor-"):
                cursor_asset = Path(profile) / "cursor.plist"
                config["cursorAsset"] = str(cursor_asset)
            if snapshot:
                config["snapshot"] = str(snapshot.resolve())
            settings = Path(profile) / "probe.json"
            settings.write_text(json.dumps(config))
            proc = subprocess.Popen([str(WORK / "probe"), str(settings)], text=True, stdout=subprocess.PIPE,
                                    stdin=subprocess.PIPE if driver or control or mode == "compare-geometry-stream"
                                    else subprocess.DEVNULL)
            reader = start_reading(proc)
            deadline = time.monotonic() + 16
            while True:
                row = reader.get(timeout=max(.001, deadline - time.monotonic()))
                if row is None:
                    status = proc.wait(timeout=1)
                    if status != 0 and setup and not only(probe_rows, "probe", "restored"):
                        stop(stream)
                        recover()
                    break
                record({"stage": "probe", **row})
                if row["kind"] == "cdp-command":
                    driver.stdin.write(json.dumps({**row, "drag": mode == "cdp-dnd"}) + "\n")
                    driver.stdin.flush()
                    reply = messages.get(timeout=1)
                    record({"stage": "runner", "kind": "cdp-reply", "reply": reply})
                    proc.stdin.write("+" if reply and "result" in reply else "-")
                    proc.stdin.flush()
                if row["kind"] == "shim-command":
                    cursor_zone = row["cursorZone"]
                    route = (12 if mode.endswith("-key-hit") else 8 if mode.endswith("-post") else
                             4 if mode.endswith("-hit") else int(mode.endswith("-view")))
                    route |= 2 if cursor_zone >= 0 else 0
                    request = (row["window"], row["type"], *row["point"], route, *row["wheel"])
                    control.sendall((" ".join(map(str,request)) + "\n").encode())
                    reply = json.loads(shim_input.readline())
                    cursor = reply.get("cursor", {})
                    encoded = cursor.pop("image", "")
                    if cursor_zone >= 0 and encoded:
                        bitmap = base64.b64decode(encoded, validate=True)
                        cursor_asset.write_bytes(plistlib.dumps({**cursor, "image": bitmap}))
                        cursor["digest"] = hashlib.sha256(bitmap).hexdigest()
                    record({"stage": "runner", "kind": "shim-reply", "type": row["type"], "cursorZone": cursor_zone, "reply": reply})
                    proc.stdin.write("+" if reply.get("delivered") else "-")
                    proc.stdin.flush()
                if row["kind"] == "shim-fault-barrier":
                    with subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"],
                                          pass_fds=(control.fileno(),)) as owner:
                        shim_input.close()
                        control.close()
                        owner.kill()
                        code = owner.wait(timeout=2)
                    record({"stage": "runner", "kind": "shim-controller-killed", "code": code,
                            "ns": time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)})
                    time.sleep(.2)
                    proc.stdin.write("+")
                    proc.stdin.flush()
                if row["kind"] == "tooltip-dwell":
                    capture = output.with_name(f"{output.stem}-{mode}-{ordinal}.png")
                    subprocess.run(["screencapture", "-x", "-m", str(capture)], check=True, timeout=2)
                    proc.stdin.write("+")
                    proc.stdin.flush()
                if row["kind"] == "ai-stream-request":
                    stream.stdin.write("{} {} {}\n".format(row["type"], *row["target"]))
                    stream.stdin.flush()
                if row["kind"] == "warp-roundtrip-request":
                    stream.stdin.write("{} {} {} {} {}\n".format(*row["target"], *row["home"], row["delayUs"]))
                    stream.stdin.flush()
                    reply = warp_results.get(timeout=1)
                    record({"stage": "emitter", **reply})
                    proc.stdin.write("+" if reply["away"] == reply["back"] == 0 else "-")
                    proc.stdin.flush()
                if row["kind"] == "ai-stream-missed":
                    stop(stream)
                if row["kind"] == "shim-recovery-calibrate":
                    matches = [event for event in dom if event["kind"] == "mousemove" and event["trusted"] and
                               event["receiveNs"] >= row["beginNs"] and
                               any(math.dist(event["screen"], point) <= 1 for point in row["points"])]
                    response = "-\n"
                    if matches:
                        observed = matches[-1]
                        point = [desired + screen - client for desired, screen, client in
                                 zip(ready["recovery"], observed["screen"], observed["point"])]
                        response = "+ {} {}\n".format(*point)
                    proc.stdin.write(response)
                    proc.stdin.flush()
                if row["kind"] == "setup":
                    setup = row
                if (row["kind"] == "human" and row["seq"] in (3, 7, 10)) or row["kind"] == "overlap":
                    point = resource(proc.pid)
                    if point:
                        record(point)
                if row["kind"] == "held-barrier":
                    proc.kill()
                    status = proc.wait(timeout=2)
                    recover()
                    break
            time.sleep(.28)
        except (KeyboardInterrupt, queue.Empty, subprocess.TimeoutExpired, OSError, ValueError):
            stop(stream)
            stop(proc)
            if proc and setup and not only(probe_rows, "probe", "restored"):
                recover()
            raise
        finally:
            stop(stream)
            stop(proc)
            stop(driver)
            for connection in (shim_input, control, listener):
                if connection:
                    connection.close()
            stop(chrome, tree=True)
            if textedit is not None:
                try:
                    os.kill(textedit, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            server.shutdown()
            server.server_close()
            if target == "text" and launch and Path(launch[0]).is_file():
                complete, separator, _ = Path(launch[0]).read_text().rpartition("\n")
                if separator:
                    dom.extend(json.loads(line) for line in complete.splitlines())
            for row in sorted(dom, key=lambda row: row["serial"]):
                record(row)
            result = summarize(mode, probe_rows, status)
            if mode in COMPARISON_MODES:
                result["comparison"] = summarize_comparison(probe_rows)
            record(result)
            print(json.dumps({"trial": ordinal, **result}, ensure_ascii=False), flush=True)
    return result


def main():
    parser = argparse.ArgumentParser(description="Run only in an isolated, unlocked research VM; keep physical input idle.")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--modes", nargs="+", choices=(*MODES, *EXTRA_MODES, *COMPARISON_MODES, "hold"), default=[*MODES, "hold"])
    parser.add_argument("--snapshot", type=Path)
    parser.add_argument("--lab-no-sandbox", action="store_true", help="Disposable ChromeLab trials only")
    parser.add_argument("--chromium-snapshot", type=int, metavar="REVISION")
    parser.add_argument("--trace-chromium-drag", action="store_true")
    parser.add_argument("--shim-screen-y-offset", type=int, default=0, metavar="POINTS")
    parser.add_argument("--source-state", type=int, choices=(-1, 0, 1), help="CGEventSource state ID for SkyLight controls")
    parser.add_argument("--target", choices=("chromium", *LAB_TARGETS), default="chromium")
    parser.add_argument("--text-widget", choices=("text", "slider", "split", "table", "filter", "ime"), default="text")
    parser.add_argument("--stream-policy", choices=("drop", "restore", "tap", "disassociate", "zero-suppression"), default="restore")
    args = parser.parse_args()
    if args.text_widget != "text" and args.target != "text":
        parser.error("--text-widget requires --target text")
    if args.text_widget == "filter" and args.modes != ["shim-click-post"]:
        parser.error("The foreign-up control requires --modes shim-click-post")
    if args.output.exists() or not args.output.parent.is_dir() or not 1 <= args.runs <= 6:
        parser.error("use a fresh output path in an existing directory and 1–6 repetitions")
    if (args.lab_no_sandbox or args.shim_screen_y_offset) and not all(
            mode.startswith("shim-") for mode in args.modes):
        parser.error("Disposable browser options are only for shim modes")
    snapshot_drag_modes = SNAPSHOT_DRAG_MODES + PHASE25_DRAG_MODES + PHASE27_DROP_MODES
    if args.chromium_snapshot is not None and not all(
            mode.startswith("shim-") or mode in snapshot_drag_modes for mode in args.modes):
        parser.error("Chromium snapshots are only for disposable shim and snapshot-compatible drag trials")
    if set(args.modes).intersection(SNAPSHOT_DRAG_MODES) and args.target != "chromium":
        parser.error("Phase 22 drag trials require the Chromium target")
    if args.trace_chromium_drag and (args.chromium_snapshot is None or
            not set(args.modes) <= set(snapshot_drag_modes)):
        parser.error("Drag tracing requires snapshot-compatible drag modes in a disposable Chromium snapshot")
    if args.source_state is not None and not all(mode in ("sky", "sky-dual", "sky-hover-dual") for mode in args.modes):
        parser.error("--source-state requires SkyLight control modes")
    fixture_modes = {"shim-click-hit", "shim-hover-hit", "shim-click", "shim-hover", "shim-click-post", "shim-hover-post"}
    reference_ime = {PHASE27_REFERENCE, *PHASE28_IME,
                     "compare-proxy-file-chrome-phase26-input-timing-compose-two-owned-selection-human"}
    if bool(reference_ime.intersection(args.modes)) != (args.text_widget == "ime"):
        parser.error("The IME reference requires the owned IME text widget")
    if args.text_widget == "ime":
        fixture_modes.update(reference_ime)
    firefox_controls = {"native", "shim-click-key-hit", "shim-hover-key-hit"}
    if args.target != "firefox" and firefox_controls.intersection(args.modes) - {"native"}:
        parser.error("Key-equivalent probes require --target firefox")
    if args.target == "firefox":
        fixture_modes |= firefox_controls
    if args.target in LAB_TARGETS and (args.lab_no_sandbox or args.chromium_snapshot is not None or
                                      not set(args.modes) <= fixture_modes):
        parser.error("Opt-in fixtures support the shim A/B routes only")
    chromium_snapshot = None
    if args.chromium_snapshot is not None:
        chromium_snapshot = (Path.home() / "repos/ext" / f"chromium-{args.chromium_snapshot}" /
                             "chrome-mac/Chromium.app/Contents/MacOS/Chromium")
        if not chromium_snapshot.is_file():
            parser.error(f"Missing disposable Chromium snapshot: {chromium_snapshot}")
    if not CHROME.is_file():
        parser.error(f"Chrome is not installed at {CHROME}")
    if args.snapshot and (args.snapshot.exists() or not args.snapshot.parent.is_dir() or
                          args.runs != 1 or args.modes != ["cdp"]):
        parser.error("--snapshot requires a fresh path and --runs 1 --modes cdp")
    if any(mode.startswith("cdp") for mode in args.modes):
        subprocess.run(["node", "-e", "if (typeof WebSocket !== 'function') process.exit(1)"], check=True)
    WORK.mkdir(exist_ok=True)
    if args.trace_chromium_drag:
        trace_dylib = WORK / "chromium-drag-trace.dylib"
        subprocess.run(["xcrun", "clang++", "-fobjc-arc", "-dynamiclib", str(HERE / "ChromiumDragTrace.mm"),
                        "-framework", "AppKit", "-framework", "ApplicationServices", "-o",
                        str(trace_dylib)], check=True)
        subprocess.run(["codesign", "-f", "-s", "-", str(trace_dylib)], check=True)
    if args.text_widget == "ime" or any(mode.startswith("shim-") for mode in args.modes):
        if args.target == "text":
            build_binary(HERE / "TextLab.mm", TEXT_LAB, ["AppKit"])
        lab = LAB_TARGETS.get(args.target, chromium_snapshot or CHROME_LAB)
        if not lab.is_file():
            parser.error(f"Missing opt-in disposable browser: {lab}")
        subprocess.run(["xcrun", "clang++", "-fobjc-arc", "-dynamiclib", str(HERE / "ChromeLab.mm"),
                        "-framework", "AppKit", "-framework", "ApplicationServices", "-o",
                        str(WORK / "chrome-lab.dylib")], check=True)
        subprocess.run(["codesign", "-f", "-s", "-", str(WORK / "chrome-lab.dylib")], check=True)
    probe_frameworks = ["AppKit", "Carbon", "CoreServices", "ScreenCaptureKit", "CoreMedia", "CoreVideo"]
    probe_flags = []
    if any(mode.startswith("compare-proxy-file-") and "-input-" in mode for mode in args.modes):
        sdk = subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()
        private = str(Path(sdk) / "System/Library/PrivateFrameworks")
        drag_button = WORK / "drag-button.dylib"
        build_binary(HERE / "DragButton.mm", drag_button, ["SkyLight"],
                     ("-dynamiclib", "-install_name", "@loader_path/drag-button.dylib", "-F", private))
        probe_flags.extend(("-DPARACHUTE_DRAG_INPUT", str(drag_button)))
    build_binary(HERE / "Probe.mm", WORK / "probe", probe_frameworks, probe_flags)
    if os.environ.get("PARACHUTE_DRAG_TRACE") in ("observe", "override", "session-start"):
        subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements",
                        str(HERE / "OwnedDebug.entitlements"), str(WORK / "probe")], check=True)
    build_binary(HERE.parent / "concurrent-window-control" / "VirtualDisplay.mm", WORK / "display", ["AppKit"])
    display = subprocess.Popen([str(WORK / "display"), "--persistent"], text=True, stdout=subprocess.PIPE)
    summaries = []
    try:
        info = start_reading(display).get(timeout=6)
        if not info or info.get("kind") != "virtual":
            raise RuntimeError("Virtual display was not created")
        for round_index in range(args.runs):
            for mode in args.modes:
                if mode != "hold":
                    summaries.append(trial(mode, info["did"], round_index + 1, args.output, args.snapshot,
                                           args.lab_no_sandbox, chromium_snapshot, args.shim_screen_y_offset,
                                           args.source_state, None if args.target == "chromium" else args.target,
                                           args.text_widget, args.stream_policy, args.trace_chromium_drag))
        if "hold" in args.modes:
            summaries.append(trial("hold", info["did"], 1, args.output, None))
    finally:
        stop(display)
    def expected(row):
        mode = row["mode"]
        if mode == "hold":
            return row["forcedRecoveryVerified"]
        if row["status"] != 0 or not row["normalRestore"]:
            return False
        if mode in COMPARISON_MODES:
            if mode.startswith("compare-finder-phase23-"):
                return True
            if mode == "compare-geometry-stream":
                return True
            sample = row["comparison"]
            if mode.startswith(("compare-finder-ai-", "compare-proxy-file-")):
                return sample is not None
            return (sample is not None and
                    len(sample["humanTrajectory"]) ==
                    (0 if "-only-ai-" in mode else 3 if "-idle-" in mode else 14) and
                    len(sample["proxyTrajectory"]) == (0 if mode.endswith("-human") else 14) and
                    all(event[5] for event in sample["proxyTrajectory"]))
        if args.text_widget == "filter":
            return row["queuedFiltered"] == 1 and row["exactSelection"] and row["aiClicks"] == 3
        if mode.startswith("shim-fault-"):
            return row["shimFaultRecovered"]
        if mode in ("native-dnd", "cdp-dnd"):
            return row["exactTrustedDrops"] == 1
        if mode == "alternative-stream":
            return row["exactSelection"] and row["aiDuringObservedSelection"] == 3 and not row["humanMissing"]
        if mode in ("alternative-hover-stream", "alternative-hover-unobstructed"):
            return row["hoverDuringLogicalHold"] == 10 and row["aiDragCallbacks"] == 3 and not row["humanMissing"]
        if mode in ("native", "cdp") and not (row["exactSelection"] and row["focusPreserved"]
                                             and not row["humanMissing"] and not row["dragButtonsWrong"]):
            return False
        return mode != "cdp" or (row["aiDuringObservedSelection"] == row["aiClicks"] == 3
                                 and not row["systemLeaks"] and row["selection"]["hovered"])
    if not all(map(expected, summaries)) or (args.snapshot and not args.snapshot.is_file()):
        raise SystemExit("A setup, native-baseline, or recovery gate failed; inspect JSONL")


if __name__ == "__main__":
    main()
