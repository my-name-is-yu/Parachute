import argparse
from contextlib import ExitStack
import json
import os
from pathlib import Path
import signal
import subprocess as sp
import time
from unittest.mock import patch

from apps import child, chrome, cmd, find, focus, input_source, now, page, pids, place, post, retry, rows, state, text_state, wait
from poc import all_state, dispatch
from trial import drive


def route(out):
    log = out / "fixture.jsonl"
    with child(log, "fixture", "human", 0, "key-routing") as proc:
        a = wait(log, "ready", proc)
        b = wait(log, "route-ready", proc)
        retry(lambda: state(a["pid"])["front"] == a["pid"])
        time.sleep(.5)
        statuses = []
        for mode in range(4):
            r = cmd("drive", mode, "route-probe", a["pid"], b["wid"], a["pid"], "Parachute Route B", 20, 20)
            time.sleep(.15)
            statuses.append({"mode": mode, "status": r.returncode,
                             "key": [e for e in rows(log) if e["kind"] == "route-key"]})
        events = rows(log)
        return {"a": a["wid"], "b": b["wid"], "keyAtStart": b["key"], "posts": statuses,
                "dispatch": [e for e in events if e["kind"] == "dispatch" and e["type"] == 10],
                "aResign": any(e["kind"] == "NSWindowDidResignKeyNotification" for e in events)}


def stale(out):
    with page(out) as url, ExitStack() as stack:
        proc = stack.enter_context(child(out / "display.jsonl", "display", "--persistent"))
        display = wait(out / "display.jsonl", "virtual", proc)
        b, ready = chrome(stack, out, "B", url)
        b = place(b, display)
        log = out / "human.jsonl"
        human = stack.enter_context(child(log, "fixture", "human", 0))
        wait(log, "NSWindowDidBecomeKeyNotification", human)
        a = find(human.pid, "Parachute Workspace Human Fixture")
        x = b["box"]["X"] - display["x"] + 60
        y = b["box"]["Y"] - display["y"] + ready["inset"] + 90
        payload = {"op": "click", "wid": b["wid"], "x": x, "y": y}
        positive = dispatch(payload, b["pid"], display, out)
        retry(lambda: any(e["kind"] == "stroke" for e in rows(out / "B.jsonl")))
        before = state(a["pid"])
        start = now()
        calls = []
        real_run = sp.run

        def close_then_run(argv, *args, **kwargs):
            if Path(argv[0]).name == "drive" and not calls:
                cmd("windows", "close-probe", b["pid"], b["title"]).check_returncode()
                for _ in range(60):
                    if not any(w["wid"] == b["wid"] for w in all_state(os.getpid())["windows"]):
                        break
                    time.sleep(.1)
                else:
                    raise RuntimeError("closed Chrome window still enumerated")
                calls.append("closed after Python target selection, before native posting")
            return real_run(argv, *args, **kwargs)

        with (out / "writer.log").open("w") as f:
            writer = sp.Popen(drive(0, "human", a, a), stdout=f, stderr=f)
            try:
                time.sleep(.4)
                with patch("poc.sp.run", side_effect=close_then_run):
                    race = dispatch(payload, b["pid"], display, out)
                try:
                    dispatch(payload, b["pid"], display, out)
                except ValueError as e:
                    rejected = str(e)
                else:
                    rejected = ""
            finally:
                writer.wait(timeout=8)
        events = rows(log)
        after = state(a["pid"])
        text = [e for e in events if e["kind"] == "text"]
        before_geometry = [w for w in before["windows"] if w["wid"] == a["wid"]]
        after_geometry = [w for w in after["windows"] if w["wid"] == a["wid"]]
        changes = [k for k in ("front", "focus", "pointer") if before[k] != after[k]]
        if len(before_geometry) != 1 or before_geometry != after_geometry:
            changes.append("A window")
        if any(e["kind"] in ("NSWindowDidMoveNotification", "NSWindowDidResizeNotification")
               and e["t"] >= start for e in events):
            changes.append("layout event")
        return {"positive": positive, "race": race, "injected": calls, "preclosed": rejected,
                "aExact": len(text) == 48 and all(e["prefix"] for e in text),
                "aMouse": [e["type"] for e in events if e["kind"] == "dispatch" and e["type"] in (1, 2, 5, 6)],
                "aResign": any(e["kind"] == "NSWindowDidResignKeyNotification" for e in events),
                "aChanges": changes}


def shared_file(out):
    document = (out / "ParachuteShared.txt").resolve()
    document.write_text("original synthetic\n")
    started = set()
    try:
        for _ in range(2):
            before = pids()
            sp.run(["open", "-n", "-g", "-a", "TextEdit", str(document)], check=True)
            new = retry(lambda: pids() - before)
            started.update(new)
            if len(new) != 1:
                raise RuntimeError("TextEdit PID ambiguous")
            w = find(next(iter(new)), document.name)
            if len(started) == 1:
                a = w
            else:
                b = w
        lengths = [text_state(w).get("length") for w in (a, b)]
        expected = "workspace edit"
        focus(b)
        for op, value in (("combo", "cmd+a"), ("unicode", expected.strip()), ("combo", "cmd+s")):
            cmd("drive", 0, op, b["pid"], b["wid"], b["pid"], b["title"], 0, 0, value).check_returncode()
            time.sleep(.15)
        written = retry(lambda: document.read_text() == expected)
        focus(a)
        time.sleep(.7)
        after = [text_state(w).get("length") for w in (a, b)]
        return {"openedSameFile": all(n == len("original synthetic\n") for n in lengths),
                "distinct": a["pid"] != b["pid"], "initialLengths": lengths, "afterBSave": after,
                "bWroteFile": written, "newDiskLength": len(document.read_text())}
    finally:
        for pid in started & pids():
            os.kill(pid, signal.SIGTERM)
        retry(lambda: not (started & pids()))


def search_page():
    from apps import HTML

    return HTML.replace(b"<input autofocus>", b"""<form onsubmit="event.preventDefault();log('search')">
<input autofocus><button type=submit>Search synthetic</button></form>""")


def ax(out):
    with patch("apps.HTML", search_page()), page(out) as url, ExitStack() as stack:
        b, _ = chrome(stack, out, "B", url)
        human = stack.enter_context(child(out / "human.jsonl", "fixture", "human", 0))
        a = wait(out / "human.jsonl", "ready", human)
        wait(out / "human.jsonl", "NSWindowDidBecomeKeyNotification", human)
        r = cmd("windows", "ax-probe", b["pid"], b["title"])
        r.check_returncode()
        inventory = json.loads(r.stdout)
        if any(e.get("press") == 0 for e in inventory):
            retry(lambda: any(e["kind"] == "search" for e in rows(out / "B.jsonl")))
        return {"inventory": inventory, "domSearch": any(e["kind"] == "search" for e in rows(out / "B.jsonl")),
                "aFront": state(a["pid"])["front"] == a["pid"],
                "aResign": any(e["kind"] == "NSWindowDidResignKeyNotification" for e in rows(out / "human.jsonl"))}


def ime_return(out):
    with patch("apps.HTML", search_page()), page(out) as url, ExitStack() as stack:
        proc = stack.enter_context(child(out / "display.jsonl", "display", "--persistent"))
        display = wait(out / "display.jsonl", "virtual", proc)
        b, ready = chrome(stack, out, "B", url)
        b = place(b, display)
        a, _ = chrome(stack, out, "A", url)
        focus(a)
        original = input_source("state")
        try:
            input_source("japanese")
            time.sleep(.75)
            started = post(0, "compose", a, a)
            retry(lambda: any(e["kind"] == "compositionupdate" and e["japanese"] for e in rows(out / "A.jsonl")))
            s = state(a["pid"])
            n = len(rows(out / "A.jsonl"))
            field = post(4, "field", b, a, 100, ready["inset"] + 175)
            returned = post(4, "return", b, a)
            time.sleep(.3)
            during = rows(out / "A.jsonl")[n:]
            after = state(a["pid"])
            own_return = post(0, "return", a, a)
            retry(lambda: any(e["kind"] == "compositionend" for e in rows(out / "A.jsonl")))
            return {"aIntact": not any(e["kind"] in ("compositionend", "blur") for e in during),
                    "aConfirmed": any(e["kind"] == "compositionend" and e["japanese"] for e in rows(out / "A.jsonl")),
                    "aChanges": [k for k in ("front", "focus", "pointer", "windows") if after[k] != s[k]],
                    "bSearch": any(e["kind"] == "search" for e in rows(out / "B.jsonl")),
                    "posts": [started, field, returned, own_return]}
        finally:
            input_source("restore", original["current"], int(original["parent"]), int(original["palette"]))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    probes = {"route": route, "stale": stale, "shared-file": shared_file, "ax": ax, "ime-return": ime_return}
    parser.add_argument("variants", nargs="+", choices=probes)
    parser.add_argument("--isolated-synthetic-vm", action="store_true", required=True)
    args = parser.parse_args()
    args.out.mkdir()
    for variant in args.variants:
        for i in range(1, 4):
            out = args.out / variant / str(i)
            out.mkdir(parents=True)
            try:
                result = probes[variant](out)
            except (ValueError, RuntimeError, OSError, sp.SubprocessError) as e:
                result = {"error": str(e)}
            (out / "result.json").write_text(json.dumps(result) + "\n")
            print(variant, i, {k: v for k, v in result.items() if k not in ("dispatch", "posts")}, flush=True)


if __name__ == "__main__":
    main()
