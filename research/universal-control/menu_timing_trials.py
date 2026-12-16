import argparse
from pathlib import Path
import subprocess
import time
import uuid

from capture import menu_target
from continuity import fixture
from harness import WORK, emit, page, read_log, window, wait_for


def trial(output, target, kind, mode, delay):
    label = f"{kind}-{mode}-{delay}"
    trace, human = (output / f"{label}.{suffix}" for suffix in ("jsonl", "human"))
    with fixture(human, "type") as (_, ready), trace.open("w") as log:
        subprocess.run([WORK / "menu-timing", mode, kind, str(target["pid"]), str(target["windowID"]),
                        str(ready["pid"]), str(delay)], stdout=log, check=True, timeout=5)
        time.sleep(0.10)
        records = read_log(trace)
        human_rows = read_log(human)
        receipts = [
            row for row in human_rows if row["event"] in {"stream-key", "stream-storage"} and row["serial"] == 1]
    events = {row["event"]: row for row in records}
    marker = events["marker-post"]["time"]
    trigger = events.get("trigger", {}).get("time")
    closed = events.get("menu-gone", {}).get("time")
    keys = [row for row in receipts if row["event"] == "stream-key" and row["role"] == "original"]
    stored = [row["value"] for row in receipts if row["event"] == "stream-storage" and row["role"] == "original"]
    if mode == "control":
        assert "refused" in events and stored == ["a"], (label, receipts, records)
    emit(label, role=events["preflight"]["role"], refused="refused" in events,
         shown="menu-seen" in events, cancel=events.get("cancel-return", {}).get("status"),
         disappearanceObserved=closed is not None,
         keyAfterTriggerMs=round((marker - trigger) * 1000, 1) if trigger is not None else None,
         keyAfterDisappearanceMs=round((marker - closed) * 1000, 1) if closed is not None else None,
         received=len(keys), stored=stored,
         foregroundChanged=any(row["event"] == "human" and row["time"] >= marker and row["front"] != ready["pid"]
                               for row in human_rows))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("target", choices=["drawn", "safari"])
    options = parser.parse_args()
    output = options.output.resolve()
    output.mkdir()

    def run(target):
        for mode, delay in [("control", 20), ("preflight", 20), ("observe", 20),
                            ("cancel", 0), ("cancel", 20), ("cancel", 120), ("cancel", 250)]:
            trial(output, target, options.target, mode, delay)

    if options.target == "drawn":
        with menu_target(output / "target.jsonl") as target:
            run(target)
    else:
        with page() as (url, _, _):
            token = uuid.uuid4().hex[:8]
            subprocess.run(["open", "-a", "Safari", f"{url}?semanticProbe={token}"], check=True, timeout=10)
            target = wait_for(lambda: window("Safari", token), 15)
            if not target:
                raise RuntimeError("Safari test page not identified")
            run(target)


if __name__ == "__main__":
    main()
