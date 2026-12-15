import argparse
from pathlib import Path

from takeover_lab import BIN, ROOT, child, invoke, rows, trial, wait_for


def measure(out, pid, display, fraction, cover, seconds, count=1):
    log = out / "capture.jsonl"
    status = invoke(log, BIN, "overlap", pid, str(display), str(fraction), cover, str(seconds), str(count), timeout=25)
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
    return passed and bool(states) and all(r["aFocused"] and
            [r[k] for k in ("front", "x", "y", "z")] == [states[0][k] for k in ("front", "x", "y", "z")] for r in states)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--isolated-synthetic-vm", action="store_true", required=True)
    parser.add_argument("--multiple", action="store_true")
    parser.add_argument("--edge-overlay", action="store_true")
    args = parser.parse_args()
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
            for repetition in range(1, 4):
                passed = trial(args.out / f"three-{repetition}",
                               lambda out, pid: measure(out, pid, display, 1 / 630, "covered", 11, 3),
                               False, enhanced=True, cover=True, extra_windows=2)
                if not passed:
                    break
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
