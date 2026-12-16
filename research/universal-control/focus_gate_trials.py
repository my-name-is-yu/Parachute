import argparse
from itertools import combinations
import json
from pathlib import Path
import subprocess
import time

from continuity import run
from harness import WORK, read_log, wait_for
from tracking_trials import park


BINARY = WORK / "fixture-tracking"
FULL = ("defocus", "focus", "key1", "key2")


def invoke(*args):
    result = subprocess.check_output([BINARY, *map(str, args)], text=True, timeout=4)
    return [json.loads(line) for line in result.splitlines()]


def trial(output, name, option, records, click=False, mode="type"):
    path = output / f"{name}.target"
    with path.open("w") as log:
        receiver = subprocess.Popen([BINARY, "tracking-gate", "nonkey", "reject", option, "focus"],
                                    stdout=log, stderr=log)
        try:
            ready = wait_for(lambda: next((r for r in read_log(path) if r["event"] == "tracking-ready"), None))
            assert ready
            assert wait_for(lambda: any(r["event"] == "tracking-focus" and r["front"] == ready["pid"]
                                        and r["alternateKey"] == 1 for r in read_log(path)))
            park(ready["x"] + 200, ready["y"] + 140)

            def exercise():
                human = next(r for r in read_log(output / f"{name}-{mode}.fixture") if r["event"] == "windows")
                initial = [r for r in read_log(path) if r["event"] == "tracking-focus"][-1]
                assert initial["active"] == initial["targetKey"] == initial["alternateKey"] == 0, initial
                assert initial["front"] == human["pid"], initial
                stages = invoke("tracking-focus-records", ready["pid"], ready["alternate"], ready["wid"],
                                *records) if records else []
                time.sleep(0.20)
                after_records = [r for r in read_log(path) if r["event"] == "tracking-focus"][-1]
                if after_records["front"] != human["pid"]:
                    return dict(initial=initial, stages=stages, afterRecords=after_records, mouse=[],
                                click=[], refused="foreground changed")
                mouse = invoke("tracking-send", ready["pid"], ready["wid"])
                time.sleep(0.28)
                before_click = [r for r in read_log(path) if r["event"] == "tracking-focus"][-1]
                click_trace = invoke("tracking-human-click", human["pid"], human["human"]) if click else []
                time.sleep(0.22)
                after_click = [r for r in read_log(path) if r["event"] == "tracking-focus"][-1]
                received_click = any(r["event"] == "tracking-human-click-received" and r["wid"] == human["human"]
                                     for r in read_log(output / f"{name}-{mode}.fixture"))
                return dict(initial=initial, stages=stages, afterRecords=after_records, mouse=mouse,
                            beforeClick=before_click, click=click_trace, afterClick=after_click,
                            receivedClick=received_click)

            run(output, output, name, mode, {"pid": ready["pid"], "windowID": ready["wid"]},
                None, {}, tap=True, invoke=exercise)
        finally:
            receiver.terminate()
            receiver.wait(timeout=5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--subsets", action="store_true")
    args = parser.parse_args()
    args.output.mkdir()
    if args.subsets:
        for count in range(1, len(FULL)):
            for subset in combinations(FULL, count):
                trial(args.output, "-".join(subset), "app", subset)
    else:
        for option in ("app", "key"):
            trial(args.output, f"baseline-{option}", option, ())
            trial(args.output, f"full-{option}", option, FULL)
        trial(args.output, "full-click", "app", FULL, click=True)
        trial(args.output, "full-mark", "app", FULL, mode="mark")
