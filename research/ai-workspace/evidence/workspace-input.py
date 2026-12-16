from contextlib import ExitStack
from importlib import import_module
import json
from pathlib import Path
import subprocess
import sys
import time

panel = import_module("cursor-panel")


def read(path):
    return [json.loads(line) for line in path.read_text().splitlines() if line.startswith("{")]


def run(binary, display, out):
    with ExitStack() as stack:
        def start(name, kind, *args):
            path = out / f"{name}.jsonl"
            process = panel.spawn(args, path)
            stack.callback(panel.stop, process)
            return panel.ready(path, process, kind)

        v = start("display", "virtual", display, "--persistent")
        a = start("human", "ready", binary, "human")
        b = start("proxy", "ready", binary, "proxy", str(v["did"]))
        hx, hy, _, _ = a["content"]
        x, y, w, h = b["content"]
        assert w == 400 and h == 270
        assert v["did"] == b["display"], (v, b)

        def cmd(*args):
            result = subprocess.run([binary, *map(str, args)], stdout=subprocess.PIPE, text=True, timeout=14, check=True)
            return [json.loads(line) for line in result.stdout.splitlines()]

        snapshots = {"baseline": cmd("snapshot", b["pid"], b["wid"])}
        phases = ("idle", "keyboard", "reread", "explicit", "targeted", "semantic", "activate", "self-activate")
        results = []
        for phase in phases:
            begin = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            mouse = phase in ("reread", "explicit")
            client_phase = "explicit" if phase in ("idle", "keyboard") else phase
            human = None
            client = subprocess.Popen([binary, "client", client_phase, str(b["pid"]), str(b["wid"]), str(x), str(y)],
                                      stdout=subprocess.PIPE, text=True)
            try:
                if phase != "idle":
                    time.sleep(.20 if mouse else .04)
                    human = subprocess.Popen([binary, "human-events", "mouse" if mouse else "keyboard", str(hx), str(hy)])
                output, _ = client.communicate(timeout=10)
                assert client.returncode == 0, (phase, output, client.returncode)
                if human:
                    assert human.wait(timeout=8) == 0
            finally:
                for child in (client, human):
                    if child and child.poll() is None:
                        panel.stop(child)
            time.sleep(.15)
            end = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            def during(name):
                return [row for row in read(out / f"{name}.jsonl") if begin <= row["time"] < end]
            row = {"phase": phase, "client": [json.loads(x) for x in output.splitlines()],
                   "human": during("human"), "proxy": during("proxy")}
            results.append(row)
            panel.emit(row)
        snapshots["after-actions"] = cmd("snapshot", b["pid"], b["wid"])
        cmd("human-events", "mouse", hx, hy)
        cmd("human-events", "keyboard", hx, hy)
        snapshots["after-human-only"] = cmd("snapshot", b["pid"], b["wid"])
        panel.emit({"snapshots": snapshots, "a": a, "b": b})
        before, after = snapshots["after-actions"], snapshots["after-human-only"]
        if before[0]["kind"] == after[0]["kind"] == "image":
            assert before[0]["hash"] == after[0]["hash"]
        assert before[1]["children"] and before[1]["children"] == after[1]["children"]
        return results, snapshots


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:4]))
