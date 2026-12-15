import argparse
import contextlib
import json
import pathlib
import signal
import subprocess
import time


ROOT = pathlib.Path(__file__).resolve().parent
PROBE = ROOT / ".work/probe"
FIXTURE = ROOT / ".work/fixture"
SKYLIGHT = ROOT / ".work/skylight"
RELAY = ROOT / ".work/relay"
TEXT = " ".join(map(str, range(1, 51)))
HUMAN = 0x50415241
AGENT = 0x50415242
OPS = ("click", "scroll", "text")


def records(path):
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text().splitlines(keepends=True)
            if line.endswith("\n") and line.startswith("{")]


def wait_for(path, predicate):
    deadline = time.monotonic() + 4
    while time.monotonic() < deadline:
        for record in reversed(records(path)):
            if predicate(record):
                return record
        time.sleep(.025)
    raise RuntimeError(f"readiness timeout in {path}")


@contextlib.contextmanager
def child(path, *command):
    with path.open("w") as output, subprocess.Popen(
        command, stdout=output, stderr=subprocess.STDOUT, start_new_session=True
    ) as process:
        try:
            yield process
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def invoke(path, *command, timeout=4):
    with child(path, *command) as process:
        return process.wait(timeout=timeout)


def spans(samples, bad):
    longest = 0
    start = None
    for sample in samples:
        if bad(sample) and start is None:
            start = sample["t"]
        if not bad(sample) and start is not None:
            longest = max(longest, sample["t"] - start)
            start = None
    if start is not None:
        longest = max(longest, samples[-1]["t"] - start)
    return round(longest / 1e6, 3)


def score(folder, mode, method, case, phase, a, b, baseline, operations):
    key = lambda row: row["t"]
    fixture = sorted(records(folder / "A.jsonl") + (
        records(folder / "B.jsonl") if mode == "separate" else []), key=key)
    human = records(folder / "human.jsonl")
    sent = [v for v in human if v["kind"] == "human-send"]
    samples = [row for row in records(folder / "observer.jsonl")
               if row["kind"] == "sample" and sent and row["t"] >= sent[0]["t"]]
    a_ui = [v for v in fixture if v["kind"] == "ui" and v["role"] == "A"]
    b_ui = [v for v in fixture if v["kind"] == "ui" and v["role"] == "B"]
    a_keys = [v for v in fixture if v["kind"] == "receive" and v["role"] == "A" and v["event"] == 10]
    a_agent = [v for v in fixture if v["kind"] == "receive" and v["role"] == "A" and v["tag"] == AGENT]
    typing = [v["t"] for v in a_keys if v["tag"] == HUMAN]
    motion = [v for v in sent if v["event"] == 5]
    allowed = {(baseline["x"], baseline["y"])}
    if motion:
        allowed.update((v["x"], v["y"]) for v in motion)
    def bad_pointer(row):
        if not motion or row["t"] < motion[0]["t"]:
            coords = {(baseline["x"], baseline["y"])}
        elif row["t"] > motion[-1]["t"] + 30_000_000:
            coords = {(motion[-1]["x"], motion[-1]["y"])}
        else:
            coords = allowed
        return not any(abs(row["x"] - x) < 0.6 and abs(row["y"] - y) < 0.6 for x, y in coords)
    def bad_front(row):
        return row["front"] != a["pid"] or row["z"] != [a["wid"], b["wid"]]
    def bad_focus(row):
        return not row["key"] or not row["editing"] or row["appKey"] != "A"
    during = [v for v in a_ui if sent and v["t"] >= sent[0]["t"]]
    sends = [v for op in operations for v in records(folder / f"agent-{op}.jsonl")
             if v["kind"] == "agent-send"]
    expected_scroll = 212.5 if method in ("ax", "relay") else 120
    before = b_ui[0]
    after = b_ui[-1]
    outcomes = {op: check for op, check in {
        "click": after["clicks"] == before["clicks"] + 1,
        "scroll": abs(after["scroll"] - before["scroll"] - expected_scroll) <= .5,
        "text": after["value"] == TEXT,
    }.items() if op in operations}
    neutral = {"click": "clicks", "scroll": "scroll", "text": "value"}
    unintended_b = any(after[k] != before[k] for op, k in neutral.items() if op not in operations)
    changes = [row for previous, row in zip(b_ui, b_ui[1:])
               if any(row[k] != previous[k] for k in neutral.values())]
    motion_times = [r["t"] for r in motion]
    times = typing if phase == "typing" else motion_times
    overlap = bool(phase != "idle" and len(times) >= 2 and changes
                   and times[0] <= changes[0]["t"] <= changes[-1]["t"] <= times[-1])
    screen_bad = any(bad_front(v) for v in samples)
    cursor_bad = any(bad_pointer(v) for v in samples)
    focus_bad = any(bad_focus(v) for v in during)
    human_clean = (len(typing) == len(a_keys) == 28 and len(motion) == 20
                   and human[-1]["kind"] == "human-end"
                   and a_ui[-1]["value"] == "a" * 28 and a_ui[-1]["clicks"] == 0
                   and a_ui[-1]["scroll"] == a_ui[0]["scroll"] and not a_agent)
    a_timeline = [{"t": baseline["t"], "key": True, "appKey": "A", "editing": True}] + during
    if samples:
        a_timeline.append({**a_timeline[-1], "t": max(a_timeline[-1]["t"], samples[-1]["t"])})
    result = {
        "trial": folder.name, "method": method, "mode": mode, "case": case, "phase": phase,
        "b": outcomes, "b_scroll_delta": after["scroll"] - before["scroll"],
        "b_text_length": len(after["value"]), "b_clicks": after["clicks"],
        "a_tagged_keys": len(typing), "a_value_length": len(a_ui[-1]["value"]),
        "a_agent_events": len(a_agent), "human_clean": human_clean, "overlap": overlap,
        "front_bad": screen_bad, "pointer_bad": cursor_bad, "focus_bad": focus_bad,
        "max_front_or_z_ms": spans(samples, bad_front), "max_pointer_ms": spans(samples, bad_pointer),
        "max_focus_ms": spans(a_timeline, bad_focus),
        "max_poll_gap_ms": round(max((r["t"] - l["t"] for l, r in zip(samples, samples[1:])), default=0) / 1e6, 3),
        "samples": len(samples), "operations_sent": len(sends),
    }
    result["pass"] = (bool(samples) and human_clean and not unintended_b and not cursor_bad
                      and not focus_bad and not screen_bad and all(outcomes.values())
                      and (not operations or (overlap and len(sends) == len(operations))))
    return result


def trial(root, mode, method, case, phase, rep):
    folder = root / f"{mode}-{method}-{case}-{rep}"
    folder.mkdir()
    operations = () if method == "control" else OPS if case == "sequence" else (case,)
    with contextlib.ExitStack() as stack:
        def launch(log, *cmd):
            return stack.enter_context(child(folder / log, *cmd))
        def ready(log, role):
            return wait_for(folder / log, lambda v: v["kind"] == "ready" and v["role"] == role)
        b_log = "A.jsonl" if mode == "same" else "B.jsonl"
        if mode == "separate":
            launch(b_log, FIXTURE, "B")
            ready(b_log, "B")
            time.sleep(.20)
        launch("A.jsonl", FIXTURE, "same" if mode == "same" else "A")
        a, b = ready("A.jsonl", "A"), ready(b_log, "B")
        wait_for(folder / "A.jsonl", lambda v: v["kind"] == "ui" and v["role"] == "A" and v["key"])
        destination = b
        if method == "relay":
            launch("relay.jsonl", RELAY, str(b["pid"]), str(b["wid"]))
            destination = ready("relay.jsonl", "Relay")
        launch("observer.jsonl", PROBE, "observe", str(a["wid"]), str(b["wid"]))
        baseline = wait_for(folder / "observer.jsonl", lambda v: v["kind"] == "sample" and
                            v["front"] == a["pid"] and v["z"] == [a["wid"], b["wid"]])
        human = launch("human.jsonl", PROBE, "human", str(a["pid"]), str(a["wid"]), str(b["wid"]),
                       str(a["entry"][0]), str(a["entry"][1] + 30))
        began = wait_for(folder / "human.jsonl", lambda v: v["kind"] == "refused"
                         or (phase == "typing" and v["kind"] == "human-send")
                         or (phase == "motion" and v["kind"] == "human-send" and v["event"] == 5)
                         or (phase == "idle" and v["kind"] == "human-end"))
        time.sleep(.12)
        for operation in operations:
            if began["kind"] == "refused" or (human.poll() not in (None, 0)):
                break
            target = b[{"click": "button", "scroll": "scroll", "text": "entry"}[operation]]
            status = invoke(folder / f"agent-{operation}.jsonl", SKYLIGHT if method.startswith("sky") else PROBE,
                            "agent", method, str(destination["pid"]),
                            str(destination["wid"]), operation, *map(str, target))
            if status:
                break
            time.sleep(.065)
        human.wait(timeout=5)
        time.sleep(.15)
        return score(folder, mode, method, case, phase, a, b, baseline, operations)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=pathlib.Path, default=ROOT / ".work/latest")
    parser.add_argument("--reps", type=int, default=3, choices=range(1, 6))
    parser.add_argument("--methods", nargs="+", default=["control", "ax"],
                        choices=["control", "ax", "pid", "pid-wid", "sky", "sky-wid", "sky-focus", "relay"])
    parser.add_argument("--cases", nargs="+", default=[*OPS, "sequence"], choices=[*OPS, "sequence"])
    parser.add_argument("--modes", nargs="+", default=["same", "separate"], choices=["same", "separate"])
    parser.add_argument("--phase", default="typing", choices=["typing", "motion", "idle"])
    parser.add_argument("--env-only", action="store_true")
    parser.add_argument("--allow-synthetic-hid", action="store_true")
    args = parser.parse_args()
    env = json.loads(subprocess.check_output([PROBE, "env"], timeout=4))
    print(json.dumps(env), flush=True)
    print(subprocess.check_output([SKYLIGHT, "env"], timeout=4, text=True).strip(), flush=True)
    if args.env_only:
        return
    if not args.allow_synthetic_hid or not env["ax"] or not env["post"]:
        parser.error("requires --allow-synthetic-hid and AX/event posting permission, on a disposable GUI")
    args.out.mkdir(parents=True, exist_ok=False)
    (args.out / "permissions.json").write_text(json.dumps(env, indent=2) + "\n")
    with (args.out / "summary.jsonl").open("w", buffering=1) as summary:
        for mode in args.modes:
            for method in args.methods:
                for case in (["control"] if method == "control" else args.cases):
                    for rep in range(1, args.reps + 1):
                        result = trial(args.out, mode, method, case, args.phase, rep)
                        print(json.dumps(result), file=summary)
                        print(result["trial"], "pass" if result["pass"] else "not-pass",
                              result["b"], "A:", result["a_tagged_keys"], flush=True)


if __name__ == "__main__":
    def stop(_sig, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)
    main()
