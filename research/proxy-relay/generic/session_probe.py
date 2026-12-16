import argparse
from contextlib import ExitStack
import json
import os
from pathlib import Path
import signal
import time

from coverage import BIN, lab, now, park_test_cursor

DISCOVER = Path(__file__).resolve().parents[1] / ".work/discover"

STANDALONE = Path(__file__).resolve().parents[1] / ".work/Parachute Live Relay.app/Contents/MacOS/RelayLab"
ACTIVATION = ("key-only", "empty-self", "empty-regular", "empty-front-window", "empty-accessory", "virtual-front-window")


def trial(out, chrome, experiment, display=None):
    def call(name, binary, *args):
        return lab.invoke(out / (name + ".log"), binary, *map(str, args))

    def child(stack, name, *args, binary=BIN):
        return stack.enter_context(lab.child(out / (name + ".log"), binary, *map(str, args)))

    def wait(name, kind):
        return lab.wait_for(out / (name + ".log"), lambda r: r["kind"] == kind)

    page = out / "page.jsonl"
    pair = lab.rows(out / "identify.jsonl")[-1]
    activating = experiment in ACTIVATION
    ready = {"display": display or 0}
    with ExitStack() as stack:
        if experiment.startswith("empty-"):
            accessory = experiment == "empty-accessory"
            binary = BIN if accessory else STANDALONE
            host = child(stack, "host", "activation-empty", "accessory" if accessory else "regular", binary=binary)
            ready.update(wait("host", "activation-ready"))
        elif experiment == "virtual-front-window":
            binary = BIN
            host = child(stack, "host", "generic", pair["b"], f"--reuse-display={display}")
            ready = wait("host", "lab-ready")
        if not call("ime-source", lab.BIN, "ime-state"):
            source = lab.rows(out / "ime-source.log")[-1]
            stack.callback(call, "ime-restore", lab.BIN, "ime-restore", source["current"],
                           *("enabled" if source[k] else "disabled" for k in ("parentEnabled", "paletteEnabled")))
            if not call("ime-select", lab.BIN, "ime-select", chrome):
                call("ime-compose", lab.BIN, "ime-key", chrome, "compose")
        try:
            lab.wait_for(page, lambda r: r["role"] == "A" and
                         r.get("inputType") == "insertCompositionText" and r.get("human") == "か")
            marked = True
        except RuntimeError:
            marked = False
        park_test_cursor()
        child(stack, "watch", "watch", chrome, chrome, "Parachute Takeover A")
        wait("watch", "watch")
        started = now()
        if experiment == "display-late":
            child(stack, "display", "hold-display")
            ready = wait("display", "display-ready")
        elif experiment == "display-reuse":
            child(stack, "host", "generic", pair["b"], f"--reuse-display={display}")
            ready = wait("host", "lab-ready")
            wait("host", "video-start")
            if ready["display"] != display:
                raise RuntimeError("did not reuse the requested display")
        elif experiment == "key-only":
            x, y, _, _ = pair["bFrame"]
            call("activate", BIN, "post", "session", "click", 0, x + 80, y + 120, pair["b"], chrome)
        elif experiment == "empty-self":
            os.kill(host.pid, signal.SIGUSR1)
        elif experiment in ("ax-text", "ax-text-off"):
            flags = ("--ax-text-proxy",) if experiment == "ax-text" else ()
            host = child(stack, "host", "generic", pair["b"], f"--reuse-display={display}", *flags)
            ready = wait("host", "lab-ready")
            wait("host", "video-start")
            methods = ("value", "selected") if experiment == "ax-text" else ("absent",)
            for method in methods:
                if call("ax-" + method, DISCOVER, "--ax-text", host.pid, "Parachute Video Proxy", method):
                    raise RuntimeError(f"external AX {method} probe failed")
                if method != "absent":
                    expected = "172" if method == "value" else "182"
                    lab.wait_for(page, lambda r: r["role"] == "B" and r["value"] == expected)
        elif activating:
            method = "front-window" if experiment.endswith("front-window") else "ignoring"
            call("activate", binary, "activate", host.pid, method)
        time.sleep(.45)
        finished = now()
        if activating:
            call("focus-back", BIN, "refocus", chrome)
        confirm_time = now()
        if marked:
            call("confirm", lab.BIN, "ime-key", chrome, "confirm")
            time.sleep(.25)
        watch = [r for r in lab.rows(out / "watch.log") if r["kind"] == "watch"]
        before = next(r for r in reversed(watch) if r["t"] < started)
        after = [r for r in watch if started <= r["t"] <= finished]
        if not after:
            raise RuntimeError("no in-window watcher samples")
        window_states = lambda r: [entry for entry in r["z"] if entry[0] in (pair["a"], pair["b"])]
        events = lab.rows(page)
        a_events = [r for r in events if r["role"] == "A"]
        ends = [r for r in a_events if r["kind"] == "compositionend"]
        host_rows = lab.rows(out / "host.log")
        print(json.dumps(dict(experiment=experiment, display=ready["display"],
            before=window_states(before), after=window_states(after[-1]),
            geometryOrOrderChanged=any(window_states(r) != window_states(before) for r in after),
            frontChanged=any(r["front"] != before["front"] for r in after),
            cursorChanged=any((r["x"], r["y"]) != (before["x"], before["y"]) for r in after),
            nonAObserved=any(r["focusedWindow"] and not r["aFocused"] for r in after),
            blur=any(r["kind"] == "blur" and started <= r["received"] <= finished for r in a_events),
            marked=marked, preserved=marked and len(ends) == 1 and ends[0]["received"] >= confirm_time and
            ends[0].get("compositionData") == "か",
            compositionEndedEarly=any(started <= r["received"] < confirm_time for r in ends),
            bDOMFocused=any(r["role"] == "B" and r["kind"] == "focus" and started <= r["received"] <= finished for r in events),
            helperActivated=any(r["kind"] == "app-did-active" and started <= r["t"] <= finished for r in host_rows),
            helperKey=any(r["kind"] == "window-key" or r.get("key") is True for r in host_rows),
            windows=ready.get("windows"))), flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("experiment", choices=("display-late", "display-reuse", "ax-text", "ax-text-off", *ACTIVATION))
    parser.add_argument("--reps", type=int, default=3)
    args = parser.parse_args()
    args.out.mkdir()
    with ExitStack() as stack:
        display = None
        if args.experiment in ("display-reuse", "virtual-front-window", "ax-text", "ax-text-off"):
            log = args.out / "display.log"
            stack.enter_context(lab.child(log, BIN, "hold-display"))
            display = lab.wait_for(log, lambda r: r["kind"] == "display-ready")["display"]
        for run in range(1, args.reps + 1):
            try:
                lab.trial(args.out / str(run), lambda out, chrome: trial(out, chrome, args.experiment, display), force=True)
            except RuntimeError as error:
                print(json.dumps(dict(trial=run, setupFailure=str(error))), flush=True)


if __name__ == "__main__":
    main()
