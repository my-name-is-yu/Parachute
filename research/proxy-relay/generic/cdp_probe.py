import argparse
from contextlib import ExitStack
import json
import os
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


def trial(out, manual, workflow, browser):
    out.mkdir()
    profile = out.resolve() / "profile"
    flags = ["--no-first-run", "--no-default-browser-check", f"--user-data-dir={profile}",
             "--force-renderer-accessibility"]
    trigger = out / "trigger"
    lab.Handler = Handler
    if not workflow:
        lab.HTML = lab.HTML.replace(b'<meta charset="utf-8">', b'<meta charset="utf-8"><meta name="parachute-cdp-fixture">', 1)
    elif not manual:
        lab.HTML = lab.HTML.replace(b'<meta charset="utf-8">', b'<meta charset="utf-8"><meta name="parachute-cdp-live-test">', 1)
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
        name = "cdp-controls-fixture.js" if workflow == "controls" else "task-fixture.js"
        fixture = (extension.parent / name).read_bytes().replace(b"TASK_NAME", json.dumps(workflow).encode())
        fixture += b"""
const viewportProbe = () => fetch("/trial/event", {method: "POST", keepalive: true,
  body: JSON.stringify({role, kind: "viewport", height: innerHeight, visualHeight: visualViewport.height,
    focused: document.hasFocus()})});
viewportProbe();
addEventListener("resize", viewportProbe);
"""
    lab.HTML = lab.HTML.replace(b"</script>", b"\n" + fixture + b"\n</script>", 1)

    def rows():
        return lab.rows(out / "page.jsonl")

    def event(kind):
        return next((row for row in rows() if row["kind"] == kind), None)

    def invoke(name, *args):
        if lab.invoke(out / f"{name}.log", *map(str, args), timeout=8):
            raise RuntimeError(f"{name} failed")

    try:
        with ExitStack() as stack:
            url = stack.enter_context(lab.pages(out))
            pairing = start_bridge(out, stack) if workflow else None
            installed = extension
            if workflow and not manual:
                installed = out.resolve() / "extension"
                shutil.copytree(extension, installed)
                config = {"fixtureURL": f"{url}?role=B", "bridge": json.loads(pairing.read_text())}
                (installed / "test-config.js").touch(mode=0o600, exist_ok=False)
                (installed / "test-config.js").write_text("const testConfig = " + json.dumps(config) + ";\n")
                worker = installed / "worker.js"
                worker.write_text('importScripts("test-config.js", "test-pair.js");\n' + worker.read_text())
                shutil.copyfile(extension.parent / "cdp_test_pair.js", installed / "test-pair.js")
            chrome = stack.enter_context(lab.child(out / "chrome.log", browser, *flags,
                *(["chrome://extensions"] if manual else [f"--load-extension={installed}", f"{url}?role=B"])))
            if manual:
                print(f"Load unpacked {extension} at chrome://extensions in this disposable Chrome, then open {url}?role=B.",
                      flush=True)
            deadline = time.monotonic() + (180 if manual else 12)
            while not any(row["kind"] == ("ready" if workflow else "cdp-installed")
                          and row["role"] == "B" for row in rows()):
                if time.monotonic() > deadline:
                    raise RuntimeError("B did not load the HTTP fixture" if workflow else
                                       "the extension content script did not report from B")
                time.sleep(.1)
            subprocess.run([browser, *flags, "--new-window", f"{url}?role=A"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=6, check=True)
            lab.wait_for(out / "page.jsonl", lambda row: row["kind"] == "ready" and row["role"] == "A")
            invoke("layout", lab.BIN, "layout", chrome.pid, "cover")
            invoke("covered", lab.BIN, "place-behind", chrome.pid, "occluded")
            if not any(row.get("occluded") for row in lab.rows(out / "covered.log")):
                raise RuntimeError("B was not fully covered")
            if workflow:
                return live_trial(out, chrome.pid, workflow, invoke, rows, pairing, manual)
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
        if workflow and not manual and (out / "extension").is_dir():
            shutil.rmtree(out / "extension")


def start_bridge(out, stack):
    pairing = (out / "pairing.json").resolve()
    stack.enter_context(lab.child(out / "bridge.log", sys.executable, extension.parent / "cdp_bridge.py", pairing))
    stack.callback(pairing.unlink, missing_ok=True)
    deadline = time.monotonic() + 8
    while not pairing.exists() and time.monotonic() < deadline:
        time.sleep(.05)
    if not pairing.exists():
        raise RuntimeError("pairing file not created")
    return pairing


def live_trial(out, pid, workflow, invoke, rows, pairing, manual):
    invoke("identify", lab.BIN, "identify", pid)
    identity = lab.rows(out / "identify.log")[-1]
    target = identity["b"]
    with ExitStack() as stack:
        stack.enter_context(lab.child(out / "relay.log", relay_bin, "generic", str(target), "--physical",
                                       "--chrome-cdp", f"--cdp-pairing={pairing}", "--intent-trace"))
        ready = lab.wait_for(out / "relay.log", lambda row: row["kind"] == "lab-ready")
        if manual:
            print(f"In B, open the extension toolbar popup and choose its pairing file {pairing}.", flush=True)
            wait_for_frame(out, identity, manual)
            invoke("refocus", relay_bin, "refocus", pid)
        invoke("ime-before", lab.BIN, "ime-state")
        previous = lab.rows(out / "ime-before.log")[-1]
        stack.callback(invoke, "ime-restore", lab.BIN, "ime-restore", previous["current"],
                       *("enabled" if previous[key] else "disabled" for key in ("parentEnabled", "paletteEnabled")))
        invoke("ime-select", lab.BIN, "ime-select", pid)
        invoke("compose", lab.BIN, "ime-key", pid, "compose")
        try:
            marked = lab.wait_for(out / "page.jsonl", lambda row: row.get("inputType") == "insertCompositionText"
                                  and row["role"] == "A" and row["human"] == "か")
        except RuntimeError:
            marked = None
        stack.enter_context(lab.child(out / "watch.log", relay_bin, "watch", str(pid), str(ready["pid"]), "Parachute Takeover A"))
        baseline = lab.wait_for(out / "watch.log", lambda row: row["kind"] == "watch" and row["aFocused"])
        if not manual:
            capture_windows(out, identity, "before")
            (out / "trigger").touch()
            wait_for_frame(out, identity, manual)
        capture_window(out, ready["wid"], "proxy-before")
        status = lab.invoke(out / "sender.log", relay_bin.parents[3] / "discover", "Parachute Relay Research",
                            "Parachute Video Proxy", "--pixels-metrics", "pid", str(target),
                            {"catalog": "0", "travel": "1", "controls": "controls"}[workflow], timeout=18)
        capture_window(out, ready["wid"], "proxy-after")
        samples = [row for row in lab.rows(out / "watch.log") if row["kind"] == "watch"]
        if marked:
            invoke("confirm", lab.BIN, "ime-key", pid, "confirm")
            time.sleep(.2)
        confirms = lab.rows(out / "confirm.log")
        commits = [row for row in rows() if row["role"] == "A" and row["kind"] == "compositionend"
                   and marked and row["received"] >= marked["received"]]
        source = [r for r in lab.rows(out / "bridge.log") if r["stage"] in ("cdp-frame", "cdp-screenshot")]
        proxy = [r for r in lab.rows(out / "relay.log") if r["kind"] == "cdp-proxy-frame"]
        captures = lab.rows(out / "sender.log")
        effects = [row for row in rows() if row["kind"] == "count" and row["role"] == "B"]
        verification = verify_live(source, proxy, captures, effects)
        (out / "stages.json").write_text(json.dumps(verification, indent=2) + "\n")
        result = dict(status=status, effects=len(effects), ready=sum(row["status"] == "ready" for row in verification),
                      imePrepared=bool(marked), imePreserved=(len(commits) == 1 and
                          commits[0]["received"] >= confirms[-1]["t"]) if marked else None,
                      sampledChanges={k: any(row[k] != baseline[k] for row in samples) for k in
                                      ("front", "focusedWindow", "aFocused", "x", "y", "z")})
        print(json.dumps(result), flush=True)
        (out / "result.json").write_text(json.dumps(result) + "\n")


def wait_for_frame(out, identity, manual):
    deadline = time.monotonic() + (120 if manual else 10)
    attached = False
    while time.monotonic() < deadline:
        bridge = lab.rows(out / "bridge.log")
        if not manual and not attached and any(r.get("stage") == "attached" for r in bridge):
            capture_windows(out, identity, "after")
            attached = True
        stopped = next((r for r in bridge if r.get("stage") == "stopped"), None)
        if stopped:
            raise RuntimeError(stopped["error"])
        if any(row["kind"] == "cdp-proxy-frame" for row in lab.rows(out / "relay.log")):
            return
        time.sleep(.1)
    raise RuntimeError("paired extension did not provide a CDP image")


def capture_window(out, wid, name):
    subprocess.run(["/usr/sbin/screencapture", "-x", "-o", "-l", str(wid),
                    str(out / f"{name}.png")], timeout=5, check=False)


def capture_windows(out, identity, phase):
    for role in ("a", "b"):
        capture_window(out, identity[role], f"{role}-{phase}")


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
    parser.add_argument("--browser", type=Path, default=lab.CHROME)
    parser.add_argument("--workflow", choices=("catalog", "travel", "controls"))
    args = parser.parse_args()
    if args.workflow and not args.manual_extension and args.browser == lab.CHROME:
        parser.error("automatic extension loading requires --browser pointing to Chrome for Testing")
    if args.browser != lab.CHROME:
        os.environ["PARACHUTE_CHROME_FOR_TESTING"] = "1"
    trial(args.out, args.manual_extension, args.workflow, args.browser)
