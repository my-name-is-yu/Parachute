import argparse
import json
from pathlib import Path
import subprocess
import time

from takeover_lab import BIN, ROOT, child, invoke, rows, trial, wait_for


def restore_source(out, previous):
    status = invoke(out / "source-after.jsonl", BIN, "ime-restore", previous["current"],
                    *("enabled" if previous[key] else "disabled" for key in ("parentEnabled", "paletteEnabled")))
    if status:
        raise RuntimeError("input source restoration failed")


def capture_during_ime(out, pid, command):
    def call(name, *args):
        return invoke(out / f"{name}.jsonl", BIN, *args)

    if call("source-before", "ime-state"):
        raise RuntimeError("cannot read input source")
    previous = rows(out / "source-before.jsonl")[-1]
    gate = out / "capture-go"
    result = {}
    status = -1
    try:
        with child(out / "capture.jsonl", *command, gate) as capture:
            wait_for(out / "capture.jsonl", lambda r: r["kind"] == "overlap-ready")
            if call("source-select", "ime-select", pid) or call("compose", "ime-key", pid, "compose"):
                raise RuntimeError("IME setup refused")
            marked = wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and r["kind"] == "input"
                              and r["inputType"] == "insertCompositionText" and r["human"] == "か")
            gate.touch()
            status = capture.wait(timeout=20)
            result["confirmStatus"] = call("confirm", "ime-key", pid, "confirm")
            if not result["confirmStatus"]:
                wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and r["kind"] == "compositionend")
            confirm = next((r["t"] for r in rows(out / "confirm.jsonl") if r["kind"] == "ime-key"), 0)
            a = [r for r in rows(out / "page.jsonl") if r["role"] == "A"]
            ending = [r for r in a if r["kind"] == "compositionend"]
            during = [r for r in a if r["seq"] >= marked["seq"] and r["received"] < confirm]
            result["aIntact"] = bool(not result["confirmStatus"] and confirm and during and len(ending) == 1
                                     and ending[0]["compositionData"] == "か" and ending[0]["received"] >= confirm
                                     and all(r["focused"] and r["active"] == "human" and r["human"] == "か"
                                             and r["kind"] not in ("blur", "focusout", "compositionend") for r in during))
    except (RuntimeError, subprocess.SubprocessError) as error:
        result["error"] = str(error)
    finally:
        restore_source(out, previous)
    return status, result


def measure(out, pid, display, fraction, cover, seconds, count=1, ime=False):
    log = out / "capture.jsonl"
    command = (BIN, "overlap", pid, str(display), str(fraction), cover, str(seconds), str(count))
    status, result = capture_during_ime(out, pid, command) if ime else (invoke(log, *command, timeout=25), {})
    records = rows(log)
    layouts = [r for r in records if r["kind"] == "overlap-layout"]
    passed = status == 0 and len(layouts) == count
    for layout in layouts or [{}]:
        press = next((r for r in records if r["kind"] == "overlap-press" and r.get("wid") == layout.get("wid")), {})
        frames = [r for r in records if r["kind"] == "fresh-capture" and r.get("wid") == layout.get("wid")]
        clocks = {r["clock"] for r in frames}
        before = {r["marker"] for r in frames if r["t"] < press.get("t", 0)}
        after = {r["marker"] for r in frames if r["t"] > press.get("t", 0)}
        span = (frames[-1]["t"] - frames[0]["t"]) / 1e9 if frames else 0
        changed = bool(before and after and before.isdisjoint(after))
        passed = passed and (span >= 10 and len(clocks) == len(frames) and changed
                             and layout.get("covered") and layout.get("focus") and press.get("status") == 0)
        print(out.name, status, {k: layout.get(k) for k in
              ("wid", "virtualFraction", "spacesBefore", "spacesAfter", "covered", "focus", "mainWidth")},
              f"frames={len(frames)} clockHashes={len(clocks)} markerChanged={bool(before and after and before.isdisjoint(after))}",
              f"span={(frames[-1]['t'] - frames[0]['t']) / 1e9:.2f}s" if frames else "", flush=True)
    states = [r for r in records if r["kind"] == "overlap-state"]
    passed = passed and bool(states) and all(r["aFocused"] and
             all(r[k] == states[0][k] for k in ("front", "x", "y", "allZ", "frames", "spaces")) for r in states)
    if ime:
        result.update(capturePassed=passed, samples=len(states), passed=passed and result.get("aIntact", False))
        (out / "result.json").write_text(json.dumps(result) + "\n")
        print(out.name, result, flush=True)
        return result["passed"]
    return passed


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--isolated-synthetic-vm", action="store_true", required=True)
    parser.add_argument("--multiple", action="store_true")
    parser.add_argument("--edge-overlay", action="store_true")
    parser.add_argument("--ime", action="store_true")
    args = parser.parse_args()
    if args.ime and (not args.multiple or args.edge_overlay):
        parser.error("--ime requires --multiple without --edge-overlay")
    args.out.mkdir()
    display_log = args.out / "display.jsonl"
    with child(display_log, ROOT / ".work/takeover-display", "--persistent"):
        display = wait_for(display_log, lambda r: r["kind"] == "virtual")["did"]
        if args.edge_overlay:
            for repetition in range(1, 4):
                passed = trial(args.out / f"edge-{repetition}",
                               lambda out, pid: measure(out, pid, display, 590 / 630, "overlay", 11),
                               False, enhanced=True, cover=True)
                if not passed:
                    break
            return
        if args.multiple:
            previous = None
            try:
                if args.ime:
                    log = args.out / "source-before.jsonl"
                    if invoke(log, BIN, "ime-state"):
                        raise RuntimeError("cannot read input source")
                    previous = rows(log)[-1]
                    source = ROOT.parent / "ai-workspace/.work/input-source"
                    if invoke(args.out / "source-warmup.jsonl", source, "japanese"):
                        raise RuntimeError("IME warmup refused")
                    time.sleep(1)
                for repetition in range(1, 4):
                    passed = trial(args.out / f"three-{repetition}",
                                   lambda out, pid: measure(out, pid, display, 1 / 630, "covered", 11, 3, args.ime),
                                   False, enhanced=True, cover=True, extra_windows=2)
                    if not passed:
                        break
            finally:
                if previous:
                    restore_source(args.out, previous)
            return
        for name, fraction, cover, seconds in (
            ("quarter", .25, "exposed", 0), ("sixteenth", .0625, "exposed", 0),
            ("one-pixel", 1 / 630, "exposed", 0), ("zero", 0, "exposed", 0),
            ("thin-timed", 1 / 630, "exposed", 11),
            ("covered-timed", 1 / 630, "covered", 11),
            ("covered-zero", 0, "covered", 11),
            ("covered-quarter", .25, "covered", 11),
        ):
            try:
                trial(args.out / name,
                      lambda out, pid: measure(out, pid, display, fraction, cover, seconds),
                      False, enhanced=True, cover=True)
            except RuntimeError as error:
                print(name, error, flush=True)


if __name__ == "__main__":
    main()
