import json
from importlib import import_module
from pathlib import Path
import subprocess as sp
import sys
import time

panel_batch = import_module("cursor-panel")


def verify(logs, human, proxy, capture):
    probe = logs["priority"]
    if capture == "omits":
        return
    kinds = ["move", "down", "up", "down", "drag", "up", "scroll"]
    for phase in ("baseline", "priority-explicit", "priority-reread"):
        start = next(row["t"] for row in probe if row["kind"] == "phase" and row["phase"] == phase)
        end = next(row["t"] for row in probe if row["kind"] == "stroke-result" and row["phase"] == phase)
        arrivals = [row for row in logs["human"] if start <= row.get("t", 0) <= end]
        direct = [row for row in arrivals if row["kind"] in kinds]
        y = human["frame"][3] - 100
        assert [row["kind"] for row in direct] == kinds, (phase, direct)
        assert [row["local"] for row in direct] == [[145, y]] * 4 + [[255, y - 12]] * 3
        exits = sum(row["kind"] == "exit" for row in arrivals)
        enters = sum(row["kind"] == "enter" for row in arrivals)
        expected_shapes = ["ibeam"] * 4 + ["hand"] * 3
        shapes = sum(row["shape"] == expected for row, expected in zip(direct, expected_shapes))
        print(f"{phase}: 7 deliveries, 0 pt error, {enters} enters, {exits} exits, {shapes}/7 expected cursor shapes")
    clicks = [row for row in logs["proxy"] if row["kind"] in ("down", "tracked-up")]
    assert [row["kind"] for row in clicks] == ["down", "tracked-up"]
    assert all(not row["key"] and row["local"] == [145, proxy["frame"][3] - 160] for row in clicks)
    assert [row["phase"] for row in probe if row["kind"] == "relay"] == ["priority-explicit"]
    assert [row["phase"] for row in probe if row["kind"] == "relay-refused"] == ["priority-reread"]
    assert any(row["kind"] == "restore" and row["mechanism"] == "hid-human" and
               row["phase"] == "hid-human-control" and row["status"] == 0 for row in probe)
    print("Explicit proxy click delivered; cursor-reread click refused; forced HID restore succeeded")


def main():
    probe, panel, drive, display, out = map(Path, sys.argv[1:6])
    capture = sys.argv[6] if len(sys.argv) > 6 else "shows"
    processes = []
    try:
        def start(name, kind, *args):
            path = out / (name + ".jsonl")
            process = panel_batch.spawn(args, path)
            processes.append(process)
            return panel_batch.ready(path, process, kind)

        virtual = start("display", "virtual", display, "--persistent")
        human = start("human", "ready", panel, "control", "priority")
        proxy = start("proxy", "ready", panel, "virtual", "track", "priority")
        hx, hy, *_ = human["frame"]
        x, y, w, h = proxy["frame"]
        assert virtual["x"] <= x <= x + w <= virtual["x"] + virtual["width"]
        assert virtual["y"] <= y <= y + h <= virtual["y"] + virtual["height"]
        time.sleep(0.25)
        with (out / "priority.jsonl").open("w") as log:
            sp.run([probe, drive, *map(str, (proxy["pid"], proxy["wid"], human["pid"],
                                            hx + 145, hy + 100, x, y, w, h)), capture],
                   stdout=log, timeout=18, check=True)
        logs = {}
        for name in ("human", "proxy", "priority"):
            path = out / (name + ".jsonl")
            logs[name] = [json.loads(line) for line in path.read_text().splitlines()]
            print(f"{name}: {len(logs[name])} records")
        verify(logs, human, proxy, capture)
    finally:
        for process in reversed(processes):
            panel_batch.stop(process)


if __name__ == "__main__":
    main()
