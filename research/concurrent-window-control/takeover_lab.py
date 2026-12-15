import argparse
from contextlib import ExitStack, contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import shutil
import signal
import subprocess
import threading
import time

from run import ROOT, child, invoke, records, spans, wait_for

BIN = ROOT / ".work/takeover"
CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
HTML = (ROOT / "takeover-fixture.html").read_bytes()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path not in ("/trial?role=A", "/trial?role=B"):
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(HTML)

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        if self.path != "/trial/event" or not 0 < length < 2048:
            self.send_error(400)
            return
        row = json.loads(self.rfile.read(length))
        row["received"] = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
        with self.server.lock, self.server.events.open("a") as log:
            log.write(json.dumps(row) + "\n")
        self.send_response(204)
        self.end_headers()


@contextmanager
def pages(out):
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.events = out / "page.jsonl"
        server.lock = threading.Lock()
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}/trial"
        finally:
            server.shutdown()
            thread.join()


def rows(path):
    return records(path)


def trial(out, command, force, enhanced=False):
    out.mkdir()
    profile = ROOT / ".work" / f"takeover-chromium-{time.monotonic_ns()}"
    flags = ["--no-first-run", "--no-default-browser-check", "--disable-background-networking",
             f"--user-data-dir={profile}"]
    if force:
        flags += ["--force-renderer-accessibility"]
    try:
        with pages(out) as url, child(out / "chrome.log", CHROME, *flags, f"{url}?role=B") as chrome:
            wait_for(out / "page.jsonl", lambda r: r["kind"] == "ready" and r["role"] == "B")
            subprocess.run([CHROME, *flags, "--new-window", f"{url}?role=A"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5, check=True)
            wait_for(out / "page.jsonl", lambda r: r["kind"] == "ready" and r["role"] == "A")
            pid = str(chrome.pid)
            if invoke(out / "layout.jsonl", BIN, "layout", pid) != 0:
                raise RuntimeError("layout failed")
            time.sleep(0.25)
            if invoke(out / "identify.jsonl", BIN, "identify", pid) != 0:
                raise RuntimeError("identify failed; inspect AX/CG mapping")
            if enhanced:
                if invoke(out / "enable.jsonl", BIN, "enable", pid, "enhanced", timeout=7) != 0:
                    raise RuntimeError("runtime AX probe failed")
            return command(out, pid)
    finally:
        if profile.is_dir():
            shutil.rmtree(profile)


def experiment(out, pid, mode, method):
    with child(out / "watch.jsonl", BIN, "watch", pid):
        wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch")
        if mode == "enable":
            status = invoke(out / "agent.jsonl", BIN, mode, pid, method, timeout=6)
        elif mode == "inputs":
            with ExitStack() as stack:
                if method in ("tap-listen", "tap-rewrite"):
                    stack.enter_context(child(out / "tap.jsonl", BIN, "tap", pid, method))
                    wait_for(out / "tap.jsonl", lambda r: r["kind"] == "tap-ready")
                human = stack.enter_context(child(out / "human.jsonl", BIN, "human", pid))
                wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-key" and r["i"] >= 3)
                status = invoke(out / "agent.jsonl", BIN, mode, pid,
                                "key" if method.startswith("tap-") else method, timeout=5)
                human.wait(timeout=6)
        else:
            raise ValueError(mode)
        time.sleep(0.25)
    agent = rows(out / "agent.jsonl")
    page = rows(out / "page.jsonl")
    a = max((r for r in page if r["role"] == "A"), key=lambda r: r["seq"])
    b = max((r for r in page if r["role"] == "B"), key=lambda r: r["seq"])
    print(f"{out.name} status={status} web={any(r.get('web') for r in agent)} "
          f"A={a.get('human', '')} B={ {key: b.get(key) for key in ('clicks', 'scroll', 'value', 'caret', 'editable', 'model')} }",
          flush=True)
    return status


def takeover(out, pid, virtual, by_id, expect_handoff, experiment_active_move):
    with ExitStack() as stack:
        extra = []
        if virtual:
            stack.enter_context(child(out / "display.jsonl", ROOT / ".work/takeover-display"))
            display = wait_for(out / "display.jsonl", lambda r: r["kind"] == "virtual")
            extra = [str(display["did"])]
            if experiment_active_move:
                extra.append("--experiment-active-move")
            time.sleep(0.5)
            if invoke(out / "virtual-layout.jsonl", BIN, "layout", pid) != 0:
                raise RuntimeError("layout with virtual display failed")
        if invoke(out / "preflight.jsonl", BIN, "identify", pid) != 0:
            raise RuntimeError("takeover preflight failed")
        identity = rows(out / "preflight.jsonl")[-1]
        target = str(identity["b"]) if by_id else "Parachute Takeover B"
        stack.enter_context(child(out / "watch.jsonl", BIN, "watch", pid))
        wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch")
        human = stack.enter_context(child(out / "human.jsonl", BIN, "human", pid))
        wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-key" and r["i"] >= 3)
        try:
            status = invoke(out / "agent.jsonl", BIN, "takeover", pid, target, *extra, timeout=6)
            human_status = human.wait(timeout=6)
            time.sleep(0.2)
        finally:
            agent = rows(out / "agent.jsonl")
            moving = any(r["kind"] == "takeover-move-start" for r in agent)
            if virtual and moving and not any(r.get("restored") for r in agent):
                restored = invoke(out / "restore-fallback.jsonl", BIN, "restore", pid, str(identity["b"]),
                                  *map(str, identity["bFrame"]), timeout=4)
                if restored != 0:
                    print(f"{out.name}: emergency restoration not verified; closing disposable Chrome", flush=True)
    agent = rows(out / "agent.jsonl")
    humans = rows(out / "human.jsonl")
    page = rows(out / "page.jsonl")
    a_page = [r for r in page if r["role"] == "A"]
    b_page = [r for r in page if r["role"] == "B"]
    a = max(a_page, key=lambda r: r["seq"])
    b = max(b_page, key=lambda r: r["seq"])
    observers = rows(out / "watch.jsonl")
    start = next(r["t"] for r in humans if r["kind"] == "human-key")
    stop = humans[-1]["t"]
    operation_end = max((r["t"] for r in agent), default=stop)
    samples = [r for r in observers if start <= r["t"] <= max(stop, operation_end)]
    expected_order = [identity["a"], identity["b"]]
    expected_pointer = (observers[0]["x"], observers[0]["y"])
    def changed(r):
        return (r["front"] != int(pid) or not r["aFocused"] or r["z"] != expected_order
                or (r["x"], r["y"]) != expected_pointer)
    anomalous = [r for r in samples if changed(r)]
    max_gap = max((r["t"] - l["t"] for l, r in zip(samples, samples[1:])), default=0)
    steps = [r for r in agent if r["kind"] == "takeover-step"]
    effects = [next((r["received"] for r in sorted(b_page, key=lambda r: r["seq"])
                     if r[key] == expected), 0)
               for key, expected in (("clicks", 1), ("value", " ".join(map(str, range(1, 51)))),
                                     ("scroll", b["maxScroll"]))]
    overlap = len(steps) == 3 and all(start < t < stop for t in [*effects, *(r["t"] for r in steps)])
    expected_text = " ".join(map(str, range(1, 51)))
    expected_scroll = b["maxScroll"] > 0 and b["scroll"] == b["maxScroll"]
    clean = (human_status == 0 and a["human"] == "a" * 48 and a["focused"] and a["active"] == "human"
             and not any(r["kind"] == "blur" and r["received"] >= start for r in a_page)
             and len(samples) >= 2 and not anomalous)
    moved = any(r["kind"] == "takeover-move-start" for r in agent)
    restored = not moved or any(r.get("restored") for r in agent + rows(out / "restore-fallback.jsonl"))
    handoff = any(r["kind"] == "handoff" for r in agent)
    if expect_handoff:
        passed = status == 4 and handoff and not moved and not steps and b["clicks"] == 0 and not b["scroll"] and not b["value"] and clean
    else:
        passed = status == 0 and clean and overlap and restored and b["clicks"] == 1 and expected_scroll and b["value"] == expected_text
    result = {"passed": passed, "status": status, "humanClean": clean, "overlap": overlap, "restored": restored,
              "handoff": handoff, "clicks": b["clicks"], "scroll": b["scroll"], "maxScroll": b["maxScroll"],
              "textExact": b["value"] == expected_text, "samples": len(samples), "anomalous": len(anomalous),
              "maxGapMs": round(max_gap / 1e6, 3), "maxInterferenceMs": spans(samples, changed),
              "virtual": virtual, "byID": by_id}
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(out.name, json.dumps(result), flush=True)
    return passed


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--enable", nargs="+", choices=["baseline", "enhanced", "manual", "observer", "observer-manual"])
    parser.add_argument("--inputs", nargs="+", choices=["ax", "focus", "selection", "scroll", "press", "confirm",
                                                       "key", "key-fields", "tap-listen", "tap-rewrite",
                                                       "cua", "cua-no-focus", "cua-no-primer"])
    parser.add_argument("--takeover", type=int, metavar="REPS")
    parser.add_argument("--virtual", action="store_true")
    parser.add_argument("--experiment-active-move", action="store_true")
    parser.add_argument("--expect-handoff", action="store_true")
    parser.add_argument("--force-ax", action="store_true")
    parser.add_argument("--runtime-ax", action="store_true")
    parser.add_argument("--allow-synthetic-hid", action="store_true")
    args = parser.parse_args()
    if sum(mode is not None for mode in (args.enable, args.inputs, args.takeover)) != 1:
        parser.error("choose --enable, --inputs or --takeover REPS")
    if (args.inputs or args.takeover is not None) and not args.allow_synthetic_hid:
        parser.error("input trials require --allow-synthetic-hid on an idle test desktop")
    if args.takeover is not None and args.takeover < 1:
        parser.error("REPS must be positive")
    if (args.virtual or args.expect_handoff) and args.takeover is None:
        parser.error("--virtual and --expect-handoff require --takeover")
    if args.experiment_active_move and (not args.virtual or args.expect_handoff):
        parser.error("--experiment-active-move requires --virtual without --expect-handoff")
    if args.runtime_ax and (args.force_ax or args.enable):
        parser.error("--runtime-ax is a separate normal-launch condition")
    args.out.mkdir(parents=True, exist_ok=False)
    for mode, methods in (("enable", args.enable), ("inputs", args.inputs)):
        for method in methods or []:
            trial(args.out / method, lambda out, pid: experiment(out, pid, mode, method), args.force_ax, args.runtime_ax)
    if args.takeover:
        passed = [trial(args.out / f"takeover-{i + 1}", lambda out, pid: takeover(
            out, pid, args.virtual, i % 2 == 0, args.expect_handoff, args.experiment_active_move),
            args.force_ax, args.runtime_ax)
            for i in range(args.takeover)]
        if not all(passed):
            raise SystemExit(1)


if __name__ == "__main__":
    def stop(_sig, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)
    main()
