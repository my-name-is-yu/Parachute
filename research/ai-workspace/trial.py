import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import subprocess
import time


WORK = Path(".work")
OPS = ("click", "double", "right", "drag", "scroll", "field", "text", "undo", "save", "escape", "new")


def rows(path):
    if not path.exists():
        return []
    lines = path.read_text().splitlines()
    return [json.loads(line) for line in lines if line.startswith("{") and line.endswith("}")]


@contextmanager
def child(log, executable, *args):
    with log.open("w") as f, subprocess.Popen([WORK / executable, *map(str, args)], stdout=f,
                                               stderr=subprocess.STDOUT) as proc:
        try:
            yield proc
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill()


def wait(log, kind, proc):
    for _ in range(100):
        for row in rows(log):
            if row["kind"] == kind:
                return row
        if proc.poll() is not None:
            break
        time.sleep(.05)
    raise RuntimeError(f"{kind} missing in {log}")


def drive(mode, op, target, front):
    return [WORK / "drive", str(mode), op, str(target["pid"]), str(target["wid"]), str(front["pid"])]


def trial(out, mode, display):
    out.mkdir()
    with child(out / "human.jsonl", "fixture", "human", 0) as human:
        a = wait(out / "human.jsonl", "ready", human)
        with child(out / "agent.jsonl", "fixture", "agent" if mode else "agent-front", display) as agent:
            b = wait(out / "agent.jsonl", "ready", agent)
            if b["display"] != display:
                raise RuntimeError("agent was not born on the virtual display")
            front = a if mode else b
            time.sleep(.3)
            with (out / "posts.jsonl").open("w") as log:
                writing = subprocess.Popen(drive(0, "human", a, a), stdout=log, stderr=log) if mode else None
                statuses = {}
                try:
                    time.sleep(.25)
                    for op in OPS:
                        before = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
                        result = subprocess.run(drive(mode, op, b, front), text=True, capture_output=True, timeout=3)
                        statuses[op] = dict(code=result.returncode, start=before,
                                            end=time.clock_gettime_ns(time.CLOCK_UPTIME_RAW),
                                            observation=result.stdout.strip())
                        time.sleep(.12)
                finally:
                    if writing:
                        writing.wait(timeout=7)
                time.sleep(.25)
    ra, rb = [rows(out / f"{role}.jsonl") for role in ("human", "agent")]
    kinds = {r["kind"] for r in rb}
    start = statuses["click"]["start"]
    text_a = [r for r in ra if r["kind"] == "text"]
    result = dict(mode=mode, agentDisplay=display, exactA=[r["length"] for r in text_a if r["prefix"]] ==
                  list(range(1,49)) and len(text_a) == 48,
                  lostA=any(r["kind"] in ("NSWindowDidResignKeyNotification", "NSWindowDidMoveNotification",
                                         "NSWindowDidResizeNotification") and r["t"] >= start for r in ra),
                  click=any(r["kind"] == "stroke" and not r["segments"] and
                            statuses["click"]["start"] <= r["t"] < statuses["double"]["start"] for r in rb),
                  double=any(r["kind"] == "down" and r["clicks"] == 2 for r in rb),
                  right="right" in kinds, drag=any(r["kind"] == "stroke" and r["segments"] >= 2 for r in rb),
                  scroll="scroll" in kinds, text=any(r["kind"] == "text" and r["prefix"] and r["length"] == 5 for r in rb),
                  undo="undo" in kinds, new=any(r["kind"] == "new" and r["display"] == display for r in rb),
                  sheet=any(r["kind"] == "sheet" and r["wid"] > 0 for r in rb),
                  dismiss="sheet-dismiss" in kinds, statuses=statuses)
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(out.name, {k: v for k, v in result.items() if k != "statuses"}, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--isolated-synthetic-vm", action="store_true", required=True)
    parser.add_argument("--reps", type=int, choices=range(1, 4), default=3)
    parser.add_argument("--mode", type=int, choices=range(5), action="append")
    args = parser.parse_args()
    args.out.mkdir()
    with child(args.out / "display.jsonl", "display", 180) as display:
        screen = wait(args.out / "display.jsonl", "virtual", display)["did"]
        for mode in args.mode or range(5):
            for rep in range(1, args.reps + 1):
                trial(args.out / f"mode-{mode}-{rep}", mode, screen)
