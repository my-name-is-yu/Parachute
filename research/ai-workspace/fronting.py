import argparse
import base64
from contextlib import ExitStack, contextmanager
import json
import os
from pathlib import Path
import signal
import subprocess as sp
import time

from apps import CHROME, child, chrome, cmd, find, focus, now, on_display, page, place, post, retry, rows, state, textedit, wait
from trial import drive


@contextmanager
def stock(out, app):
    if app=="Preview":
        document = out / "ParachutePreview.png"
        document.write_bytes(base64.b64decode(
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jMioAAAAASUVORK5CYII="))
    else:
        document = out / "ParachuteScript.applescript"
        document.write_text("-- Synthetic document; never executed.\n")
    def pids():
        return {int(x) for x in sp.run(["pgrep", "-x", app], capture_output=True, text=True).stdout.split()}
    old = pids()
    sp.run(["open", "-n", "-g", "-a", app, str(document.resolve())], check=True)
    started = retry(lambda: pids() - old)
    if len(started) != 1:
        raise RuntimeError(f"{app} PID ambiguous")
    pid = started.pop()
    try:
        yield find(pid, document.stem)
    finally:
        if pid in pids():
            os.kill(pid, signal.SIGTERM)


def trial(out, display, variant):
    with ExitStack() as stack:
        timer = variant in ("plain", "order", "activate", "ignore", "cooperate")
        fixture = timer or variant.startswith("fixture")
        if fixture:
            args = (["activate" if variant=="cooperate" else variant] if timer else
                    ["ignore-routed"] if variant=="fixture-ignore-routed" else [])
            p = stack.enter_context(child(out/"agent.jsonl", "fixture", "agent", display["did"], *args))
            raw = wait(out/"agent.jsonl", "ready", p)
            b = find(raw["pid"], "Parachute Workspace Agent Fixture")
        elif variant in ("preview","script-editor"):
            b = place(stack.enter_context(stock(out,"Preview" if variant=="preview" else "Script Editor")), display)
        elif variant.startswith("textedit"):
            b = place(stack.enter_context(textedit(out)), display)
        else:
            url = stack.enter_context(page(out))
            quiet = {"chrome-silent":"--silent-launch", "chrome-no-startup":"--no-startup-window"}
            b, _ = chrome(stack, out, "B", url, quiet.get(variant))
            b = place(b, display)
        p = stack.enter_context(child(out/"human.jsonl", "fixture", "human", 0,
                      *([f"yield:{b['pid']}"] if variant=="cooperate" else [])))
        a = wait(out/"human.jsonl", "ready", p)
        pre = state(b["pid"])
        if pre["front"] != a["pid"]:
            raise RuntimeError("B probe must begin with A frontmost")
        policy = 3 if variant=="chrome-notify" else 2 if variant.endswith("-preassert") else 0
        watch = stack.enter_context(child(out/"focus.jsonl", "windows", "watch", a["pid"], b["pid"], a["wid"], policy))
        wait(out/"focus.jsonl", "ready", watch)
        start = now()
        with (out/"human-post.log").open("w") as f:
            writer = sp.Popen(drive(0, "human", a, a), stdout=f, stderr=f)
            try:
                time.sleep(.45)
                probe = None
                if variant in ("chrome-agent","chrome-background","chrome-make"):
                    r = cmd("windows", variant, b["pid"], b["wid"])
                    probe = {"status":r.returncode, "observation":r.stdout.strip()}
                if variant=="chrome-ipc":
                    t = now()
                    r = sp.run([CHROME, f"--user-data-dir={(out/'profile-B').resolve()}",
                                "--new-window",url+"/B"], capture_output=True, timeout=5)
                    posted = {"op":"ipc", "status":r.returncode, "t":t}
                else:
                    posted = None if timer or variant=="chrome-make" else post(4, "new", b, a)
                ordered=None
                if variant.endswith(("-key-order","-move-order")):
                    old={w["wid"] for w in pre["windows"]}
                    new=retry(lambda:[w for w in state(b["pid"])["windows"]
                                      if w["wid"] not in old and w["title"]])
                    if len(new)!=1:
                        raise RuntimeError("new window is ambiguous")
                    target=new[0]
                    if variant.endswith("-move-order") and not on_display(target,display):
                        target=place(target,display)
                    if on_display(target,display):
                        ordered=post(7,"key-order",target,a)
            finally:
                writer.wait(timeout=8)
        state_b = state(b["pid"])
        old = {w["wid"] for w in pre["windows"]}
        events = rows(out/"human.jsonl")
        typing = [e for e in events if e["kind"] == "text"]
        return {"pidA":a["pid"], "pidB":b["pid"], "start":start, "posted":posted,"ordered":ordered,"probe":probe,
                "endFront":state_b["front"],
                "windows":[w | {"onDisplay":on_display(w,display)} for w in state_b["windows"] if w["wid"] not in old],
                "agent":[e for e in rows(out/"agent.jsonl") if e["kind"] in ("new-start","new")],
                "received":len(typing), "exact":len(typing)==48 and all(e["prefix"] for e in typing),
                "resign":[e["t"] for e in events if e["kind"]=="NSWindowDidResignKeyNotification" and e["t"]>=start],
                "frontB":[e for e in rows(out/"focus.jsonl") if e.get("pid")==b["pid"]]}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("out", type=Path)
    p.add_argument("variants", nargs="+", choices=("plain","order","activate","ignore","cooperate","fixture","textedit",
                   "preview","script-editor","chrome","chrome-preassert","textedit-preassert",
                   "fixture-key-order","textedit-key-order","textedit-move-order","fixture-ignore-routed",
                   "chrome-ipc","chrome-make","chrome-silent","chrome-no-startup",
                   "chrome-agent","chrome-background","chrome-notify"))
    p.add_argument("--isolated-synthetic-vm", required=True, action="store_true")
    args = p.parse_args()
    args.out.mkdir()
    for v in args.variants:
        series = args.out/v
        series.mkdir()
        with child(series/"display.jsonl", "display", 200) as proc:
            display = wait(series/"display.jsonl", "virtual", proc)
            for i in range(1,4):
                out = series/str(i)
                out.mkdir()
                try:
                    r = trial(out,display,v)
                except (RuntimeError,sp.SubprocessError) as e:
                    r = {"error":str(e)}
                (out/"result.json").write_text(json.dumps(r)+"\n")
                print(v,i,{k:r[k] for k in ("error","received","exact","resign","frontB","windows","agent") if k in r},flush=True)


if __name__ == "__main__":
    main()
