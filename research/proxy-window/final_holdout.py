import argparse
from contextlib import nullcontext
import json
from pathlib import Path
import subprocess
import time

from heldout import CLIENT, ROOT, concurrent, lab, opened, wid


def operate(out, proxy, events):
    code = lab.wait_for(events, lambda row: row["kind"] == "reservation-ready")["code"]
    target = ("AXButton", "Confirm reservation " + code)
    statuses = {}
    for name, mode, args in (
        ("before", "find", target),
        ("set", "set", ("AXTextField", "Reservation alias", "Blue comet")),
        ("preview", "press", ("AXButton", "Preview reservation")),
        ("confirm", "hit", target),
    ):
        try:
            statuses[name] = lab.invoke(out / f"{name}.log", CLIENT, mode, proxy, *args, timeout=2)
        except subprocess.TimeoutExpired:
            statuses[name] = None
        if name == "preview":
            time.sleep(.25)
    time.sleep(.15)
    rows = [row for row in lab.rows(events) if row.get("code") == code]
    return dict(client=statuses, dom=any(r.get("dom") is True for r in rows),
                model=any(r.get("model") is True for r in rows),
                previewed=any(r["kind"] == "reservation-preview" for r in rows),
                confirmed=any(r["kind"] == "reservation-confirmed" for r in rows))


def evaluate(root, app):
    original = lab.HTML
    fixture = original + b"\n<script>\n" + (ROOT / "final-holdout.js").read_bytes() + b"\n</script>\n"
    lab.HTML = fixture
    origin = root / "safari-origin"
    if app == "safari":
        origin.mkdir()
    try:
        with (lab.pages(origin) if app == "safari" else nullcontext()) as url:
            with (opened("Safari", f"{url}?role=B") if url else nullcontext()) as safari:
                if safari:
                    origin_window = wid(safari, "Parachute Takeover B")
                    lab.invoke(origin / "enable.log", CLIENT, "enable", safari)
                    time.sleep(2.1)
                    lab.HTML = original

                def measure(out, pid):
                    window = origin_window if safari else str(lab.rows(out / "identify.jsonl")[-1]["b"])
                    events = (origin if safari else out) / "page.jsonl"
                    return concurrent(out, pid, window, events, operate)

                return lab.trial(root / app, measure, force=False, enhanced=not safari)
    finally:
        lab.HTML = original


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--reps", type=int, default=3)
    args = parser.parse_args()
    args.out.mkdir()
    for app in ("chrome", "safari"):
        for rep in range(1, args.reps + 1):
            root = args.out / f"{app}-{rep}"
            root.mkdir()
            try:
                result = evaluate(root, app)
            except (RuntimeError, TimeoutError, subprocess.SubprocessError) as error:
                result = {"error": str(error)}
            (root / "result.json").write_text(json.dumps(result) + "\n")
            print(root.name, json.dumps(result), flush=True)
