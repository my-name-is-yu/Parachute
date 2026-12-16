import importlib.util
import json
from contextlib import ExitStack
from pathlib import Path
import os
import signal
import sys
import time

RUNNER = Path(__file__).resolve().parents[1] / "run.py"
spec = importlib.util.spec_from_file_location("relay_runner", RUNNER)
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
BIN, lab, now, park_test_cursor = runner.BIN, runner.lab, runner.now, runner.park_test_cursor


CASES = (
    ("chrome", "click", "AXButton", "Review draft", "click-review"),
    ("chrome", "click", "AXLink", "Fare details", "click-fare"),
    ("chrome", "click", "AXCheckBox", "Include bag", "click-bag"),
    ("chrome", "drag", "AXSlider", "Seat preference", "state"),
    ("chrome", "text", "AXTextField", "Passenger", "state"),
    ("chrome", "text", "AXTextArea", "Notes", "state"),
    ("chrome", "scroll", "AXButton", "Review draft", "scroll"),
    ("chrome", "click", "AXImage", "Canvas target", "click-canvas"),
    ("native", "click", "AXButton", "Native save", "native-action"),
    ("native", "click", "AXButton", "Native review", "native-action"),
    ("native", "click", "AXCheckBox", "Native checkbox", "native-action"),
    ("native", "drag", "AXSlider", "Native slider", "native-state"),
    ("native", "text", "AXTextField", "Native text", "native-state"),
)


def setup_fixture(standalone=False):
    html = b"""<h1>Trip planner</h1>
<button id="review">Review draft</button>
<a id="fare" href="#fare">Fare details</a>
<label><input id="bag" type="checkbox" style="display:inline;width:auto"> Include bag</label>
<label>Seat preference <input id="seat" type="range" style="width:200px" value="50"></label>
<label>Passenger <input id="passenger" value="Alice"></label>
<label>Notes <textarea id="notes">draft</textarea></label>
<canvas role="img" aria-label="Canvas target" id="canvas" width="150" height="40" style="background:gold"></canvas>
<div style="height:800px"></div><button>Destination</button>"""
    if standalone:
        html = html.replace(b'id="passenger" value="Alice"',
                            b'id="passenger" style="width:180px;font:14px monospace" value="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef"')
    js = b"""
if (role === "B") {
  for (const id of ["review", "fare", "bag", "canvas"])
    element(id).addEventListener("click", e => {
      if (id === "fare") e.preventDefault();
      push("click-" + id, e);
    });
}
"""
    lab.HTML = lab.HTML.replace(b"  const clock = document.getElementById", b"  main.innerHTML = `" + html +
                                b"`;\n  const clock = document.getElementById")
    lab.HTML = lab.HTML.replace(b'setInterval(() => { clock.textContent', b'if (clock) setInterval(() => { clock.textContent')
    lab.HTML = lab.HTML.replace(b"</script>", js + b"</script>")
    lab.HTML = lab.HTML.replace(b"  human: valid(", b'  seat: element("seat")?.value, passenger: element("passenger")?.value, '
                                b'notes: element("notes")?.value,\n  human: valid(')
    lab.HTML = lab.HTML.replace(b"scroll: window.scrollY", b"scroll: document.scrollingElement.scrollTop")
    if standalone:
        lab.HTML = lab.HTML.replace(b"  human: valid(",
                                    b'  selection: [element("passenger")?.selectionStart, element("passenger")?.selectionEnd],\n  human: valid(')


def effect(rows, app, label, kind, before):
    if app == "native":
        if kind == "native-action":
            return any(r["kind"] == kind and r.get("control") == label for r in rows)
        return any(r["kind"] == kind and r["values"] != before for r in rows)
    if label == "Seat preference":
        return any(r.get("seat") not in (None, "50") for r in rows)
    if label == "Passenger":
        return any("7" in r.get("passenger", "") for r in rows)
    if label == "Notes":
        return any("7" in r.get("notes", "") for r in rows)
    return any(r["kind"] == kind and (kind != "scroll" or r.get("scroll", 0) > 0) for r in rows)


def scenario(out, chrome, gestures=False, standalone=False, experiment=None):
    def call(name, binary, *args):
        return lab.invoke(out / (name + ".log"), binary, *map(str, args))

    def page():
        return lab.rows(out / "page.jsonl")

    results = []
    chrome_wid = lab.rows(out / "identify.jsonl")[-1]["b"]
    with ExitStack() as stack:
        if not call("ime-source", lab.BIN, "ime-state"):
            source = lab.rows(out / "ime-source.log")[-1]
            stack.callback(call, "ime-restore", lab.BIN, "ime-restore", source["current"],
                           *("enabled" if source[key] else "disabled" for key in ("parentEnabled", "paletteEnabled")))
            if not call("ime-select", lab.BIN, "ime-select", chrome):
                call("ime-compose", lab.BIN, "ime-key", chrome, "compose")
        try:
            lab.wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and
                         r.get("inputType") == "insertCompositionText" and r.get("human") == "か")
            marked = True
        except RuntimeError:
            marked = False

        for app in (("chrome",) if gestures or standalone else ("chrome", "native")):
            with ExitStack() as target:
                native = out / "native.log"
                wid = chrome_wid
                if app == "native":
                    target.enter_context(lab.child(native, BIN, "native-fixture"))
                    wid = lab.wait_for(native, lambda r: r["kind"] == "native-ready")["wid"]
                host_log = out / (app + "-host.log")
                mode = "generic-chrome-gestures" if gestures else "generic-extra"
                if standalone:
                    launch = lab.invoke(out / "make-run.log", "make", "-C", RUNNER.parent / "generic", "run",
                                        f"WID={wid}", f"LOG={host_log.resolve()}",
                                        "FLAGS=--chrome-gestures --extra --selection-drag", timeout=30)
                    if launch:
                        raise RuntimeError(f"make run failed: {launch}")
                    ready = lab.wait_for(host_log, lambda r: r["kind"] in ("lab-ready", "permissions-required", "display-unavailable"))
                    if ready["kind"] != "lab-ready":
                        raise RuntimeError(str(ready))
                    pid = ready["pid"]
                    target.callback(os.kill, pid, signal.SIGTERM)
                    video = lab.wait_for(host_log, lambda r: r["kind"] in ("video-start", "video-error"))
                    if video["kind"] != "video-start" or not ready["display"] or ready["policy"] != 0 or ready["key"] or str(ready["front"]) != chrome:
                        raise RuntimeError(f"unexpected standalone state: {ready} {video}")
                    print(json.dumps(dict(standalone=ready, video=video)), flush=True)
                else:
                    policy = "pre-yield" if experiment == "key-yield" else "regular"
                    if experiment:
                        mode = "generic-chrome-zero-height" if experiment == "zero-height" else "generic-key-diagnostics"
                    pid = target.enter_context(lab.child(host_log, BIN, "host", policy, chrome, str(wid), mode)).pid
                    ready = lab.wait_for(host_log, lambda r: r["kind"] == "lab-ready")
                watch_log = out / (app + "-watch.log")
                park_test_cursor()
                target.enter_context(lab.child(watch_log, BIN, "watch", chrome, str(pid), "Parachute Takeover A"))
                lab.wait_for(watch_log, lambda r: r["kind"] == "watch" and r["aFocused"])
                bx, by, bw, bh = ready["content"]
                cases = CASES
                if standalone:
                    cases = CASES[:4] + (("chrome", "selection", "AXTextField", "Passenger", ""),) + CASES[4:7]
                if experiment:
                    cases = CASES[6:7] if experiment == "zero-height" else CASES[4:5]
                for target_app, operation, role, label, kind in cases:
                    if target_app != app:
                        continue
                    if gestures and operation not in ("drag", "scroll"):
                        continue
                    key = f"{app}-{operation}-{label.replace(' ', '-')}"
                    before = next((r["values"] for r in reversed(lab.rows(native)) if r["kind"] == "native-state"), None)
                    status = call(key + "-point", BIN, "probe-point", wid, role, label)
                    start = now()
                    if status == 0:
                        fx, fy = lab.rows(out / (key + "-point.log"))[-1]["fraction"]
                        post = "drag" if operation == "selection" else operation
                        if experiment in ("key-active", "key-yield"):
                            post = "activated-text"
                        status = call(key, BIN, "post", "pid", post, pid, bx + fx * bw, by + fy * bh, 0, chrome)
                    time.sleep(0.8 if standalone else 0.3)
                    rows = [r for r in (lab.rows(native) if app == "native" else page())
                            if r.get("received", r.get("t", 0)) >= start and r.get("role", "B") == "B"]
                    human = [r for r in page() if r["role"] == "A" and r["received"] >= start]
                    watch = [r for r in lab.rows(watch_log) if r["kind"] == "watch"]
                    baseline = next((r for r in reversed(watch) if r["t"] < start), {})
                    changed = {f: any(r[f] != baseline.get(f) for r in watch if r["t"] >= start)
                               for f in ("front", "focusedWindow", "aFocused", "x", "y", "z")}
                    events = [r for r in lab.rows(host_log) if r["t"] >= start]
                    result = dict(app=app, label=label, operation=operation, status=status,
                                  effect=effect(rows, app, label, kind, before), changed=changed,
                                  blur=any(r["kind"] == "blur" for r in human),
                                  relay=[r for r in events if r["kind"] in ("generic-relay", "generic-unsupported")])
                    if operation == "selection":
                        result["dom"] = [r["selection"] for r in rows if "selection" in r]
                        result["effect"] = any(lo < hi for lo, hi in result["dom"])
                        result["positions"] = [r["status"] for r in events if r["kind"] == "generic-selection-position"]
                    elif (gestures or standalone) and operation in ("drag", "scroll"):
                        field = "seat" if operation == "drag" else "scroll"
                        result["dom"] = sorted({r[field] for r in rows if field in r})
                    if standalone:
                        result["focusTitleUnavailable"] = sum(not r["focusedWindow"] for r in watch if r["t"] >= start)
                        result["videoFrames"] = sum(r["kind"] == "video-frame" and r["queued"] for r in events)
                    if experiment:
                        result["diagnostics"] = [r for r in events if r["kind"] in
                            ("generic-key-gate", "generic-scroll-destination", "app-did-active", "app-did-resign", "yield-before")]
                    results.append(result)
                    print(json.dumps(result), flush=True)

        confirm_time = now()
        if marked:
            call("ime-confirm", lab.BIN, "ime-key", chrome, "confirm")
            time.sleep(0.2)
        commits = [r for r in page() if r["role"] == "A" and r["kind"] == "compositionend"]
        print(json.dumps(dict(imePrepared=marked, imePreserved=marked and len(commits) == 1 and
                              commits[0]["received"] >= confirm_time and commits[0].get("compositionData") == "か")), flush=True)
        if gestures or standalone or experiment:
            return
        point_status = call("fallback-point", BIN, "probe-point", chrome_wid, "AXImage", "Canvas target")
        if not point_status:
            x, y = lab.rows(out / "fallback-point.log")[-1]["point"]
            for operation in ("click", "key"):
                start = now()
                status = call("fallback-" + operation, BIN, "post", "pid-fields", operation, chrome, x, y, chrome_wid, chrome)
                time.sleep(0.3)
                rows = [r for r in page() if r["received"] >= start]
                print(json.dumps(dict(fallback=operation, status=status,
                    a=[r["kind"] for r in rows if r["role"] == "A" and
                       (r["kind"] in ("blur", "click", "input") or r.get("testKey") == "7")],
                    b=[r["kind"] for r in rows if r["role"] == "B" and
                       (r["kind"] == "click-canvas" or r.get("testKey") == "7")])), flush=True)


if __name__ == "__main__":
    base = Path(sys.argv[1])
    base.mkdir()
    standalone = "--standalone" in sys.argv[2:]
    gestures = "--chrome-gestures" in sys.argv[2:]
    experiment = next((mode for mode in ("key-active", "key-yield", "zero-height") if f"--{mode}" in sys.argv[2:]), None)
    setup_fixture(standalone)
    for i in range(1, 2 if "--quick" in sys.argv[2:] else 4):
        try:
            lab.trial(base / str(i), lambda out, chrome: scenario(
                out, chrome, gestures or experiment == "zero-height", standalone, experiment), force=True)
        except RuntimeError as error:
            print(json.dumps(dict(attempt=i, setupFailure=str(error))), flush=True)
