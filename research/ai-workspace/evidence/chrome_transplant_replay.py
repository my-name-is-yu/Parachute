import argparse
import json
from pathlib import Path


def jsonl(path):
    return [json.loads(line) for line in path.read_text().splitlines()]


def merge_recording(folder):
    trial = jsonl(folder / "trial.jsonl")
    before = next(row for row in trial if row["stage"] == "before")
    parked = next(row for row in trial if row["stage"] == "parked")
    restored = next(row for row in trial if row["stage"] == "restored")
    ids = {before["wid"], parked["target"]["window"], restored["wid"]}
    for row in trial:
        keep = {"stage", "ns", "wid", "target", "space", "event", "events", "aEvents", "focus"}
        entry = {k: v for k, v in row.items() if k in keep}
        if "tabs" in row:
            fields = row["tabs"].split(", ")
            entry["chrome_window"] = int(fields[0])
            entry["active_tab_index"] = int(fields[1])
            entry["tab_ids"] = list(map(int, fields[2:4]))
        if "byTab" in row:
            entry["documents"] = {tab: {k: state[k] for k in (
                "boot", "connection", "draft", "y", "saves", "session", "httpOnly"
            )} for tab, state in row["byTab"].items()}
        if row["stage"] == "relay":
            entry.update(event=row["kind"], stage="relay-reply", ok=row["result"]["ok"])
        yield entry
    for row in jsonl(folder / "windowserver.jsonl"):
        if row["kind"] == "geometry":
            yield dict(stage="windowserver", ns=row["ns"],
                       windows=[w for w in row["windows"] if w["id"] in ids])
    for line in (folder / "physical.log").read_text().splitlines():
        parts = line.split()
        if parts[0] == "frame":
            _, pts, status, count, ns, display_time = parts
            yield dict(stage="physical-frame", ns=int(ns), pts=int(pts), status=int(status),
                       marker_pixels=int(count), display_time=display_time)


def park_gates(events):
    def stage(name):
        return next(row for row in events if row["stage"] == name)

    old_id = stage("before")["wid"]
    new_id = stage("parked")["target"]["window"]
    end = stage("preview-open-request")["ns"]
    start = stage("park-request")["ns"]
    windows = [row for row in events if row["stage"] == "windowserver" and start <= row["ns"] < end]
    born = next(row["ns"] for row in windows if any(
        w["id"] == new_id and w["onScreen"] and not w["physical"] for w in row["windows"]))
    gone = next((row["ns"] for row in windows if row["ns"] >= born
                 and all(w["id"] != old_id for w in row["windows"])), None)
    frames = [row for row in events if row["stage"] == "physical-frame" and born <= row["ns"] < end
              and row["status"] == 0]
    last_marker = max((f["ns"] for f in frames if f["marker_pixels"] > 100), default=None)
    first_clean = next((f["ns"] for f in frames if gone is not None
                        and f["ns"] > max(gone, last_marker or born)
                        and f["marker_pixels"] <= 100), None)
    return dict(birth_ns=born, last_marker_ns=last_marker, source_absent_ns=gone,
                confirmed_clear_ns=first_clean, registered_ns=stage("parked")["ns"],
                first_edit_reply_ns=stage("relay-reply")["ns"])


def main():
    parser = argparse.ArgumentParser()
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--recording", type=Path)
    source.add_argument("--timeline", type=Path)
    parser.add_argument("--emit-timeline", action="store_true")
    args = parser.parse_args()
    events = sorted(merge_recording(args.recording) if args.recording else jsonl(args.timeline),
                    key=lambda row: row["ns"])
    if args.emit_timeline:
        for row in events:
            print(json.dumps(row, ensure_ascii=False, separators=(",", ":")))
    else:
        gates = park_gates(events)
        birth = gates["birth_ns"]
        print(json.dumps({key.replace("_ns", "_ms_from_birth"): (
            round((value - birth) / 1e6, 1) if value is not None else None
        ) for key, value in gates.items()}))


if __name__ == "__main__":
    main()
