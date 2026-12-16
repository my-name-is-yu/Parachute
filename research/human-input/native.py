#!/usr/bin/env python3
import argparse
import json
import os
from pathlib import Path
import queue
import signal
import subprocess
import tempfile
import time
import uuid

from run import HERE, WORK, build_binary, start_reading, stop


def trial(mode, route, display, title, output, index):
    cmd = [str(WORK / "native-probe"), mode, route, str(display), *([title] if title else [])]
    proc = subprocess.Popen(cmd, text=True, stdout=subprocess.PIPE)
    start = None
    finish = None
    deadline = time.monotonic() + 10

    def record(row):
        print(json.dumps({"trial": index, "target": mode, "route": route, **row}, ensure_ascii=False),
              file=output, flush=True)

    try:
        reader = start_reading(proc)
        while True:
            row = reader.get(timeout=max(.001, deadline - time.monotonic()))
            if row is None:
                break
            record(row)
            if row["kind"] == "native-probe-start":
                start = row
            if row["kind"] == "native-probe-finish":
                finish = row
        status = proc.wait(timeout=1)
    except (queue.Empty, subprocess.TimeoutExpired):
        status = -1
        record({"kind": "watchdog-timeout"})
    finally:
        stop(proc)
        if start and (not finish or finish["buttons"] or finish["system"] != start["system"]):
            recovery = subprocess.run([str(WORK / "native-probe"), "recover", *map(str, start["system"]), str(display)],
                                      stdout=subprocess.PIPE, text=True, timeout=3, check=True)
            row = json.loads(recovery.stdout)
            record(row)
            if row["buttons"] or row["system"] != start["system"]:
                raise RuntimeError("Input recovery failed")
    record({"kind": "exit", "status": status})
    return status == 0


def main():
    parser = argparse.ArgumentParser(description="Unlocked research VM only: leave all hardware input idle.")
    parser.add_argument("target", choices=("appkit", "textedit", "geometry", "source-state"))
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--runs", default=3, type=int, choices=range(1, 6))
    parser.add_argument("--source-overlap", action="store_true", help="Compare source states with the virtual panel held or idle")
    parser.add_argument("--hybrid", action="store_true", help="Compare native, boundary-handover and targeted overlap")
    args = parser.parse_args()
    if args.output.exists() or not args.output.parent.is_dir():
        parser.error("use a fresh output path in an existing directory")
    if (args.source_overlap or args.hybrid) and args.target != "textedit":
        parser.error("--source-overlap and --hybrid require the TextEdit target")
    if args.source_overlap and args.hybrid:
        parser.error("choose --source-overlap or --hybrid")
    if args.target == "textedit" and subprocess.run(["pgrep", "-x", "TextEdit"], stdout=subprocess.DEVNULL).returncode != 1:
        parser.error("TextEdit must not already be running")
    WORK.mkdir(exist_ok=True)
    build_binary(HERE / "NativeProbe.mm", WORK / "native-probe", ["AppKit", "Carbon"])
    build_binary(HERE.parent / "concurrent-window-control" / "VirtualDisplay.mm", WORK / "native-display", ["AppKit"])
    display = subprocess.Popen([str(WORK / "native-display"), "--persistent"], text=True, stdout=subprocess.PIPE)
    editor = None
    try:
        info = start_reading(display).get(timeout=6)
        if not info or info.get("kind") != "virtual":
            raise RuntimeError("Virtual display was not created")
        with tempfile.TemporaryDirectory(dir=WORK, prefix="native-") as directory, args.output.open("x") as output:
            title = None
            if args.target == "textedit":
                title = "ParachuteFixture-" + uuid.uuid4().hex[:8]
                fixture = Path(directory) / (title + ".txt")
                fixture.write_text("前置き｜青い空に白い雲が流れる｜後書き", encoding="utf-8")
                subprocess.run(["open", "-a", "TextEdit", str(fixture)], check=True, timeout=5)
                deadline = time.monotonic() + 5
                while not editor and time.monotonic() < deadline:
                    found = subprocess.run(["pgrep", "-x", "TextEdit"], stdout=subprocess.PIPE, text=True, timeout=1)
                    pids = found.stdout.split()
                    if len(pids) == 1:
                        editor = int(pids[0])
                    time.sleep(.1)
                if editor is None:
                    raise RuntimeError("Expected exactly one disposable TextEdit process")
                time.sleep(1)
            routes = ["native", "pid", "sky", "sky-meta", "sky-annotated", "sky-psn", "sky-record"]
            if args.target == "geometry":
                routes = ["geometry-native-move", "geometry-ax-move", "geometry-native-resize",
                          "geometry-ax-resize", "handover", "tracking"]
            elif not title:
                routes.append("shim")
            if args.source_overlap:
                routes = [f"sky:{state}:{real}" for state in (-1, 0, 1) for real in ("idle", "held")]
            if args.hybrid:
                routes = [f"hybrid-{gesture}-{ownership}" for ownership in ("native", "handover", "virtual")
                          for gesture in ("select", "hover")]
            if args.target == "source-state":
                routes = [f"{route}:{state}:{real}" for route in ("pid", "sky", "sky-annotated")
                          for state in (-1, 0, 1) for real in ("idle", "held")]
                routes.extend(f"{route}:{state}:idle" for route in ("native", "native-drop", "native-hid-drop")
                              for state in (-1, 1))
                routes.append("native-hid-relay:1:idle")
            ok = True
            for index in range(1, args.runs + 1):
                for route in routes:
                    target = "appkit" if args.target in ("geometry", "source-state") else args.target
                    ok = trial(target, route, info["did"], title, output, index) and ok
            if not ok:
                raise SystemExit("A probe failed; inspect JSONL")
    finally:
        if editor is not None:
            try:
                os.kill(editor, signal.SIGTERM)
            except ProcessLookupError:
                pass
        stop(display)


if __name__ == "__main__":
    main()
