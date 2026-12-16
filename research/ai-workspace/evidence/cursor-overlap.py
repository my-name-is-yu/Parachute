import json
from pathlib import Path
import subprocess as sp
import sys

from importlib import import_module

panel_batch = import_module("cursor-panel")


def main():
    ingress, panel, drive, display, out = map(Path, sys.argv[1:])
    processes = []
    try:
        def start(name, kind, *args):
            path = out / (name + ".jsonl")
            process = panel_batch.spawn(args, path)
            processes.append(process)
            return panel_batch.ready(path, process, kind)

        start("display", "virtual", display, "--persistent")
        human = start("human", "ready", panel, "control")
        ai = start("ai", "ready", panel, "virtual", "track")
        hx, hy, *_ = human["frame"]
        ax, ay, *_ = ai["frame"]
        with (out / "ingress.jsonl").open("w") as log:
            sp.run([ingress, str(hx + 145), str(hy + 100), str(ax + 145), str(ay + 160),
                    drive, str(ai["pid"]), str(ai["wid"]), str(human["pid"]), "110,10"],
                   stdout=log, timeout=10, check=True)
        for name in ("human", "ai", "ingress"):
            rows = [json.loads(line) for line in (out / (name + ".jsonl")).read_text().splitlines()]
            types = [row["kind"] for row in rows if row["kind"] not in ("tap", "human")]
            print(name, types)
    finally:
        for process in reversed(processes):
            panel_batch.stop(process)


if __name__ == "__main__":
    main()
