import argparse
from contextlib import ExitStack
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import threading

from video_probe import Handler, NATIVE, lab, rows, wait_for


def source_trace(source):
    probe = rows(source / "probe.jsonl")
    posts = sorted(
        (r for file in source.glob("*-human.jsonl") for r in rows(file)
         if r["kind"] == "human-key-post"), key=lambda r: r["t"])
    first = posts[0]["t"]
    events = [{"offset": r["t"] - first, "code": r["code"], "down": r["down"]} for r in posts]
    events += [{"offset": r["t"] - first} for r in probe if r["kind"] == "select-ime"]
    windows = []
    for trial in (r for r in probe if r["kind"] == "park-adaptive" and r["human"] == "ime"):
        phase = trial["phase"]
        dispatch = [r["t"] for r in probe if r.get("phase") == phase and r["kind"] == "dispatch"]
        ack = [r["t"] for r in probe if r.get("phase") == phase and r["kind"] == "dispatch-ack"]
        windows.append((phase, min(dispatch) - first, max(ack) - first))
    return first, sorted(events, key=lambda r: r["offset"]), windows


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("source", type=Path)
    parser.add_argument("--browser", type=Path, default=lab.CHROME)
    args = parser.parse_args()
    out = args.out.resolve()
    first, events, windows = source_trace(args.source)
    original = [r for r in rows(args.source / "page.jsonl") if r["role"] == "A"]
    out.mkdir()
    script = out / "keys.json"
    script.write_text(json.dumps(events))
    with ExitStack() as stack, ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.lock, server.generation = threading.Lock(), 0
        server.log = out / "page.jsonl"
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stack.callback(server.shutdown)
        stack.enter_context(lab.child(out / "chrome.log", args.browser, "--no-first-run",
                                      f"--user-data-dir={out / 'profile'}",
                                      f"http://127.0.0.1:{server.server_port}/?role=A&marked"))
        ready = out / "abc-ready"
        print(f"Focus A's empty draft under ABC, then touch {ready}.", flush=True)
        wait_for(ready.exists, "ABC checkpoint", 120)
        replay_log = out / "replay.jsonl"
        replay = stack.enter_context(lab.child(replay_log, NATIVE, "human-replay", script))
        wait_for(lambda: any(r["kind"] == "select-ime" for r in rows(replay_log)),
                 "IME switch cue", 120)
        print("Select Japanese Romaji/Hiragana now, without clicking the draft.", flush=True)
        if replay.wait(timeout=120):
            raise RuntimeError("HID replay failed")
        scheduled = [r for r in events if r.get("down")]
        expected = [{0:"a", 18:"1", 40:"k"}[r["code"]] for r in scheduled]
        wait_for(lambda: sum(r["kind"] == "human-key" for r in rows(server.log)) >= len(expected),
                 "A did not receive the full script")
        observed = rows(server.log)
        keys = [r for r in observed if r["kind"] == "human-key"]
        assert [r["key"] for r in keys] == expected
        assert all(r["composing"] for r in keys if r["key"] == "a")
        def typed_prefix(history):
            first_ime = next(r["t"] for r in history if r["kind"] == "compositionstart")
            return [r["value"] for r in history if r["kind"] == "human" and r["t"] < first_ime][-1]
        prefix = typed_prefix(observed)
        assert prefix == typed_prefix(original)
        trace = rows(replay_log)
        start = next(r["start"] for r in trace if r["kind"] == "replay-start")
        actual = [r for r in trace if r["kind"] == "human-key-post" and r["down"]]
        assert len(actual) == len(scheduled)
        print(json.dumps({"keyDowns": len(keys), "typedPrefixLength": len(prefix),
            "withAgentTotal":sum(r["kind"] == "compositionend" and first <= r["t"] for r in original),
            "aloneTotal":sum(r["kind"] == "compositionend" and start <= r["t"] for r in observed),
            "maxPostErrorMs": max(
            abs(r["t"]-start-s["offset"])/1e6 for r,s in zip(actual,scheduled)),
            "blurDuringReplay": sum(r["kind"] == "blur" and start <= r["t"] for r in observed)}))
        for phase, lo, hi in windows:
            counts = {}
            for label, history, anchor in (("withAgent",original,first), ("alone",observed,start)):
                counts[label] = sum(r["kind"] == "compositionend" and
                                    lo <= r["t"]-anchor <= hi for r in history)
            print(json.dumps({"phase": phase, "durationMs": (hi-lo)/1e6, **counts}), flush=True)


if __name__ == "__main__":
    main()
