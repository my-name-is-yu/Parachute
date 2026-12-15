import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import subprocess
import time

import smoke
import takeover_lab as lab

ROOT, PROXY, CLIENT, BIN = smoke.ROOT, smoke.PROXY, smoke.CLIENT, smoke.BIN


@contextmanager
def opened(name, document):
    if subprocess.run(["pgrep", "-x", name], capture_output=True).returncode == 0:
        raise RuntimeError(f"refusing to touch existing {name} process")
    subprocess.run(["open", "-a", name, str(document)], check=True)
    pid = None
    try:
        deadline = time.monotonic() + 8
        while pid is None and time.monotonic() < deadline:
            status = subprocess.run(["pgrep", "-x", name], capture_output=True, text=True)
            if status.returncode == 0:
                pid = status.stdout.strip().splitlines()[0]
            else:
                time.sleep(0.12)
        if pid is None:
            raise RuntimeError(f"{name} did not start")
        yield pid
    finally:
        if pid is not None:
            subprocess.run(["kill", "-TERM", pid], check=False)


def wid(pid, *titles):
    for _ in range(24):
        matches = set()
        for title in titles:
            result = subprocess.run([CLIENT, "wid", pid, title], capture_output=True, text=True)
            if result.returncode == 0:
                matches.add(result.stdout.strip())
        if len(matches) == 1:
            return matches.pop()
        time.sleep(0.12)
    raise RuntimeError(f"cannot resolve target fixture window: {titles}")


def concurrent(out, pid, origin_wid, target_events, operation):
    with lab.child(out / "proxy.jsonl", PROXY, origin_wid):
        proxy = str(lab.wait_for(out / "proxy.jsonl", lambda r: r["kind"] == "ready")["pid"])
        with lab.child(out / "watch.jsonl", BIN, "watch", pid):
            baseline = lab.wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch" and r["aFocused"])
            with lab.child(out / "human.jsonl", BIN, "human", pid) as human:
                begin = lab.wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-key" and r["i"] == 3)
                result = operation(out, proxy, target_events)
                human.wait(timeout=8)
            time.sleep(0.15)
    keys = [r for r in lab.rows(out / "human.jsonl") if r["kind"] == "human-key"]
    page = lab.rows(out / "page.jsonl")
    a = sorted((r for r in page if r["role"] == "A" and r["kind"] == "input"), key=lambda r: r["seq"])
    watch = [r for r in lab.rows(out / "watch.jsonl") if r["t"] >= begin["t"]]
    result.update(aExact=[r["human"] for r in a] == ["a" * n for n in range(1, 49)],
                  noBlur=not any(r["role"] == "A" and r["kind"] == "blur" and r["received"] >= begin["t"] for r in page),
                  noDrift=bool(watch) and all(r["aFocused"] and all(r[k] == baseline[k] for k in ("z", "front", "x", "y"))
                                              for r in watch),
                  sentDuringInput=any(begin["t"] <= r["t"] <= keys[-1]["t"] for r in lab.rows(out / "proxy.jsonl")
                                      if r["kind"] == "relay" and r["status"] == 0))
    return result


def web_operation(out, proxy, events):
    token = lab.wait_for(events, lambda r: r["kind"] == "holdout-ready")["token"]
    outcomes = {}
    for name, args in [
        ("before", ("find", "AXButton", "Accept " + token)),
        ("weight", ("set", "AXTextField", "Shipment weight", "172")),
        ("register", ("press", "AXButton", "Register shipment")),
        ("accept", ("hit", "AXButton", "Accept " + token)),
    ]:
        try:
            outcomes[name] = lab.invoke(out / f"{name}.log", CLIENT, args[0], proxy, *args[1:], timeout=2)
        except subprocess.TimeoutExpired:
            outcomes[name] = None
        if name == "register":
            time.sleep(0.4)
    state = lab.rows(events)
    return dict(client=outcomes, lateNode=outcomes["before"] == 4 and outcomes["accept"] == 0,
                formModel=any(r.get("model") == "expected" for r in state),
                registered=any(r.get("registered") == 1 for r in state),
                accepted=any(r.get("accepted") == 1 for r in state))


def text_operation(out, proxy, _):
    status = lab.invoke(out / "text.log", CLIENT, "set", proxy, "AXTextArea", "", "Proxy test replacement")
    return {"client": status}


def evaluate(root, app, text_method=None):
    original = lab.HTML
    js = (ROOT / "holdout.js").read_bytes()
    lab.HTML = original + b"\n<script>\n" + js + b"\n</script>\n"
    if app == "chrome":
        result = lab.trial(root / "chrome", lambda out, pid: concurrent(
            out, pid, str(lab.rows(out / "identify.jsonl")[-1]["b"]), out / "page.jsonl", web_operation),
            force=False, enhanced=True)
    elif app in ("safari", "safari-baseline"):
        safari = root / "safari-origin"
        safari.mkdir()
        with lab.pages(safari) as url, opened("Safari", f"{url}?role=B") as owner:
            safari_window = wid(owner, "Parachute Takeover B")
            lab.wait_for(safari / "page.jsonl", lambda r: r["kind"] == "holdout-ready")
            def web_tree(stage):
                probes = (("web", "AXWebArea", ""), ("button", "AXButton", "Register shipment"),
                          ("text", "AXTextField", "Shipment weight"))
                return {name: lab.invoke(safari / f"{stage}-{name}.log", CLIENT, "find-origin", owner,
                                         "Parachute Takeover B", role, label)
                        for name, role, label in probes}
            baseline = web_tree("baseline")
            enabled = None
            if app == "safari":
                lab.invoke(safari / "enable.log", CLIENT, "enable", owner)
                time.sleep(2.1)
                enabled = web_tree("enabled")
            lab.HTML = original
            def measure(out, pid):
                if not text_method:
                    return concurrent(out, pid, safari_window, safari / "page.jsonl", web_operation)
                def text(out, proxy, events):
                    status = lab.invoke(out / "text-probe.log", CLIENT, "safari-text", owner, text_method, pid)
                    time.sleep(0.22)
                    state = lab.rows(events)
                    probe = {"method": text_method, "client": status, "dom": any(r.get("shipment") for r in state),
                             "formModel": any(r.get("model") == "expected" for r in state)}
                    # Reading a separate submit event also catches AX edits which never emit input.
                    probe["submit"] = lab.invoke(out / "submit.log", CLIENT, "press", proxy, "AXButton", "Register shipment")
                    time.sleep(0.18)
                    probe["domAtSubmit"] = any(r["kind"] == "shipment-registered" and r["shipment"] for r in lab.rows(events))
                    return probe
                return concurrent(out, pid, safari_window, safari / "page.jsonl", text)
            result = lab.trial(root / "safari", measure, force=False)
            result["originFind"] = {"baseline": baseline, "enabled": enabled, "after": web_tree("after")}
    else:
        doc = root / f"Parachute Proxy Holdout {time.monotonic_ns()}.txt"
        doc.write_text("Original fixture\n")
        with opened("TextEdit", doc.resolve()) as owner:
            text_window = wid(owner, doc.name, doc.stem)
            lab.HTML = original
            result = lab.trial(root / "textedit", lambda out, pid: concurrent(
                out, pid, text_window, None, text_operation), force=False)
            subprocess.run(["open", "-a", "TextEdit"], check=True)
            time.sleep(0.45)
            saves = [lab.invoke(root / f"save-{index}.log", CLIENT, "native-save", owner, title)
                     for index, title in enumerate((doc.name, doc.stem))]
            result["saveInvocations"] = saves
            result["persisted"] = doc.read_text() == "Proxy test replacement"
    lab.HTML = original
    (root / f"{app}.json").write_text(json.dumps(result) + "\n")
    print(app, json.dumps(result), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("app", choices=("chrome", "safari", "safari-baseline", "textedit"))
    parser.add_argument("--text-method", choices=("selected", "focus-selected", "focus-value", "insert", "webkit"))
    args = parser.parse_args()
    if args.text_method and args.app != "safari":
        parser.error("--text-method requires safari")
    args.out.mkdir()
    evaluate(args.out, args.app, args.text_method)
