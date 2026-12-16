import argparse
from collections import defaultdict
import json
from pathlib import Path


REGIONS = ("inside-selection", "outside-selection-in-window", "outside-window")


def model_trial(route, region, a_moves):
    events = []
    actor_down = {"A": False, "B": False}
    capture = {"A": None, "B": None}
    selection = [0, 0]

    def add(actor, kind, stage, point, recipient=None):
        if kind in ("down", "up"):
            actor_down[actor] = kind == "down"
        if recipient:
            if kind == "down":
                capture[recipient] = point
                if recipient == "A":
                    selection[:] = [point, point]
            elif kind == "up":
                capture[recipient] = None
            elif kind == "move" and capture[recipient] is not None and recipient == "A":
                selection[:] = sorted((capture["A"], point))
        time = 10 * len(events)
        events.append({
            "id": len(events), "actor": actor, "kind": kind, "stage": stage, "point": [point, 0] if point is not None else None,
            "postMs": time, "actorDown": dict(actor_down), "sharedButtons": None,
            "receipts": [{"layer": "model-view", "target": recipient, "timeMs": time}] if recipient else [],
            "effect": {"timeMs": time, "selection": list(selection), "captureOwner": {
                k: k if v is not None else None for k, v in capture.items()
            }},
        })

    add("A", "down", "first-a", 2, "A")
    add("A", "move", "initial-selection", 8, "A")
    recipient = "A"
    if route != "solo":
        for kind, point in (("down", 20), ("move", 21), ("up", 21)):
            add("B", kind, "first-b-local", point, "B")
        b_point = dict(zip(REGIONS, (5, 10, 20)))[region]
        add("B", "down", "next-b", b_point, "B")
        if route == "normal-with-injected-shared-capture":
            recipient = "B"
    if a_moves:
        add("A", "move", "during-next-b", 9, recipient)
    add("A", "up", "a-release", 9 if a_moves else 8, recipient)
    if route != "solo":
        add("B", "up", "next-b", b_point, "B")
    add(None, "sample", "idle-after-a-release", None)
    add("A", "move", "move-after-a-release", 11, "A")
    add("A", "down", "a-follow-up", 14, "A")
    add("A", "up", "a-follow-up", 14, "A")
    add(None, "sample", "settled-after-follow-up", None)
    return {
        "schemaVersion": 1, "evidence": "synthetic-model", "id": f"{route}:{region}:{a_moves}",
        "target": {"a": "A", "b": "B", "identityGate": "not-applicable-offline"},
        "condition": {"secondBRoute": route, "secondBRegion": region, "aMovesDuringB": a_moves},
        "coverage": {"receiptLayers": ["model-view"], "postReleaseIdle": True, "postReleaseMove": True},
        "events": events,
    }


def score_model(trial):
    events = trial["events"]
    stages = defaultdict(list)
    for event in events:
        stages[event["stage"]].append(event)
    release, = stages["a-release"]
    idle, = stages["idle-after-a-release"]
    after_move, = stages["move-after-a-release"]
    follow, = stages["settled-after-follow-up"]
    moved = [r["target"] for e in stages["during-next-b"] for r in e["receipts"]]
    return {
        "aMoveDestinationsDuringB": moved,
        "aReleaseDestination": release["receipts"][0]["target"],
        "aCaptureAtIdle": idle["effect"]["captureOwner"]["A"],
        "aSelectionContinuesAfterRelease": after_move["effect"]["selection"] != idle["effect"]["selection"],
        "aNextCaret": follow["effect"]["selection"],
    }


def model_matrix():
    for a_moves in (True, False):
        yield model_trial("solo", None, a_moves)
        for route in ("local", "normal-with-injected-shared-capture"):
            for region in REGIONS:
                yield model_trial(route, region, a_moves)


def historical_timing(path):
    groups = defaultdict(list)
    with path.open() as f:
        for line in f:
            row = json.loads(line)
            if "-phase25-input-timing-" in row["mode"] and "-local-" in row["mode"]:
                groups[row["mode"], row["trial"]].append(row)
    deltas = []
    for rows in groups.values():
        release, = [r for r in rows if r["kind"] == "comparison-human" and r["type"] == 2]
        b_next, = [r for r in rows if r["kind"] == "proxy-file-next" and r["handled"]]
        deltas.append((b_next["ns"] - release["sendNs"]) / 1e6)
    if not deltas:
        raise ValueError("no historical local-overlap trials")
    return {"cases": len(deltas), "bNextAfterAReleasePost": sum(d > 0 for d in deltas),
            "deltaMs": [round(min(deltas), 1), round(max(deltas), 1)]}


def live_trial(raw):
    probe = raw["probe"]
    base = next((r["ns"] for r in probe if "ns" in r), 0)

    def ms(ns):
        return (ns - base) / 1e6

    gates = {r["kind"]: {k: v for k, v in r.items() if type(v) is bool}
             for r in probe if "gate" in r["kind"] or r["kind"] == "phase31-preflight"}
    posts = [r for r in probe if r["kind"] == "phase31-post"]
    taps = defaultdict(list)
    for r in probe:
        if r["kind"] == "phase31-tap":
            taps[r["id"]].append(r)
    dom = sorted(raw["dom"], key=lambda r: r["serial"])
    candidates = [r for r in dom if r["kind"] in ("mousedown", "mouseup", "mousemove")]
    b_views = [r for r in probe if r["kind"] == "phase31-view" and r["aEvent"] is None]
    events = []
    for post in posts:
        is_a = post["actor"] == "A"
        kind = {1: "down", 2: "up", 5: "move", 6: "drag"}[post["type"]]
        receipts = [{"target": r["recipient"], "layer": "pid-tap", "timeMs": ms(r["ns"]), "type": r["type"]}
                    for r in taps[post["id"]]]
        for r in probe:
            if r["kind"] == "phase31-view" and r["aEvent"] == post["id"]:
                receipts.append({"target": "B", "layer": "view", "timeMs": ms(r["ns"]), "type": r["type"]})
        if is_a and raw["app"] == "Chrome":
            dom_kind = {"down": "mousedown", "up": "mouseup", "move": "mousemove", "drag": "mousemove"}[kind]
            match = next((i for i, r in enumerate(candidates)
                          if r["kind"] == dom_kind and r.get("trusted") and r["receiveNs"] >= post["ns"]
                          and all(abs(a - b) <= 2 for a, b in zip(r["screen"], post["point"]))), None)
            if match is not None:
                receipt = candidates[match]
                del candidates[:match + 1]
                receipts.append({"target": "A", "layer": "dom", "timeMs": ms(receipt["receiveNs"]),
                                 "browserMs": receipt["browserMs"], "view": receipt["target"],
                                 "buttons": receipt["buttons"], "serial": receipt["serial"]})
        if not is_a and b_views and b_views[0]["type"] == post["type"]:
            receipt = b_views.pop(0)
            receipts.append({"target": "B", "layer": "view", "timeMs": ms(receipt["ns"])})
        events.append({"id": post["id"], "actor": post["actor"], "kind": kind, "stage": post["checkpoint"],
                       "postMs": ms(post["ns"]), "point": post["point"], "actorDown": post["actorDown"],
                       "coordinateSpace": "global" if is_a else "proxy-local",
                       "requestedARegionPoint": post.get("requestedARegionPoint"),
                       "sharedButtons": post["sharedButtons"], "receipts": receipts})
    samples = {}
    if raw["app"] == "TextEdit":
        for r in probe:
            if r["kind"] == "phase31-sample" and r["range"] is not None:
                start, length = r["range"]
                samples[r["checkpoint"]] = {"selection": [start, start + length],
                    "timeMs": ms(r["ns"]), "queryStartMs": ms(r["queryStartNs"])}
    else:
        for r in probe:
            if r["kind"] != "phase31-sample":
                continue
            seen = [d for d in dom if d["kind"] in ("sample", "selection") and d["receiveNs"] <= r["queryStartNs"]]
            if seen and seen[-1]["inLine"]:
                d = seen[-1]
                samples[r["checkpoint"]] = {"selection": sorted((d["anchor"], d["focus"])),
                    "timeMs": ms(d["receiveNs"]), "browserMs": d["browserMs"]}
    release = next((e for e in events if e["stage"] == "a-release"), None)
    idle = samples.get("idle-after-a-release")
    after_move = samples.get("after-post-release-move")
    move = next((e for e in events if e["stage"] == "move-after-a-release"), None)
    after_move_is_observed = after_move and move and any(r["target"] == "A" and
        r["timeMs"] <= after_move.get("queryStartMs", after_move["timeMs"]) for r in move["receipts"])
    checks = [r["cursorUnchanged"] for r in probe if r["kind"] == "phase31-b-check"]
    next_edges = [e for e in events if e["stage"] == "a-follow-up"]
    return {
        "schemaVersion": 1, "id": ":".join(str(raw[k]) for k in ("app", "arm", "region", "moves", "repeat")),
        "evidence": "vm-observed", "target": {"a": raw["app"], "b": "owned-proxy", "identityGate": gates},
        "condition": {"secondBRoute": raw["arm"], "secondBRegion": raw["region"], "aMovesDuringB": raw["moves"]},
        "coverage": {"receiptLayers": ["pid-tap", "view"] + (["dom"] if raw["app"] == "Chrome" else ["ax-effect"]),
                     "postReleaseIdle": idle is not None, "postReleaseMove": bool(after_move_is_observed)},
        "events": events, "selectionTimeline": samples,
        "score": {
            "setupFailed": raw["status"] == 3,
            "runnerComplete": raw["status"] == 0,
            "aReleaseReceipts": release["receipts"] if release else None,
            "aSelectionChangedAtIdle": (samples["immediately-after-release"]["selection"] != idle["selection"])
                if idle and "immediately-after-release" in samples else None,
            "aSelectionContinuesAfterRelease": (idle["selection"] != after_move["selection"])
                if idle and after_move_is_observed else None,
            "aNextCaret": samples.get("settled-after-follow-up", {}).get("selection"),
            "aNextReceipts": [e["receipts"] for e in next_edges] if next_edges else None,
            "bCursorUnchanged": all(checks) if checks else None,
            "aReleaseApplied": None,
        },
    }


def main():
    parser = argparse.ArgumentParser(description="Emit offline Phase 31 scoring fixtures as JSONL.")
    sources = parser.add_mutually_exclusive_group()
    sources.add_argument("--historical", type=Path, metavar="PHASE25_DIR")
    sources.add_argument("--live", type=Path, metavar="LIVE_JSONL")
    args = parser.parse_args()
    if args.historical:
        print(json.dumps({app: historical_timing(args.historical / name) for app, name in (
            ("Chrome", "timing-stock.jsonl"), ("TextEdit", "timing-text.jsonl"),
        )}))
    elif args.live:
        with args.live.open() as f:
            for line in f:
                print(json.dumps(live_trial(json.loads(line))))
    else:
        for trial in model_matrix():
            print(json.dumps({**trial, "score": score_model(trial)}))


if __name__ == "__main__":
    main()
