from collections import Counter
from contextlib import ExitStack
from importlib import import_module
import json
import os
from pathlib import Path
import statistics
import subprocess as sp
import sys
import time

panel = import_module("cursor-panel")
workspace = import_module("workspace-input")


def summarize(a, h, p, tap, human_wid, proxy_wid):
    events = ("move", "down", "drag", "up", "scroll")
    hs = [r for r in h if r["kind"] == "send"]
    ais = [r for r in a if r["kind"] == "send"]
    delivered_h = {r["id"]: r for r in p[0] if r["kind"] in ("human-" + e for e in events)}
    delivered_p = {r["id"]: r for r in p[1] if r["kind"] == "delivered"}
    native_callbacks = [r for r in p[1] if r["kind"] == "native-callback"]
    annotated = {r["id"]: r for r in tap if r["kind"] == "tap" and r["stage"] == "annotated"}
    hid = {r["id"]: r for r in tap if r["kind"] == "tap" and r["stage"] == "hid"}
    relays = {r["id"]: r for r in tap if r["kind"] == "relay"}
    human_counts = Counter(delivered_h[r["id"]]["kind"] for r in hs if r["id"] in delivered_h)
    native = [r for r in p[1] if r["kind"] == "unowned-event" and 2200000 <= r["id"] < 2300000]
    misses = [{"id": r["id"], "type": r["type"], "hid": r["id"] in hid,
               "annotated": annotated.get(r["id"], {}).get("handler"),
               "appSaw": any(e["kind"] == "human-app-event" and e["id"] == r["id"] for e in p[0]),
               "proxySaw": any(e.get("id") == r["id"] for e in p[1])}
              for r in hs if r["id"] not in delivered_h]
    click_ids = range(2200000, 2200000 + 10 * len(ais) // 5, 10)
    native_ids = {r["id"] for r in native}
    full = sum(all(i + j + 1100000 in delivered_p for j in (1, 2, 3, 4)) for i in click_ids)
    native_full = sum(all(i + j in native_ids for j in (1, 2, 3, 4)) for i in click_ids)
    restores = [r for r in tap if r["kind"] == "restore"]
    ready_time = next(r["t"] for r in tap if r["kind"] == "ready")
    calibrated = {}
    for name in ("physical", "virtual"):
        starts = [r["t"] for r in tap if r["kind"] == "calibrate" and r["state"] == name]
        if starts:
            hashes = Counter(r["hash"] for r in tap if r["kind"] == "frame"
                             and starts[0] <= round(r["presentation"] * 1e9) < starts[0] + 240_000_000)
            if hashes:
                calibrated[name] = hashes.most_common(1)[0][0]
    frames = [r for r in tap if r["kind"] == "frame" and r["t"] >= ready_time]
    reads = [r for r in a + tap if r["kind"] in ("read", "warp", "observer-read")]
    def ms(values):
        return [round(statistics.median(values) / 1e6, 3), round(max(values) / 1e6, 3)] if values else None
    warps = [r for r in a if r["kind"] == "warp"]
    poll_delays = [min(candidates) for w in warps if (candidates := [
        r["started"] - w["started"] for r in restores if r["route"] == "poll"
        and 0 <= r["started"] - w["started"] < 18_000_000])]
    hs_cursor = {r["id"]: r for r in ais}
    return {"humanWID": human_wid, "proxyWID": proxy_wid, "humanPosted": len(hs),
            "humanReceived": human_counts, "humanMisses": misses,
            "aiStrokes": len(ais) // 5, "aiNativeFull": native_full, "aiRelayFull": full,
            "aiSeenHID": sum(r["id"] in hid for r in ais),
            "aiSeenAnnotated": sum(r["id"] in annotated for r in ais),
            "aiRelays": len(relays), "aiRelayDeliveries": len(delivered_p),
            "nativeCallbacks": dict(Counter(f"{r['event']}:{r['inside']}" for r in native_callbacks)),
            "nativeLocal": sorted({tuple(r["local"]) for r in native_callbacks}),
            "relayEndToEndMs": ms([r["time"] - hs_cursor[i - 1100000]["t"] for i, r in delivered_p.items()
                                   if i - 1100000 in hs_cursor]),
            "relayHeldSequence": dict(Counter(f"{r['event']}:{r['held']}" for r in delivered_p.values())),
            "tapDisabled": any(r["kind"] == "tap-disabled" for r in tap),
            "proxyUnowned": dict(Counter(r["event"] for r in native)),
            "tracking": [dict(Counter(r["kind"] for r in fixture
                                      if r["time"] >= ready_time and r["kind"].endswith(("-enter", "-exit"))))
                         for fixture in p if any("time" in r for r in fixture)],
            "restoreCount": dict(Counter(r["route"] for r in restores)),
            "restoreReadbackMatched": sum(r["after"] == r["want"] for r in restores),
            "hidDetectionMs": ms([hid[r["id"]]["arrived"] - r["t"] for r in ais if r["id"] in hid]),
            "pollAfterWarpMs": ms(poll_delays),
            "restoreCallMs": ms([r["callNs"] for r in restores]),
            "relaySubmitMs": ms([r["t"] - r["arrived"] for r in relays.values()]),
            "frames": len(frames), "frameHashes": dict(Counter(r["hash"] for r in frames)),
            "calibratedHashes": calibrated,
            "cursorAbsentFrames": (sum(r["hash"] == calibrated["virtual"] for r in frames)
                                   if len(calibrated) == 2 and calibrated["virtual"] != calibrated["physical"] else None),
            "frameGapMs": ms([round((y["presentation"] - x["presentation"]) * 1e9)
                              for x, y in zip(frames, frames[1:])]),
            "framesSampledCursorOffPhysical": sum(r["cg"][0] < 0 or r["cg"][0] >= 1600 for r in frames),
            "querySamples": len(reads), "connections": sorted({r["connection"] for r in reads}),
            "slsPairs": sum("slsOwn" in r and "slsZero" in r for r in reads),
            "queryMismatches": [r for r in reads if len({tuple(r[n]) for n in
                                ("cg", "nsEvent", "slsOwn", "slsZero") if n in r}) != 1],
            "rereadPositions": [r["cg"] for r in a if r["kind"] == "read"]}


def run(probe, fixture, display, out, phases=None):
    read = workspace.read
    with ExitStack() as outer:
        def spawn(stack, path, *cmd, gate=False, fds=()):
            with path.open("w") as log:
                child = sp.Popen(list(map(str, cmd)), stdout=log, stdin=sp.PIPE if gate else None,
                                 text=True, pass_fds=fds)
            stack.callback(panel.stop, child)
            return child

        path = out / "display.jsonl"
        v = panel.ready(path, spawn(outer, path, display, "--persistent"), "virtual")
        for label in phases or ("human-only", "unfiltered", "filter-explicit", "filter-public",
                                "filter-owned", "filter-reread"):
            with ExitStack() as stack:
                paths = {k: out / f"{label}-{k}.jsonl" for k in ("A", "B", "ai", "human", "tap")}
                a = panel.ready(paths["A"], spawn(stack, paths["A"], fixture, "human"), "ready")
                reader, writer = (), ()
                if label == "filter-owned":
                    r, w = os.pipe()
                    os.set_blocking(w, False)
                    stack.callback(os.close, r)
                    stack.callback(os.close, w)
                    reader, writer = (r,), (w,)
                b = panel.ready(paths["B"], spawn(stack, paths["B"], fixture, "proxy", v["did"], *reader,
                                                  fds=reader), "ready")
                assert b["display"] == v["did"] != a["display"]
                hx, hy = a["content"][:2]
                x, y = b["content"][:2]
                if label == "route-matrix":
                    with paths["tap"].open("w") as log:
                        sp.run([probe, "route-matrix", *map(str, (b["pid"], b["wid"], x, y, hx+145, hy+160))],
                               stdout=log, timeout=45, check=True)
                    callbacks = [r for r in read(paths["B"]) if r["kind"] == "native-callback"]
                    for row in read(paths["tap"]):
                        if row["kind"] != "route-result":
                            continue
                        row["proxyCallbacks"] = [r["event"] for r in callbacks
                                                 if row["base"] <= r["id"] <= row["base"] + 2]
                        panel.emit(row)
                    continue
                h = spawn(stack, paths["human"], probe, "send", "human", "explicit", hx, hy, gate=True)
                ai = spawn(stack, paths["ai"], probe, "send", "ai", label.split("-")[-1], x, y, gate=True)
                tap = spawn(stack, paths["tap"], probe, label if label.startswith("filter") else "observe",
                            ai.pid, h.pid, b["pid"], b["wid"], x, y, hx, hy, *writer, fds=writer)
                ready = panel.ready(paths["tap"], tap, "ready", timeout=14)
                time.sleep(.15)
                h.stdin.write("\n")
                h.stdin.close()
                time.sleep(.06)
                if label != "human-only":
                    ai.stdin.write("\n")
                ai.stdin.close()
                assert h.wait(timeout=6) == 0 and tap.wait(timeout=9) == 0
                if label != "human-only":
                    assert ai.wait(timeout=3) == 0
                result = summarize(read(paths["ai"]), read(paths["human"]), [read(paths["A"]), read(paths["B"])],
                                   read(paths["tap"]), a["wid"], b["wid"])
                panel.emit({"phase": label, "captureStarted": ready["capture"], **result})


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:5]), phases=sys.argv[5:])
