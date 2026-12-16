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


def main():
    parser = argparse.ArgumentParser(description="Emit offline Phase 31 scoring fixtures as JSONL.")
    parser.add_argument("--historical", type=Path, metavar="PHASE25_DIR")
    args = parser.parse_args()
    if args.historical:
        print(json.dumps({app: historical_timing(args.historical / name) for app, name in (
            ("Chrome", "timing-stock.jsonl"), ("TextEdit", "timing-text.jsonl"),
        )}))
    else:
        for trial in model_matrix():
            print(json.dumps({**trial, "score": score_model(trial)}))


if __name__ == "__main__":
    main()
