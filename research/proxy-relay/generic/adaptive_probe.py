import argparse
from contextlib import ExitStack
from functools import partial
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import threading
import time

from video_probe import BIN, Handler, NATIVE, approved_trials, command, geometry, lab, now, rows, wait_for, windows


def sample_event(records, kind, **fields):
    return next((r for r in records if r["kind"] == kind and all(r.get(k) == v for k,v in fields.items())), {})


def run_trials(out, server, display, a, b, pid, host, host_log, page, viewport, reps, _stack, stock):
    assert host["display"] == display["id"], host
    modes = [(mode, rep) for mode in ("idle", "typing", "ime", "drag") for rep in range(1, reps+1)]
    modes += [("stop", rep) for rep in range(1, reps+1)]
    for generation, (mode, rep) in enumerate(modes, 1):
        trial = out / f"{mode}-{rep}"
        trial.mkdir()
        server.generation = generation
        wait_for(lambda: {r["role"] for r in rows(page) if r["kind"] == "canvas-reset" and
                          r["generation"] == generation} == {"A","B"}, "both Canvas resets")
        wait_for(lambda: sample_event(rows(page), "draft-reset", generation=generation), "draft reset")
        layout = geometry(windows(), a, b)
        assert layout["samePID"] and layout["visibleB"] and layout["covered"] == 0, layout
        rect = viewport("A",layout["frames"][a])
        if not stock:
            command(NATIVE, "focus", str(rect[0]+72), str(rect[1]+27))
            if mode == "typing":
                state = json.loads(command(lab.BIN,"ime-state"))
                command(lab.BIN, "ime-restore", "com.apple.keylayout.ABC",
                        *("enabled" if state[k] else "disabled" for k in ("parentEnabled","paletteEnabled")))
            if mode == "ime":
                command(lab.BIN, "ime-select", str(pid))
        with ExitStack() as stack:
            watch, proxy, agent, human, preview = (trial / (name+".jsonl")
                for name in ("watch","proxy","agent","human","preview"))
            watch_duration = ("140",) if stock else ()
            stack.enter_context(lab.child(watch, BIN, "watch", str(pid), str(host["pid"]),
                                          "Parachute Takeover A", *watch_duration))
            baseline = lab.wait_for(watch, lambda r: r["kind"] == "watch" and r["aFocused"])
            stack.enter_context(lab.child(proxy, NATIVE, "window-samples", str(host["wid"]), "140" if stock else "16",
                            trial / "proxy"))
            lab.wait_for(proxy, lambda r: r["kind"] == "screenshot" and "colors" in r and
                         max(r["colors"][4:]) < 8)
            stack.enter_context(lab.child(preview, NATIVE, "preview-samples", trial))
            shown = trial / "preview"
            start = now()
            stop = None

            def mark_stop():
                nonlocal stop
                stop = now()
                (trial / "stop.json").write_text(json.dumps({"t":stop})+"\n")

            if stock:
                print(f"{trial}: start {mode} trial in stock Skydive. Touch 'preview' to show, remove to hide."
                      " For stop trials touch 'stop' when requesting cancel. Touch 'done' after observing the outcome.",
                      flush=True)

                def operator_done():
                    if stop is None and (trial / "stop").exists():
                        mark_stop()
                    return (trial / "done").exists()

                wait_for(operator_done, "stock operator done", 120)
                status = None
            else:
                worker = None
                if mode in ("typing","ime","drag"):
                    worker = stack.enter_context(lab.child(human, NATIVE, "human-work", mode, *map(str,rect)))
                    kind, fields = (("pointer",dict(type="pointerdown",buttons=1)) if mode == "drag" else
                                    ("human",dict(composing=mode == "ime")))
                    wait_for(lambda: sample_event([r for r in rows(page) if r["t"] >= start],
                                                 kind, role="A", **fields), f"A {mode} begins", 4)
                sender = stack.enter_context(lab.child(agent, NATIVE, "adaptive", str(host["pid"]), str(host["wid"]),
                             *map(str,host["frame"]), trial, str(int(mode=="stop"))))
                wait_for(lambda: sample_event(rows(agent),"request",phase="first"), "first request")
                shown.touch()
                opened = wait_for(lambda: sample_event(rows(preview),"preview",visible=True), "preview opened", 3)
                if mode == "stop":
                    wait_for(lambda: sample_event(rows(agent),"queued"), "second request queued")
                    mark_stop()
                    (trial / "stop").touch()
                wait_for(lambda: sample_event(rows(agent),"decision"), "pixel decision", 12)
                if generation == 1:
                    command("/usr/sbin/screencapture", "-x", "-o", "-l", str(opened["wid"]), trial / "preview-open.png")
                shown.unlink()
                wait_for(lambda: sample_event(rows(preview),"preview",visible=False), "preview closed", 3)
                if mode == "stop":
                    shown.touch()
                    wait_for(lambda: sum(r.get("visible") is True for r in rows(preview)) == 2, "preview reopened", 3)
                    shown.unlink()
                    wait_for(lambda: sum(r.get("visible") is False for r in rows(preview)) == 2, "preview reclosed", 3)
                status = sender.wait(timeout=12)
                if worker:
                    worker.wait(timeout=6)
                time.sleep(.48)
            end = now()
        samples = [r for r in rows(watch) if r["kind"]=="watch" and start <= r["t"] <= end]
        events = [r for r in rows(page) if start <= r["t"] <= end]
        relay = [r for r in rows(host_log) if start <= r["t"] <= end]
        arrivals = [r for r in relay if r["kind"]=="surface-input" and r["type"]==1]
        readback = [r for r in rows(proxy) if r.get("colors") and start <= r["t"] <= end]
        def first_color(i):
            return next((r for r in readback if r["colors"][i] > 8), {})
        tracks = rows(agent)
        seen = sample_event(tracks,"agent-image",target=True)
        decision = sample_event(tracks,"decision")
        target = sample_event(events,"adaptive-target")
        hit = sample_event(events,"adaptive-arrival")
        downs = [r for r in events if r["role"]=="B" and r.get("type")=="pointerdown"]
        delivery = downs[1] if len(downs)>1 else {}
        ink = sample_event(events,"adaptive-ink")
        activity = [r for r in events if r["role"]=="A" and (r["kind"]=="human" or
                    (r["kind"]=="pointer" and r.get("type")=="pointermove" and r.get("buttons")==1))]
        def watched(r):
            return [w for w in r["z"] if w[0] in (a,b,host["wid"])]
        result = dict(status=status, mode=mode, start=start,end=end, target=target,
                      targetRaf=sample_event(events,"adaptive-target-raf"), proxyTarget=first_color(4),
                      agentTarget=seen, decision=decision, nextRequest=sample_event(tracks,"request",phase="second"),
                      proxyArrival=arrivals[1] if len(arrivals)>1 else {}, delivery=delivery,
                      hit=hit, ink=ink, proxyInk=first_color(5),
                      preview=rows(preview), captureSamples=len(readback), watchSamples=len(samples),
                      nativeFrames=sum(r["kind"]=="video-frame" and r.get("queued",False) for r in relay),
                      frontChanged=any(r["front"]!=baseline["front"] for r in samples),
                      geometryOrOrderChanged=any(watched(r)!=watched(baseline) for r in samples),
                      aFocusLost=any(not r["aFocused"] for r in samples),
                      aActivity=[r["t"] for r in activity], aCommits=[r for r in events if r["kind"]=="compositionend"],
                      aDraftBlurs=[r for r in events if r["role"]=="A" and r["kind"]=="blur" and r.get("draft")],
                      bKeys=sum(r["kind"]=="unexpected-key" for r in events),
                      receiverDowns=len(arrivals), bDowns=len(downs),
                      discarded=sample_event(tracks,"discarded"))
        if stop is not None:
            result.update(stop=stop, postsAfterStop=[r for r in tracks if r["kind"]=="post" and r["t"] >= stop],
                          proxyDownsAfterStop=[r for r in arrivals if r["t"] >= stop],
                          bPointerAfterStop=[r for r in events if r["role"]=="B" and r["kind"]=="pointer" and r["t"]>=stop])
        (trial / "result.json").write_text(json.dumps(result,indent=2)+"\n")
        if mode == "ime" and not stock:
            command(lab.BIN, "ime-key", str(pid), "confirm")
        print(json.dumps(dict(trial=trial.name,status=status,hit=hit.get("hit"),visible=bool(result["proxyInk"]),
                              canceled=bool(result["discarded"]))),flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out",type=Path)
    parser.add_argument("--reps",type=int,default=3)
    parser.add_argument("--stock",action="store_true")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir()
    with ExitStack() as stack, ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        server.lock = threading.Lock()
        threading.Thread(target=server.serve_forever,daemon=True).start()
        stack.callback(server.shutdown)
        log = out / "display.log"
        stack.enter_context(lab.child(log,BIN,"hold-display"))
        ready = lab.wait_for(log,lambda r: r["kind"]=="display-ready")
        display = next(s for s in ready["screens"] if s["id"]==ready["display"])
        approved_trials(out,"ws-virtual",lab.CHROME,f"http://127.0.0.1:{server.server_port}/",display,server,
                        args.reps,workload=partial(run_trials,stock=args.stock),manual_human=args.stock)


if __name__ == "__main__":
    main()
