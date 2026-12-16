import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / "concurrent-window-control"))
import takeover_lab as lab

APP = ROOT / ".work/Parachute Relay Research.app"
BIN = APP / "Contents/MacOS/RelayLab"

TEXTEDIT = "/System/Applications/TextEdit.app"
TITLE = "Parachute Relay Draft.txt"


def exercise(out, human, policy, method):
    def invoke(name, *args):
        return lab.invoke(out / f"{name}.log", *map(str, args), timeout=6)

    with lab.child(out / "host.log", BIN, "host", policy, str(human), "0", "panel") as host:
        ready = lab.wait_for(out / "host.log", lambda r: r["kind"] == "lab-ready")
        with lab.child(out / "watch.log", BIN, "watch", str(human), str(host.pid), TITLE):
            baseline = lab.wait_for(out / "watch.log", lambda r: r["kind"] == "watch" and r["aFocused"])
            x, y, w, h = ready["frame"]
            start = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            if method in ("running", "ignoring", "ax"):
                status = invoke("sender", BIN, "activate", host.pid, method)
            elif method == "open":
                status = invoke("sender", "/usr/bin/open", "-a", APP)
            elif method == "script":
                status = invoke("sender", "/usr/bin/osascript", "-e", f'tell application "{APP}" to activate')
            else:
                status = invoke("sender", BIN, "post", method, "click", 0, x + w / 2, y + h / 2, 0, human)
            time.sleep(1)
            invoke("front", BIN, "front")
            front = lab.rows(out / "front.log")[-1]["front"]
            after_key = (invoke("after-key", BIN, "post", "hid", "key", 0, 0, 0, 0, host.pid)
                         if front == host.pid else None)
            samples = [r for r in lab.rows(out / "watch.log") if r["t"] >= start]
            events = [r for r in lab.rows(out / "host.log") if r["t"] >= start]
            result = {"status": status, "afterKeyStatus": after_key, "frontAt1s": front,
                      "frontChanged": any(r["front"] != human for r in samples),
                      "focusChanged": any(not r["aFocused"] for r in samples if r["kind"] == "watch"),
                      "cursorChanged": any((r["x"], r["y"]) != (baseline["x"], baseline["y"])
                                           for r in samples if r["kind"] == "watch"),
                      "activated": any(r["kind"] == "app-did-active" for r in events),
                      "proxyKey": any(r["kind"] == "window-key" for r in events),
                      "appInput": [r["type"] for r in events if r["kind"] == "lab-app-input"],
                      "imeMeasured": False}
            (out / "result.json").write_text(json.dumps(result) + "\n")
            print(out.name, json.dumps(result), flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--methods", nargs="+", default=("running", "hid"))
    parser.add_argument("--policies", nargs="+", default=("accessory", "yield", "prohibited"))
    parser.add_argument("--reps", type=int, default=3)
    args = parser.parse_args()
    if subprocess.run(["/usr/bin/pgrep", "-x", "TextEdit"], capture_output=True).returncode == 0:
        raise SystemExit("close existing TextEdit before running synthetic document trials")
    args.out.mkdir(parents=True)
    draft = (args.out / TITLE).resolve()
    draft.write_text("Synthetic draft\n")
    subprocess.run(["/usr/bin/open", "-n", "-a", TEXTEDIT, draft], check=True, timeout=6)
    human = None
    try:
        for _ in range(10):
            row = json.loads(subprocess.check_output([BIN, "front"], text=True, timeout=4))
            if row["bundle"] == "com.apple.TextEdit":
                human = row["front"]
                break
            time.sleep(0.25)
        if not human:
            raise RuntimeError("TextEdit did not become frontmost")
        for policy in args.policies:
            for method in args.methods:
                for rep in range(args.reps):
                    out = args.out / f"{policy}-{method}-{rep + 1}"
                    out.mkdir()
                    subprocess.run(["/usr/bin/open", "-a", TEXTEDIT, draft], check=True, timeout=6)
                    try:
                        exercise(out, human, policy, method)
                    except (RuntimeError, subprocess.TimeoutExpired) as error:
                        (out / "result.json").write_text(json.dumps({"setupFailure": str(error)}) + "\n")
                        print(out.name, str(error), flush=True)
    finally:
        if human:
            os.kill(human, signal.SIGTERM)


if __name__ == "__main__":
    main()
