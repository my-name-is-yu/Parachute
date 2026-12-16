import argparse
from pathlib import Path
import subprocess
import time

from continuity import run
from focus_gate_trials import BINARY, invoke
from harness import read_log, wait_for
from tracking_trials import park


def trial(output, arm, mode="type"):
    target_log = output / f"{arm}-{mode}.target"
    human_log = output / f"{arm}-{mode}.fixture"

    def latest():
        return next(r for r in reversed(read_log(target_log)) if r["event"] == "tracking-focus")

    with target_log.open("w") as log:
        receiver = subprocess.Popen([BINARY, "tracking-gate", "nonkey", "reject", "key", "focus-hid"],
                                    stdout=log, stderr=log)
        try:
            ready = wait_for(lambda: next((r for r in read_log(target_log) if r["event"] == "tracking-ready"), None))
            assert ready
            assert wait_for(lambda: any(r["event"] == "tracking-focus" and r["front"] == ready["pid"]
                                        for r in read_log(target_log)))
            park(ready["x"] + (200 if arm == "inside" else -20), ready["y"] + 140)

            def exercise():
                human = next(r for r in read_log(human_log) if r["event"] == "windows")
                start = latest()
                assert start["front"] == human["pid"] and not start["active"] and not start["targetKey"], start
                records = invoke("tracking-focus-records", ready["pid"], ready["alternate"], ready["wid"],
                                 "focus", "key1")
                assert wait_for(lambda: latest()["targetKey"] and latest()["front"] == human["pid"])
                result = dict(records=records, primed=latest())
                if arm in ("inside", "outside", "no-fields"):
                    args = ["no-fields"] if arm == "no-fields" else []
                    result["ai"] = invoke("tracking-send", ready["pid"], ready["wid"], *args)
                elif arm == "owned-click":
                    result["human"] = invoke("tracking-hid", human["pid"], human["pid"], human["human"], "human")
                elif arm == "overlap":
                    path = output / f"{arm}-{mode}.sender"
                    with path.open("w") as sender_log:
                        sender = subprocess.Popen([BINARY, "tracking-send", str(ready["pid"]),
                                                   str(ready["wid"]), "overlap"], stdout=sender_log, stderr=sender_log)
                        try:
                            assert wait_for(lambda: any(r["event"] == "tracking-view" and r["kind"] == 1
                                                        for r in read_log(target_log)), 1)
                            result["human"] = invoke("tracking-hid", human["pid"], human["pid"],
                                                     human["human"], "human")
                        finally:
                            sender.wait(timeout=4)
                        result["ai"] = read_log(path)
                else:
                    result["intoReceiver"] = invoke("tracking-hid", human["pid"], ready["pid"],
                                                    ready["wid"], "receiver")
                    result["foregroundReceiver"] = wait_for(lambda: latest() if latest()["front"] == ready["pid"] else None,
                                                            0.4)
                    if result["foregroundReceiver"]:
                        result["backToHuman"] = invoke("tracking-hid", ready["pid"], human["pid"], human["human"], "human")
                time.sleep(0.20)
                result["final"] = latest()
                for name, source in (("humanReceipts", human_log), ("receiverReceipts", target_log)):
                    result[name] = [r for r in read_log(source) if r["event"] == "tracking-hid-receipt"]
                return result

            return run(output, output, arm, mode, {"pid": ready["pid"], "windowID": ready["wid"]},
                       None, {}, tap=True, invoke=exercise, mouse=True)
        finally:
            receiver.terminate()
            receiver.wait(timeout=5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("arms", nargs="+", choices=["inside", "outside", "no-fields", "owned-click", "overlap", "handoff"])
    parser.add_argument("--mode", choices=["type", "mark"], default="type")
    args = parser.parse_args()
    args.output.mkdir()
    for arm in args.arms:
        trial(args.output, arm, args.mode)
