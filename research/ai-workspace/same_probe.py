import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import shutil
import subprocess as sp
import time
from unittest.mock import patch

from apps import CHROME, HTML, child, cmd, find, input_command, input_source, page, place, post, retry, rows, state, wait


PAGE = HTML.replace(b"<input autofocus>", b"""<form onsubmit="event.preventDefault();log('submit')">
<input autofocus aria-label="Synthetic draft"><button type=submit>Search synthetic</button>
<a href="#synthetic" style="position:absolute;left:460px;top:172px"
 onclick="log('link')">Synthetic link</a></form>""").replace(
    b"log('ready'", b"""canvas.oncontextmenu=e=>{e.preventDefault();log('right')};
input.addEventListener('blur',()=>log('field-blur'));
input.addEventListener('input',()=>log('model',{token:input.value==='synthetic AX'}));
log('ready'""")

MOUSE = (("cg", 1, "plain"), ("sky", 2, "plain"), ("raw", 3, "plain"),
         *((v, 3, v) for v in ("move", "hover", "tablet", "hid-source", "session-source")))


def chrome_trial(out, action):
    with patch("apps.HTML", PAGE), page(out) as url, ExitStack() as stack:
        screen = stack.enter_context(child(out / "display.jsonl", "display", "--persistent"))
        display = wait(out / "display.jsonl", "virtual", screen)
        base = [CHROME, f"--user-data-dir={(out / 'profile').resolve()}", "--no-first-run",
                "--no-default-browser-check", "--disable-background-networking", "--window-size=740,570"]
        if action[0] == "ax":
            base.append("--force-renderer-accessibility")
        proc = stack.enter_context(child(out / "chrome.log", *base, url + "/B"))
        ready = wait(out / "B.jsonl", "ready", proc)
        b = place(find(proc.pid, "Parachute Lab B"), display)
        sp.run([*base, "--new-window", url + "/A"], capture_output=True, check=True, timeout=8)
        wait(out / "A.jsonl", "ready", proc)
        a = find(proc.pid, "Parachute Lab A")
        retry(lambda: state(proc.pid)["focus"].startswith("Parachute Lab A"))
        original = input_source("state")
        try:
            selected = input_source("japanese")
            time.sleep(.65)
            compose = post(0, "compose", a, a)
            try:
                retry(lambda: any(e["kind"] == "compositionupdate" and e["japanese"] for e in rows(out / "A.jsonl")))
            except RuntimeError as error:
                raise RuntimeError(f"IME setup: {selected}, {compose}") from error
            before = state(proc.pid)
            if not before["focus"].startswith("Parachute Lab A"):
                raise RuntimeError("A must be focused after composition")
            start_a, start_b = (len(rows(out / f"{w}.jsonl")) for w in "AB")
            name, mode, variant, operation = action
            if name.startswith("ax"):
                result = cmd("windows", "same-ax", proc.pid, b["title"], operation)
            else:
                x, y = (480, 180) if operation == "link" else (70, 65)
                result = sp.run(input_command(mode, "same-" + ("click" if operation == "link" else operation),
                                              b, a, x, ready["inset"] + y) + [variant],
                                capture_output=True, text=True, timeout=5)
            time.sleep(.3)
            after = state(proc.pid)
            ae, be = (rows(out / f"{w}.jsonl")[start:] for w, start in (("A", start_a), ("B", start_b)))
            if after["focus"].startswith("Parachute Lab A"):
                post(0, "return", a, a)
                time.sleep(.15)
            confirmed = any(e["kind"] == "compositionend" and e["japanese"] for e in rows(out / "A.jsonl")[len(ae)+start_a:])
            return {"pid": proc.pid, "a": a["wid"], "b": b["wid"], "status": result.returncode,
                    "diagnostic": result.stderr.strip(),
                    "observation": json.loads(result.stdout) if result.stdout else None,
                    "aEvents": ae, "bEvents": be, "aConfirmed": confirmed,
                    "changes": [k for k in ("front", "focus", "pointer", "windows") if before[k] != after[k]],
                    "aIntact": not any(e["kind"] in ("blur", "field-blur", "compositionend") for e in ae)}
        finally:
            input_source("restore", original["current"], int(original["parent"]), int(original["palette"]))


def fixture_trial(out, trial):
    log = out / "fixture.jsonl"
    panel, action = trial
    with child(log, "fixture", "human", 0, panel) as proc:
        a = wait(log, "ready", proc)
        b = wait(log, "route-ready", proc)
        retry(lambda: state(proc.pid)["front"] == proc.pid)
        time.sleep(.5)
        if action == "mouse":
            r = cmd("drive", 3, "same-drag", proc.pid, b["wid"], proc.pid, "Parachute Route B", 20, 40, "plain")
        else:
            args = ["window-focus"] if action == "focus-record" else []
            r = cmd("drive", 3, "route-probe", proc.pid, b["wid"], proc.pid, "Parachute Route B", 20, 20, *args)
        time.sleep(.3)
        return {"a": a["wid"], "b": b["wid"], "status": r.returncode,
                "observation": json.loads(r.stdout) if r.stdout else None,
                "events": [e for e in rows(log) if e["kind"] in
                           ("route-key", "route-window", "dispatch", "down", "stroke",
                            "NSWindowDidBecomeKeyNotification", "NSWindowDidResignKeyNotification")]}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("suite", choices=("mouse", "ax", "fixture", "drag-sweep", "wheel-sweep"))
    parser.add_argument("--isolated-synthetic-vm", action="store_true", required=True)
    args = parser.parse_args()
    args.out.mkdir()
    if args.suite == "fixture":
        cases = [(f"{w}-{a}", (w, a)) for w in ("key-routing", "key-routing-panel") for a in ("raw", "focus-record")]
        cases += [(f"fixture-{a}", (w, a)) for w, a in
                  (("key-routing", "mouse"), ("key-routing-direct", "raw"))]
        run = fixture_trial
    else:
        if args.suite == "drag-sweep":
            cases = [("raw-enter-tablet-drag", ("raw", 3, "enter-tablet", "drag"))]
        elif args.suite == "wheel-sweep":
            cases = [("phased-wheel", ("sky", 2, "wheel-phase", "scroll"))]
        elif args.suite == "mouse":
            cases = [(f"{n}-{op}", (n, m, v, op)) for n, m, v in MOUSE
                     for op in (("drag", "scroll", "right", "link") if n in ("cg", "sky", "raw") else ("drag",))]
        else:
            cases = [("ax-enhanced-only", ("ax-control", 0, "", "inventory"))]
            cases += [(f"ax-{op}", ("ax", 0, "", op)) for op in ("value", "selected", "replace", "insert", "submit", "reload", "cancel")]
        run = chrome_trial
    for name, case in cases:
        for i in range(1, 3 if args.suite == "wheel-sweep" else 4):
            out = args.out / name / str(i)
            out.mkdir(parents=True)
            try:
                result = run(out, case)
            except (ValueError, OSError, RuntimeError, sp.SubprocessError) as e:
                result = {"error": str(e)}
            finally:
                if args.suite in ("drag-sweep", "wheel-sweep") and (out / "profile").is_dir():
                    shutil.rmtree(out / "profile")
            (out / "result.json").write_text(json.dumps(result) + "\n")
            print(name, i, {k: v for k, v in result.items() if k not in ("events", "aEvents", "bEvents")}, flush=True)


if __name__ == "__main__":
    main()
