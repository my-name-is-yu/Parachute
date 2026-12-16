import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import shutil
import subprocess
import sys
import time

from runpy import run_path

relay = run_path(str(Path(__file__).resolve().parents[1] / "run.py"))
lab, relay_bin = relay["lab"], relay["BIN"]
extension = Path(__file__).resolve().parent / "cdp"


class Handler(lab.Handler):
    def do_GET(self):
        if self.path != "/relay-cdp":
            return super().do_GET()
        self.send_response(200)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(b"go" if self.server.events.with_name("trigger").exists() else b"wait")


def trial(out, manual, workflow):
    out.mkdir()
    profile = out.resolve() / "profile"
    flags = ["--no-first-run", "--no-default-browser-check", f"--user-data-dir={profile}",
             "--force-renderer-accessibility"]
    trigger = out / "trigger"
    lab.Handler = Handler
    if not workflow:
        lab.HTML = lab.HTML.replace(b'<meta charset="utf-8">', b'<meta charset="utf-8"><meta name="parachute-cdp-fixture">', 1)
    fixture = b"""
if (role === "B") {
    const form = document.createElement("form");
    form.style = "position: fixed; top: 20%; left: 18%; padding: 24px; background: #f0d000; z-index: 100";
    form.innerHTML = '<input id="cdp-edit" autocomplete="off" aria-label="Item number"><button id="cdp-submit">Save</button><output id="cdp-result">Pending</output>';
    form.onsubmit = event => {
        event.preventDefault();
        const value = form.querySelector("input").value;
        form.querySelector("output").textContent = value;
        form.style.background = "#0080ff";
        fetch("/trial/event", {method: "POST", body: JSON.stringify({role, kind: "cdp-dom", value})});
    };
    document.body.append(form);
}
"""
    if workflow:
        fixture = (extension.parent / "task-fixture.js").read_bytes().replace(b"TASK_NAME", json.dumps(workflow).encode())
    lab.HTML = lab.HTML.replace(b"</script>", b"\n" + fixture + b"\n</script>", 1)

    def rows():
        return lab.rows(out / "page.jsonl")

    def event(kind):
        return next((row for row in rows() if row["kind"] == kind), None)

    def invoke(name, *args):
        if lab.invoke(out / f"{name}.log", *map(str, args), timeout=8):
            raise RuntimeError(f"{name} failed")

    try:
        with lab.pages(out) as url, lab.child(out / "chrome.log", lab.CHROME, *flags,
                *(["chrome://extensions"] if manual else [f"--load-extension={extension}", f"{url}?role=B"])) as chrome:
            if manual:
                print(f"Load unpacked {extension} at chrome://extensions in this disposable Chrome, then open {url}?role=B.",
                      flush=True)
            deadline = time.monotonic() + (180 if manual else 12)
            while not (event("cdp-installed") if not workflow else next(
                    (row for row in rows() if row["kind"] == "ready" and row["role"] == "B"), None)):
                if time.monotonic() > deadline:
                    raise RuntimeError("the extension did not reach the fixture")
                time.sleep(.1)
            subprocess.run([lab.CHROME, *flags, "--new-window", f"{url}?role=A"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=6, check=True)
            lab.wait_for(out / "page.jsonl", lambda row: row["kind"] == "ready" and row["role"] == "A")
            invoke("layout", lab.BIN, "layout", chrome.pid, "cover")
            invoke("covered", lab.BIN, "place-behind", chrome.pid, "occluded")
            if not any(row.get("occluded") for row in lab.rows(out / "covered.log")):
                raise RuntimeError("B was not fully covered")
            if workflow:
                return live_trial(out, chrome.pid, workflow, invoke, rows)
            invoke("ime-before", lab.BIN, "ime-state")
            previous = lab.rows(out / "ime-before.log")[-1]
            with ExitStack() as stack:
                stack.callback(invoke, "ime-restore", lab.BIN, "ime-restore", previous["current"],
                               *("enabled" if previous[k] else "disabled" for k in ("parentEnabled", "paletteEnabled")))
                invoke("ime-select", lab.BIN, "ime-select", chrome.pid)
                invoke("compose", lab.BIN, "ime-key", chrome.pid, "compose")
                try:
                    marked = lab.wait_for(out / "page.jsonl", lambda row: row.get("inputType") == "insertCompositionText"
                                          and row["role"] == "A" and row["human"] == "か")
                except RuntimeError:
                    marked = None
                stack.enter_context(lab.child(out / "watch.log", relay_bin, "watch", str(chrome.pid), str(chrome.pid),
                                              "Parachute Takeover A"))
                baseline = lab.wait_for(out / "watch.log", lambda row: row["kind"] == "watch" and row["aFocused"])
                trigger.touch()
                lab.wait_for(out / "page.jsonl", lambda row: row["kind"] in ("cdp-result", "cdp-error"))
                time.sleep(.6)
                samples = [row for row in lab.rows(out / "watch.log") if row["kind"] == "watch"]
                if marked:
                    invoke("confirm", lab.BIN, "ime-key", chrome.pid, "confirm")
                    time.sleep(.2)
                commits = [row for row in rows() if row["role"] == "A" and row["kind"] == "compositionend"
                           and marked and row["received"] >= marked["received"]]
                final = event("cdp-result") or event("cdp-error")
                confirm = lab.rows(out / "confirm.log")
                result = dict(command=final, independentDOM=(event("cdp-dom") or {}).get("value"),
                              uniqueFrames=len({row["hash"] for row in rows() if row["kind"] == "cdp-frame"}),
                              sampledChanges={k: any(row[k] != baseline[k] for row in samples) for k in
                                              ("front", "focusedWindow", "aFocused", "x", "y", "z")},
                              imePrepared=bool(marked), imePreserved=bool(len(commits) == 1 and confirm and
                                  commits[0]["received"] >= confirm[-1]["t"] and commits[0]["compositionData"] == "か"))
                print(json.dumps(result), flush=True)
                (out / "result.json").write_text(json.dumps(result) + "\n")
    finally:
        if profile.is_dir():
            shutil.rmtree(profile)


def live_trial(out, pid, workflow, invoke, rows):
    pairing = (out / "pairing.json").resolve()
    invoke("identify", lab.BIN, "identify", pid)
    target = lab.rows(out / "identify.log")[-1]["b"]
    with ExitStack() as stack:
        stack.enter_context(lab.child(out / "bridge.log", sys.executable, extension.parent / "cdp_bridge.py", pairing))
        deadline = time.monotonic() + 8
        while not pairing.exists() and time.monotonic() < deadline:
            time.sleep(.05)
        if not pairing.exists():
            raise RuntimeError("pairing file not created")
        stack.enter_context(lab.child(out / "relay.log", relay_bin, "generic", str(target), "--physical",
                                       "--chrome-cdp", f"--cdp-pairing={pairing}", "--intent-trace"))
        ready = lab.wait_for(out / "relay.log", lambda row: row["kind"] == "lab-ready")
        print(f"In B, open the extension toolbar popup and choose its pairing file {pairing}.", flush=True)
        deadline = time.monotonic() + 120
        while not any(row["kind"] == "cdp-proxy-frame" for row in lab.rows(out / "relay.log")):
            if time.monotonic() > deadline:
                raise RuntimeError("paired extension did not present a screencast frame")
            time.sleep(.1)
        invoke("refocus", relay_bin, "refocus", pid)
        invoke("ime-before", lab.BIN, "ime-state")
        previous = lab.rows(out / "ime-before.log")[-1]
        stack.callback(invoke, "ime-restore", lab.BIN, "ime-restore", previous["current"],
                       *("enabled" if previous[key] else "disabled" for key in ("parentEnabled", "paletteEnabled")))
        invoke("ime-select", lab.BIN, "ime-select", pid)
        invoke("compose", lab.BIN, "ime-key", pid, "compose")
        marked = lab.wait_for(out / "page.jsonl", lambda row: row.get("inputType") == "insertCompositionText"
                              and row["role"] == "A" and row["human"] == "か")
        stack.enter_context(lab.child(out / "watch.log", relay_bin, "watch", str(pid), str(ready["pid"]), "Parachute Takeover A"))
        baseline = lab.wait_for(out / "watch.log", lambda row: row["kind"] == "watch" and row["aFocused"])
        status = lab.invoke(out / "sender.log", relay_bin.parents[3] / "discover", "Parachute Relay Research",
                            "Parachute Video Proxy", "--pixels-metrics", "pid", str(target),
                            "0" if workflow == "catalog" else "1", timeout=18)
        samples = [row for row in lab.rows(out / "watch.log") if row["kind"] == "watch"]
        invoke("confirm", lab.BIN, "ime-key", pid, "confirm")
        time.sleep(.2)
        confirms = lab.rows(out / "confirm.log")
        commits = [row for row in rows() if row["role"] == "A" and row["kind"] == "compositionend"
                   and row["received"] >= marked["received"]]
        source = [r for r in lab.rows(out / "bridge.log") if r["stage"] == "cdp-frame"]
        proxy = [r for r in lab.rows(out / "relay.log") if r["kind"] == "cdp-proxy-frame"]
        captures = lab.rows(out / "sender.log")
        effects = [row for row in rows() if row["kind"] == "count" and row["role"] == "B"]
        verification = verify_live(source, proxy, captures, effects)
        (out / "stages.json").write_text(json.dumps(verification, indent=2) + "\n")
        result = dict(status=status, effects=len(effects), ready=sum(row["status"] == "ready" for row in verification),
                      imePreserved=bool(len(commits) == 1 and commits[0]["received"] >= confirms[-1]["t"]),
                      sampledChanges={k: any(row[k] != baseline[k] for row in samples) for k in
                                      ("front", "focusedWindow", "aFocused", "x", "y", "z")})
        print(json.dumps(result), flush=True)
        (out / "result.json").write_text(json.dumps(result) + "\n")


def verify_live(source, proxy, captures, effects):
    steps = {r["step"]: r for r in captures if r["stage"] == "pixel"}
    verification = []
    for step in range(1, 4):
        prior, ready = steps.get(step - 1), steps.get(step)
        effect = next((row for row in effects if row.get("clicks") == step), None)
        external = [r for r in captures if r["stage"] == "window-screenshot" and r["expectedPixels"]
                    and r["step"] == step]
        previous = [r for r in captures if r["stage"] == "window-screenshot" and r["expectedPixels"]
                    and r["step"] == step - 1]
        row = dict(step=step, status="unknown", replayed=False)
        if effect:
            row["dom"] = effect["received"]
        if not (prior and ready and effect and len(external) >= 2 and previous):
            verification.append(row)
            continue
        last = external[-1]
        old = previous[-1]
        for frame in source:
            if not effect["received"] <= frame["t"] <= last["requested"]:
                continue
            rendered = next((r for r in proxy if r["hash"] == frame["hash"]
                             and frame["t"] <= r["t"] <= last["requested"]), None)
            prior_proxy = next((r for r in reversed(proxy) if r["t"] <= prior["t"]), None)
            if rendered and prior_proxy and prior_proxy["hash"] != frame["hash"] and old["hash"] != last["hash"]:
                row.update(status="ready", source=frame, proxy=rendered, external=last)
                break
        verification.append(row)
    return verification


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--manual-extension", action="store_true")
    parser.add_argument("--workflow", choices=("catalog", "travel"))
    args = parser.parse_args()
    if args.workflow and not args.manual_extension:
        parser.error("--workflow requires --manual-extension")
    trial(args.out, args.manual_extension, args.workflow)
