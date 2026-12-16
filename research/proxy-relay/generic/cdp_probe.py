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


def trial(out, manual, workflow, browser, websocket=False, test_link=False, tab_probe=False):
    out.mkdir()
    profile = out.resolve() / "profile"
    flags = ["--no-first-run", "--no-default-browser-check", f"--user-data-dir={profile}",
             "--force-renderer-accessibility"]
    trigger = out / "trigger"
    lab.Handler = Handler
    if not workflow:
        lab.HTML = lab.HTML.replace(b'<meta charset="utf-8">', b'<meta charset="utf-8"><meta name="parachute-cdp-fixture">', 1)
    elif not manual and not websocket:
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
        name = {"controls": "cdp-controls-fixture.js", "practical": "cdp-practical-fixture.js"}.get(
            workflow, "task-fixture.js")
        fixture = b"" if tab_probe else (extension.parent / name).read_bytes().replace(
            b"TASK_NAME", json.dumps(workflow).encode())
        if test_link:
            fixture = fixture.replace(b'control.href = "#item-7"', b'control.href = "?role=C"')
            fixture = fixture.replace(b'control.addEventListener("click", proceed)',
                                      b'control.addEventListener("auxclick", proceed)')
        if websocket:
            fixture += b"""
if (role === "A") {
  const idle = document.createElement("button");
  idle.textContent = "Focus here for idle approval";
  idle.style = "position:fixed;left:20px;top:140px";
  main.append(idle);
}
"""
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
            display = display_info = None
            if workflow == "practical" or tab_probe:
                display_log = out / "display.log"
                display = stack.enter_context(lab.child(display_log, relay_bin, "hold-display"))
                display_info = lab.wait_for(display_log, lambda r: r["kind"] == "display-ready")
            pairing = start_bridge(out, stack) if workflow and not websocket else None
            installed = extension
            if workflow and not manual and not websocket:
                installed = out.resolve() / "extension"
                shutil.copytree(extension, installed)
                config = {"fixtureURL": f"{url}?role=B", "bridge": json.loads(pairing.read_text())}
                (installed / "test-config.js").touch(mode=0o600, exist_ok=False)
                (installed / "test-config.js").write_text("const testConfig = " + json.dumps(config) + ";\n")
                worker = installed / "worker.js"
                worker.write_text('importScripts("test-config.js", "test-pair.js");\n' + worker.read_text())
                shutil.copyfile(extension.parent / "cdp_test_pair.js", installed / "test-pair.js")
            start = [f"{url}?role=B"] if websocket else (
                ["chrome://extensions"] if manual else [f"--load-extension={installed}", f"{url}?role=B"])
            chrome = stack.enter_context(lab.child(out / "chrome.log", browser, *flags, *start))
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
                ws_args = None
                if websocket:
                    port_file = profile / "DevToolsActivePort"
                    print("Enable remote debugging in chrome://inspect/#remote-debugging, then close the settings tab.", flush=True)
                    wait_until(lambda: port_file.exists() and (out / "operator-ready").exists(), "debugging setup")
                    if tab_probe:
                        return probe_tabs(out, profile, url, chrome.pid, invoke, rows, display.pid, display_info)
                    ws_args = [f"--cdp-port-file={port_file}", f"--cdp-target-url={url}?role=B"]
                    if test_link:
                        ws_args.append("--cdp-ws-test-link")
                    if workflow == "practical":
                        ws_args.extend((f"--cdp-tab-display={display_info['display']}", "--cdp-ws-test-submit-timeout"))
                return live_trial(out, chrome.pid, workflow, invoke, rows, pairing, manual, ws_args)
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


def wait_until(predicate, description, timeout=120):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = predicate()
        if result:
            return result
        time.sleep(.1)
    raise RuntimeError(f"Timed out waiting for {description}")


def probe_tabs(out, profile, url, pid, invoke, rows, display_pid, display_info):
    cases = ("window-open", "new-window", "middle", "cmd", "middle-emulated", "cmd-emulated", "ax-link")
    log = out / "tab-protocol.log"
    messages = lambda: lab.rows(log)
    with ExitStack() as stack:
        invoke("ime-before", lab.BIN, "ime-state")
        previous = lab.rows(out / "ime-before.log")[-1]
        stack.callback(invoke, "ime-restore", lab.BIN, "ime-restore", previous["current"],
                       *("enabled" if previous[key] else "disabled" for key in ("parentEnabled", "paletteEnabled")))
        screen = next(screen for screen in display_info["screens"] if screen["id"] == display_info["display"])
        x, y, width, height = screen["bounds"]
        (out / "virtual.json").write_text(json.dumps(dict(left=x + 30, top=y + 60,
                                                          width=width - 60, height=height - 90)))
        stack.enter_context(lab.child(log, "node", extension.parent / "cdp_tab_probe.mjs",
                                       profile, f"{url}?role=B", out, *cases))
        print("Approve the probe explicitly, close the bar, focus A's draft, then create operator-dismissed.",
              flush=True)
        wait_until(lambda: any(r["kind"] == "attached" for r in messages()), "approved probe")
        wait_until(lambda: (out / "operator-dismissed").exists(), "manual bar dismissal")
        for name in cases:
            wait_until(lambda: any(r.get("name") == name and r["kind"] == "waiting" for r in messages()), name, 5)
            invoke(f"{name}-refocus", relay_bin, "refocus", pid)
            invoke(f"{name}-ime", lab.BIN, "ime-select", pid)
            since = max(r["received"] for r in rows())
            invoke(f"{name}-compose", lab.BIN, "ime-key", pid, "compose")
            marked = lab.wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and r["received"] > since
                                  and r.get("inputType") == "insertCompositionText" and r["human"] == "か")
            watch = out / f"{name}-watch.log"
            with lab.child(watch, relay_bin, "watch", str(pid), str(display_pid), "Parachute Takeover A"):
                baseline = lab.wait_for(watch, lambda r: r["kind"] == "watch" and r["aFocused"])
                (out / f"{name}-go").touch()
                if name == "ax-link":
                    wait_until(lambda: any(r["kind"] == "ax-ready" for r in messages()), "AX link setup", 5)
                    lab.invoke(out / "ax-link-action.log", lab.BIN, "inputs", str(pid), "ax-link", timeout=6)
                    (out / "ax-link-done").touch()
                wait_until(lambda: any(r.get("name") == name and r["kind"] in ("result", "case-error")
                                        for r in messages()), name, 12)
                time.sleep(.5)
                samples = [r for r in lab.rows(watch) if r["kind"] == "watch"]
                commits = [r for r in rows() if r["role"] == "A" and r["kind"] == "compositionend"
                           and r["received"] >= marked["received"]]
                changes = {k: any(r[k] != baseline[k] for r in samples)
                           for k in ("front", "aFocused", "focusedWindow", "z", "x", "y")}
                order = [w[0] for w in baseline["z"]]
                reordered = any([w[0] for w in r["z"] if w[0] in order] != order for r in samples)
                print(json.dumps(dict(name=name, sampledChanges=changes, originalOrderChanged=reordered,
                                      earlyCommit=bool(commits))), flush=True)
            if not commits:
                invoke(f"{name}-confirm", lab.BIN, "ime-key", pid, "confirm")


def live_trial(out, pid, workflow, invoke, rows, pairing, manual, ws_args=None):
    invoke("identify", lab.BIN, "identify", pid)
    identity = lab.rows(out / "identify.log")[-1]
    target = identity["b"]
    with ExitStack() as stack:
        flags = ["--chrome-cdp-ws", *ws_args] if ws_args else ["--chrome-cdp", f"--cdp-pairing={pairing}"]
        stack.enter_context(lab.child(out / "relay.log", relay_bin, "generic", str(target), "--physical",
                                       *flags, "--intent-trace"))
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
        if ws_args:
            logs = lambda: lab.rows(out / "relay.log")
            invoke("refocus", relay_bin, "refocus", pid)
            time.sleep(.5)
            invoke("setup-compose", lab.BIN, "ime-key", pid, "compose")
            setup_started = lab.rows(out / "setup-compose.log")[0]["t"]
            setup_marked = wait_marked(out, rows, setup_started, "setup")
            time.sleep(6)
            if (any(r["kind"] in ("cdp-ws-awaiting-approval", "cdp-ws-attached") for r in logs()) or
                    any(r["role"] == "A" and r["kind"] == "compositionend" and r["received"] >= setup_marked["received"]
                        for r in rows())):
                raise RuntimeError("Approval did not wait for marked input")
            invoke("setup-confirm", lab.BIN, "ime-key", pid, "confirm")
            print("Focus the idle button in A, wait for Chrome's prompt and approve explicitly. Close the bar, "
                  "then focus and clear the draft in A before creating operator-dismissed.", flush=True)
            wait_until(lambda: any(r["kind"] == "cdp-proxy-frame" for r in logs()), "approved proxy frame")
            wait_until(lambda: (out / "operator-dismissed").exists(), "manual bar dismissal")
            invoke("refocus", relay_bin, "refocus", pid)
            invoke("ime-reselect", lab.BIN, "ime-select", pid)
        invoke("compose", lab.BIN, "ime-key", pid, "compose")
        started = lab.rows(out / "compose.log")[0]["t"]
        def workload_marked(row):
            return (row["role"] == "A" and row["received"] >= started
                    and row.get("inputType") == "insertCompositionText" and row["human"] == "か")
        try:
            marked = lab.wait_for(out / "page.jsonl", workload_marked)
        except RuntimeError:
            marked = None
            if ws_args and workflow in ("controls", "practical"):
                marked = wait_marked(out, rows, started, "workload", wait_first=False)
        stack.enter_context(lab.child(out / "watch.log", relay_bin, "watch", str(pid), str(ready["pid"]), "Parachute Takeover A"))
        baseline = lab.wait_for(out / "watch.log", lambda row: row["kind"] == "watch" and row["aFocused"])
        if not manual and not ws_args:
            capture_windows(out, identity, "before")
            (out / "trigger").touch()
            wait_for_frame(out, identity, manual)
        capture_window(out, ready["wid"], "proxy-before")
        status = lab.invoke(out / "sender.log", relay_bin.parents[3] / "discover", "Parachute Relay Research",
                            "Parachute Video Proxy", "--pixels-metrics", "pid", str(target),
                            {"catalog": "catalog-link" if ws_args and "--cdp-ws-test-link" in ws_args else "0",
                             "travel": "1", "controls": "controls", "practical": "practical"}[workflow],
                            timeout=18)
        capture_window(out, ready["wid"], "proxy-after")
        samples = [row for row in lab.rows(out / "watch.log") if row["kind"] == "watch"]
        if marked:
            lab.invoke(out / "confirm.log", lab.BIN, "ime-key", str(pid), "confirm", timeout=8)
            time.sleep(.2)
        confirms = [r for r in lab.rows(out / "confirm.log") if r["kind"] == "ime-key"]
        commits = [row for row in rows() if row["role"] == "A" and row["kind"] == "compositionend"
                   and marked and row["received"] >= marked["received"]]
        relay_rows = lab.rows(out / "relay.log")
        source = ([r for r in relay_rows if r["kind"] in ("cdp-frame", "cdp-screenshot")] if ws_args else
                  [r for r in lab.rows(out / "bridge.log") if r["stage"] in ("cdp-frame", "cdp-screenshot")])
        proxy = [r for r in relay_rows if r["kind"] == "cdp-proxy-frame"]
        captures = lab.rows(out / "sender.log")
        practical = workflow == "practical"
        effects = [row for row in rows() if row["kind"] == "count" and row["role"] in ("BC" if practical else "B")]
        verification = verify_live(source, proxy, captures, effects, final_step=7 if practical else 3)
        (out / "stages.json").write_text(json.dumps(verification, indent=2) + "\n")
        result = dict(status=status, effects=len(effects), ready=sum(row["status"] == "ready" for row in verification),
                      imePrepared=bool(marked), imePreserved=(bool(confirms) and len(commits) == 1 and
                          commits[0]["received"] >= confirms[-1]["t"]) if marked else None,
                      sampledChanges={k: any(row[k] != baseline[k] for row in samples) for k in
                                      ("front", "focusedWindow", "aFocused", "x", "y", "z")})
        if ws_args:
            result.update(setupImeDeferred=True,
                          setupDeferrals=[r["reason"] for r in relay_rows if r["kind"] == "cdp-ws-deferred"],
                          newTab=[r for r in relay_rows if r["kind"] == "cdp-ws-new-tab"])
        if practical:
            tab = [r for r in relay_rows if r["kind"] == "cdp-ws-virtual-tab"]
            unknown = [r for r in relay_rows if r["kind"] == "cdp-intent-unknown"]
            injected = [r for r in relay_rows if r["kind"] == "cdp-ws-test-timeout-armed"]
            submissions = [row for row in rows() if row["kind"] == "submit" and row["role"] == "C"]
            verified = (len(injected) == len(unknown) == len(submissions) == 1
                        and injected[0]["id"] == unknown[0]["id"] and not unknown[0]["replayed"]
                        and submissions[0]["submissions"] == 1 and verification[-1]["status"] == "ready"
                        and verification[-1]["external"]["t"] >= unknown[0]["t"])
            expected = {identity["a"], identity["b"]}
            a_b = lambda sample: [window for window in sample["z"] if window[0] in expected]
            result.update(virtualTabs=tab, submitUnknown=len(unknown), submissions=len(submissions),
                          verifiedAfterTimeout=verified, aBWindowsChanged=any(a_b(row) != a_b(baseline) for row in samples))
        print(json.dumps(result), flush=True)
        (out / "result.json").write_text(json.dumps(result) + "\n")


def wait_marked(out, rows, started, phase, wait_first=True):
    def matches(row):
        return (row["role"] == "A" and row["received"] >= started
                and row.get("inputType") == "insertCompositionText" and row["human"] == "か")
    if wait_first:
        try:
            return lab.wait_for(out / "page.jsonl", matches)
        except RuntimeError:
            pass
    print(f"IME fallback ({phase}): clear A's draft, select Hiragana, then type k a without Return.", flush=True)
    return wait_until(lambda: next((row for row in reversed(rows()) if matches(row)), None),
                      f"marked {phase} composition")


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


def verify_live(source, proxy, captures, effects, final_step=3):
    steps = {r["step"]: r for r in captures if r["stage"] == "pixel"}
    verification = []
    for step in range(1, final_step + 1):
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
    parser.add_argument("--chrome-cdp-ws", action="store_true")
    parser.add_argument("--cdp-ws-test-link", action="store_true")
    parser.add_argument("--cdp-ws-tab-probe", action="store_true")
    parser.add_argument("--browser", type=Path, default=lab.CHROME)
    parser.add_argument("--workflow", choices=("catalog", "travel", "controls", "practical"))
    args = parser.parse_args()
    if args.chrome_cdp_ws and (not args.workflow or args.manual_extension):
        parser.error("--chrome-cdp-ws requires --workflow and cannot load an extension")
    if args.workflow == "practical" and not args.chrome_cdp_ws:
        parser.error("--workflow practical requires --chrome-cdp-ws")
    if args.cdp_ws_test_link and (not args.chrome_cdp_ws or args.workflow != "catalog"):
        parser.error("--cdp-ws-test-link requires --chrome-cdp-ws --workflow catalog")
    if args.cdp_ws_tab_probe and (not args.chrome_cdp_ws or args.workflow != "catalog" or args.cdp_ws_test_link):
        parser.error("--cdp-ws-tab-probe requires --chrome-cdp-ws --workflow catalog without --cdp-ws-test-link")
    if args.workflow and not args.manual_extension and not args.chrome_cdp_ws and args.browser == lab.CHROME:
        parser.error("automatic extension loading requires --browser pointing to Chrome for Testing")
    if args.browser != lab.CHROME:
        os.environ["PARACHUTE_CHROME_FOR_TESTING"] = "1"
    trial(args.out, args.manual_extension, args.workflow, args.browser, args.chrome_cdp_ws, args.cdp_ws_test_link,
          args.cdp_ws_tab_probe)
