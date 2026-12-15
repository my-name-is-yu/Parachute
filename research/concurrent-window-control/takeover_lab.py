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

from run import FIXTURE, PROBE, ROOT, child, invoke, records, spans, wait_for

BIN = ROOT / ".work/takeover"
CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
HTML = (ROOT / "takeover-fixture.html").read_bytes()
SPACE_PLACEMENT = ("space-only", "add-space", "preassign-ime", "virtual-edge")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path not in ("/trial?role=A", "/trial?role=B", "/trial?role=C", "/trial?role=B&seed=1",
                             "/trial?role=B&window=2", "/trial?role=B&window=3"):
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


def buffer_trial(out, pid, mode):
    with child(out / "watch.jsonl", BIN, "watch", pid):
        initial = wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch" and r["aFocused"])
        with child(out / "agent.jsonl", BIN, "buffer-keys", pid, mode) as agent:
            wait_for(out / "agent.jsonl", lambda r: r["kind"] in ("buffer-ready", "buffer-refused"))
            status = None
            human_status = None
            if agent.poll() is None:
                with child(out / "human.jsonl", BIN, "buffer-human", pid, mode.removesuffix("-copy")) as human:
                    agent.wait(timeout=6)
                    human_status = human.wait(timeout=6)
            status = agent.wait(timeout=6)
        time.sleep(0.25)
    logs = rows(out / "agent.jsonl")
    page = rows(out / "page.jsonl")
    start = next((r["t"] for r in logs if r["kind"] == "buffer-start"), 0)
    end = next((r for r in logs if r["kind"] == "buffer-end"), {})
    window = [r for r in rows(out / "watch.jsonl") if start <= r["t"] <= end.get("t", 0)]
    a, b = (max((r for r in page if r["role"] == role), key=lambda r: r["seq"]) for role in ("A", "B"))
    expected = ("123456" * 6)[:32]
    human_keys = [r for r in rows(out / "human.jsonl") if r["kind"] == "human-key"]
    a_inputs = sorted((r for r in page if r["role"] == "A" and r["kind"] == "input"), key=lambda r: r["seq"])
    a_exact = a["human"] == expected and [r["human"] for r in a_inputs] == [expected[:i] for i in range(1, 33)]
    latency = max((r["received"] - h["t"] for h, r in zip(human_keys, a_inputs)), default=0) if a_exact else None
    result = {"status": status, "humanStatus": human_status, "aText": a["human"], "aExactOrdered": a_exact,
              "bText": b["value"], "bExact": b["value"] == "789",
              "posted": end.get("posted"), "restored": end.get("restored"), "held": end.get("heldDown"),
              "replayed": end.get("replayedDown"), "maxQueueMs": end.get("maxQueueMs"),
              "maxHumanDeliveryMs": round(latency / 1e6, 3) if latency is not None else None,
              "aLostFocus": any(not r["aFocused"] for r in window),
              "focuses": sorted(set(r["focusedWindow"] for r in window)),
              "frontChanged": any(r["front"] != initial["front"] for r in window),
              "orderChanged": any(r["z"] != initial["z"] for r in window),
              "pointerChanged": any((r["x"], r["y"]) != (initial["x"], initial["y"]) for r in window)}
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(out.name, json.dumps(result), flush=True)


def behind_trial(out, pid, mode):
    identity = rows(out / "identify.jsonl")[-1]
    b = str(identity["b"])
    with ExitStack() as stack:
        stack.enter_context(child(out / "watch.jsonl", BIN, "watch", pid))
        initial = wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch" and r["aFocused"])
        human = stack.enter_context(child(out / "human.jsonl", BIN, "human", pid))
        start = wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-key" and r["i"] == 3)["t"]
        ax_status = capture_status = None
        try:
            placement_status = invoke(out / "placement.jsonl", BIN, "place-behind", pid, mode)
            placement = next((r for r in rows(out / "placement.jsonl") if r["kind"] == "behind-placement"), {})
            if placement_status == 0:
                capture = stack.enter_context(child(out / "capture.jsonl", BIN, "behind-capture", pid, b))
                ax_status = invoke(out / "agent.jsonl", BIN, "behind-ax", pid, b, timeout=5)
                capture_status = capture.wait(timeout=5)
        finally:
            restore_status = invoke(out / "restore.jsonl", BIN, "behind-restore", pid, b,
                                    *map(str, identity["bFrame"]))
        human_status = human.wait(timeout=6)
        time.sleep(0.2)
    human_end = rows(out / "human.jsonl")[-1]["t"]
    observe = [r for r in rows(out / "watch.jsonl") if start <= r["t"] <= human_end]
    page = rows(out / "page.jsonl")
    a, b = (max((r for r in page if r["role"] == role), key=lambda r: r["seq"]) for role in ("A", "B"))
    capture_rows = [r for r in rows(out / "capture.jsonl") if r["kind"] == "behind-capture"]
    hashes = set(r["hash"] for r in capture_rows if r["hash"] != "missing")
    end = next((r for r in rows(out / "restore.jsonl") if r["kind"] == "takeover-restore"), {})
    result = {"placementStatus": placement_status, "placement": placement.get("frame"),
              "visibleArea": placement.get("visibleArea"), "occluded": placement.get("occluded"),
              "axStatus": ax_status, "captureStatus": capture_status, "uniqueClockHashes": len(hashes),
              "capturesDuringInput": sum(start <= r["t"] <= human_end for r in capture_rows),
              "restored": restore_status == 0 and end.get("restored", False), "humanStatus": human_status,
              "aExact": a["human"] == "a" * 48, "aLostFocus": any(not r["aFocused"] for r in observe),
              "aBlur": any(r["role"] == "A" and r["kind"] == "blur" and start <= r["received"] <= human_end for r in page),
              "frontChanged": any(r["front"] != initial["front"] for r in observe),
              "pointerChanged": any((r["x"], r["y"]) != (initial["x"], initial["y"]) for r in observe),
              "bClick": b["clicks"], "bTextExact": b["value"] == " ".join(map(str, range(1, 51))),
              "bScrolled": b["maxScroll"] > 0 and b["scroll"] == b["maxScroll"]}
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(out.name, json.dumps(result), flush=True)


def mirror_trial(out, pid, mode):
    placement, route = mode.split("-")
    identity = rows(out / "identify.jsonl")[-1]
    b = str(identity["b"])
    status = None
    reason = None
    start = stop = 0
    display = None
    restored = placement != "occluded"
    with ExitStack() as stack:
        initial = {}
        try:
            if placement == "extended":
                stack.enter_context(child(out / "display.jsonl", ROOT / ".work/takeover-display"))
                display = wait_for(out / "display.jsonl", lambda r: r["kind"] == "virtual")["did"]
                time.sleep(0.5)
                if invoke(out / "extended-layout.jsonl", BIN, "layout", pid) != 0:
                    raise RuntimeError("cannot restore test layout after display attachment")
                verified = invoke(out / "extended-identify.jsonl", BIN, "identify", pid) == 0
                if not verified or rows(out / "extended-identify.jsonl")[-1]["bFrame"] != identity["bFrame"]:
                    raise RuntimeError("B geometry changed on display attachment")
            stack.enter_context(child(out / "watch.jsonl", BIN, "watch", pid))
            initial = wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch" and r["aFocused"])
            if placement == "occluded":
                placed = invoke(out / "placement.jsonl", BIN, "place-behind", pid, placement)
                if placed or not any(r.get("occluded") for r in rows(out / "placement.jsonl")):
                    raise RuntimeError("B occlusion not verified")
            with child(out / "mirror.jsonl", BIN, "mirror-panel", pid, b, *([str(display)] if display else [])) as mirror:
                ready = wait_for(out / "mirror.jsonl", lambda r: r["kind"] in ("mirror-ready", "mirror-stop"))
                if ready["kind"] != "mirror-ready":
                    raise RuntimeError(ready["reason"])
                with child(out / "human.jsonl", BIN, "human", pid) as human:
                    start = wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-key" and r["i"] >= 3)["t"]
                    status = invoke(out / "agent.jsonl", BIN, "mirror-drive", pid, str(mirror.pid),
                                    str(ready["wid"]), route, str(ready["x"]), str(ready["y"]))
                    human.wait(timeout=6)
                    stop = rows(out / "human.jsonl")[-1]["t"]
                    time.sleep(0.2)
        except (RuntimeError, subprocess.TimeoutExpired) as error:
            reason = str(error)
        finally:
            if placement == "occluded":
                restored = invoke(out / "restore.jsonl", BIN, "behind-restore", pid, b,
                                  *map(str, identity["bFrame"])) == 0
            elif placement == "inplace":
                unchanged = invoke(out / "after.jsonl", BIN, "identify", pid) == 0
                restored = unchanged and rows(out / "after.jsonl")[-1]["bFrame"] == identity["bFrame"]
    if display:
        released = invoke(out / "display-after.jsonl", BIN, "mirror-display-released", str(display)) == 0
        verified = invoke(out / "after.jsonl", BIN, "identify", pid) == 0
        unchanged = verified and rows(out / "after.jsonl")[-1]["bFrame"] == identity["bFrame"]
        if not unchanged:
            unchanged = invoke(out / "restore.jsonl", BIN, "behind-restore", pid, b,
                               *map(str, identity["bFrame"])) == 0
        restored = released and unchanged
    page = rows(out / "page.jsonl")
    a = max((r for r in page if r["role"] == "A"), key=lambda r: r["seq"])
    target = sorted((r for r in page if r["role"] == "B"), key=lambda r: r["seq"])
    b_page = target[-1]
    observed = [r for r in rows(out / "watch.jsonl") if initial.get("t", 0) <= r["t"] <= stop]
    humans = rows(out / "human.jsonl")
    started = next((r["t"] for r in humans if r["kind"] == "human-key"), 0)
    frames = {r["hash"] for r in rows(out / "mirror.jsonl") if r["kind"] == "mirror-frame" and start <= r["t"] <= stop}
    relays = [r for r in rows(out / "mirror.jsonl") if r["kind"] == "mirror-relay"]
    expected = {"click" if route == "ax" else "coordinate", "text", "scroll"}
    overlap = (len(relays) == 3 and {r["op"] for r in relays} == expected
               and all(started <= r["t"] <= stop and r["status"] == 0 for r in relays))
    changes = sum(r["front"] != int(pid) or not r["aFocused"] or r["z"] != initial["z"]
                  or (r["x"], r["y"]) != (initial["x"], initial["y"]) for r in observed)
    a_clicks = sum(r["role"] == "A" and r["kind"] == "click" and started <= r["received"] <= stop for r in page)
    clean = (len(observed) > 1 and not changes and a["human"] == "a" * 48 and a["focused"]
             and not a_clicks
             and not any(r["role"] == "A" and r["kind"] == "blur" and r["received"] >= initial["t"] for r in page))
    text = b_page["value"] == " ".join(map(str, range(1, 51)))
    scroll = b_page["maxScroll"] > 0 and b_page["scroll"] == b_page["maxScroll"]
    effects = [next((r["received"] for r in target if r[key] == value), 0)
               for key, value in (("clicks", 1), ("value", b_page["value"]), ("scroll", b_page["maxScroll"]))]
    overlap = overlap and all(started <= t <= stop for t in effects)
    passed = status == 0 and clean and overlap and restored and len(frames) >= 3 and text and scroll and b_page["clicks"] == 1
    result = {"passed": passed, "status": status, "reason": reason, "humanClean": clean,
              "anomalous": changes, "samples": len(observed), "overlap": overlap, "restored": restored, "aClicks": a_clicks,
              "clicks": b_page["clicks"], "textExact": text, "scrolled": scroll, "frames": len(frames),
              "extendedDisplay": display,
              "relays": [[r["op"], r["status"]] for r in relays]}
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(out.name, json.dumps(result), flush=True)


def ime_trial(out, pid, mode):
    if invoke(out / "source-before.jsonl", BIN, "ime-state") != 0:
        raise RuntimeError("cannot read original keyboard input source")
    previous = rows(out / "source-before.jsonl")[-1]
    b = str(rows(out / "identify.jsonl")[-1]["b"])
    ready = None
    marked = None
    restored = False
    reason = None
    try:
        with ExitStack() as stack:
            stack.enter_context(child(out / "watch.jsonl", BIN, "watch", pid))
            wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch" and r["aFocused"])
            if mode == "relay":
                mirror = stack.enter_context(child(out / "mirror.jsonl", BIN, "mirror-panel", pid, b))
                ready = wait_for(out / "mirror.jsonl", lambda r: r["kind"] in ("mirror-ready", "mirror-stop"))
                if ready["kind"] != "mirror-ready":
                    raise RuntimeError(ready["reason"])
            if invoke(out / "source-select.jsonl", BIN, "ime-select", pid) != 0:
                raise RuntimeError("Kotoeri selection did not verify")
            if invoke(out / "compose.jsonl", BIN, "ime-key", pid, "compose") != 0:
                raise RuntimeError("compose keys refused")
            marked = wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and r["kind"] == "input"
                              and r["eventTarget"] == "human" and r["inputType"] == "insertCompositionText"
                              and r["human"] == "か")
            if mode == "relay":
                if invoke(out / "agent.jsonl", BIN, "mirror-drive", pid, str(mirror.pid), str(ready["wid"]),
                          "ax", str(ready["x"]), str(ready["y"])) != 0:
                    raise RuntimeError("relay driver refused")
            else:
                time.sleep(0.45)
            if invoke(out / "confirm.jsonl", BIN, "ime-key", pid, "confirm") != 0:
                raise RuntimeError("confirm key refused")
            wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and r["kind"] == "compositionend")
            time.sleep(0.2)
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        reason = str(error)
    finally:
        restored = invoke(out / "source-after.jsonl", BIN, "ime-restore", previous["current"],
                          *("enabled" if previous[key] else "disabled" for key in ("parentEnabled", "paletteEnabled"))) == 0
    page = rows(out / "page.jsonl")
    a, b_page = (sorted((r for r in page if r["role"] == role), key=lambda r: r["seq"]) for role in ("A", "B"))
    confirm = next((r["t"] for r in rows(out / "confirm.jsonl") if r["kind"] == "ime-key"), 0)
    ending = [r for r in a if r["kind"] == "compositionend"]
    composed = (bool(marked) and any(r["kind"] == "compositionstart" and r["seq"] < marked["seq"] for r in a)
                and any(r.get("compositionData") == "か" and r["kind"] == "compositionupdate"
                        and r["seq"] < marked["seq"] for r in a))
    confirmed = (composed and len(ending) == 1 and ending[0].get("compositionData") == "か"
                 and confirm > marked["received"] and ending[0]["received"] >= confirm and a[-1]["human"] == "か")
    watch = [r for r in rows(out / "watch.jsonl")
             if marked and ending and marked["received"] <= r["t"] <= ending[-1]["received"]]
    clean = (len(watch) >= 2 and all(r["aFocused"] and r["z"] == watch[0]["z"]
                                    and (r["x"], r["y"]) == (watch[0]["x"], watch[0]["y"]) for r in watch)
             and not any(marked and r["seq"] >= marked["seq"] and r["kind"] in ("blur", "click") for r in a))
    relays = [r for r in rows(out / "mirror.jsonl") if r["kind"] == "mirror-relay"]
    destination = b_page[-1]
    relay_ok = (mode == "control" and not destination["clicks"] and not destination["value"]) or (
        mode == "relay" and bool(marked) and len(relays) == 3 and {r["op"] for r in relays} == {"click", "text", "scroll"}
        and all(r["status"] == 0 and marked["received"] <= r["t"] < confirm for r in relays)
        and destination["clicks"] == 1 and destination["value"] == " ".join(map(str, range(1, 51)))
        and destination["scroll"] == destination["maxScroll"] > 0)
    result = {"passed": not reason and confirmed and clean and relay_ok and restored, "reason": reason,
              "composed": composed, "confirmed": confirmed, "aText": a[-1]["human"], "clean": clean,
              "relay": relay_ok, "restored": restored, "samples": len(watch)}
    (out / "result.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(out.name, json.dumps(result, ensure_ascii=False), flush=True)
    if not restored:
        raise RuntimeError("input source restoration failed; aborting suite")


def background_ax(out, pid, mode):
    def call(name, *args, timeout=4):
        return invoke(out / f"{name}.jsonl", BIN, *args, timeout=timeout)

    identity = rows(out / "identify.jsonl")[-1]
    b = str(identity["b"])
    virtual = mode in ("fresh-virtual", "placement-restore")
    move = mode in ("ax", "sls", "straddle", "staged-ax", "staged-sls", "staged-cgs", "physical-pixel")
    menu = mode in ("new", "placement-restore", "placement-new-pixel")
    placed = {"occluded": False}
    if not virtual:
        placement = call("placement", "place-behind", pid, "occluded")
        placed = next(iter(rows(out / "placement.jsonl")), {})
        if placement or not placed.get("occluded") or not placed.get("aFocused") or not placed.get("visibleArea"):
            raise RuntimeError(f"B not covered on the main display: {placed}")
    if mode == "placement-new-pixel":
        display = str(rows(out.parent / "display.jsonl")[-1]["did"])
        if call("seed-pixel", "sweep-move", pid, display, "pixel"):
            raise RuntimeError("could not seed the one-pixel window")
    if mode == "preassign-ime":
        display = str(rows(out.parent / "display.jsonl")[-1]["did"])
        if call("preassign", "sweep-move", pid, display, "space-only"):
            raise RuntimeError("preassign call refused")
        placement = rows(out / "preassign.jsonl")[-1]
        if placement["destination"] not in placement["spaces"] or not placement["frameUnchanged"]:
            result = {"preassignedWithoutMove": False, "placement": placement}
            (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
            print(out.name, json.dumps(result), flush=True)
            return
    if call("source-before", "ime-state"):
        raise RuntimeError("could not read input source")
    previous = rows(out / "source-before.jsonl")[-1]
    result = {}
    marked = None
    operations = ["ax-parameters", "ax-replace", "press", "ax-japanese", "submit", "scroll"]
    if mode == "link":
        operations.append("ax-link")
    elif mode.startswith("fresh-"):
        operations = ["press"]
    elif mode != "editable":
        operations = [mode]
    try:
        with ExitStack() as stack:
            stack.enter_context(child(out / "watch.jsonl", BIN, "watch", pid))
            if mode in ("ax-link-local", "ax-link-web", "ax-omnibox-go", "ax-history-back"):
                log = out / "observer.jsonl"
                stack.enter_context(child(log, BIN, "observe-ime", pid))
                wait_for(log, lambda r: r["kind"] == "observer-ready")
            wait_for(out / "watch.jsonl", lambda r: r["aFocused"])
            if call("source-select", "ime-select", pid) or call("compose", "ime-key", pid, "compose"):
                raise RuntimeError("IME setup refused")
            marked = wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and r["kind"] == "input"
                              and r["inputType"] == "insertCompositionText" and r["human"] == "か")
            if move or mode in SPACE_PLACEMENT:
                display = rows(out.parent / "display.jsonl")[-1]["did"]
                result["move"] = call(mode, "sweep-move", pid, str(display),
                                      "ax" if mode == "preassign-ime" else mode, timeout=7)
                moved = rows(out / f"{mode}.jsonl")
                if mode == "add-space" and moved and moved[-1]["destination"] in moved[-1]["spaces"] and moved[-1]["aFocused"]:
                    result["fullMove"] = call("full-move", "sweep-move", pid, str(display), "ax")
                if mode == "straddle" and moved and 0 < moved[-1].get("virtualFraction", 0) < .5:
                    result["capture"] = call("straddle-capture", "fresh-capture", pid, str(display))
            elif menu:
                if mode in ("placement-restore", "placement-new-pixel"):
                    result["close"] = call("close", "close-fixture-b", pid)
                if not result.get("close"):
                    result["menu"] = call(mode, "placement-menu", pid,
                                          "restore" if mode == "placement-restore" else "new",
                                          *([display] if mode == "placement-new-pixel" else []))
            elif mode.startswith("fresh-"):
                display = rows(out.parent / "display.jsonl")[-1]["did"] if virtual else 0
                for stage in ("before", "after", "later"):
                    if stage == "after":
                        result["press"] = call("press", "inputs", pid, "press")
                        wait_for(out / "page.jsonl", lambda r: r["role"] == "B" and r["kind"] == "count")
                    result[stage] = call(stage, "fresh-capture", pid, str(display))
                    time.sleep(.22)
            elif mode in ("editable", "link"):
                with child(out / "capture.jsonl", BIN, "behind-capture", pid, b) as capture:
                    for op in operations[:-1]:
                        result[op] = call(op, "inputs", pid, op)
                        time.sleep(.17)
                    result["capture"] = capture.wait(timeout=5)
                result[operations[-1]] = call(operations[-1], "inputs", pid, operations[-1])
            else:
                for op in operations:
                    result[op] = call(op, "inputs", pid, op)
                    time.sleep(.17)
            time.sleep(.3)
            result["confirmStatus"] = call("confirm", "ime-key", pid, "confirm")
            if not result["confirmStatus"]:
                wait_for(out / "page.jsonl", lambda r: r["role"] == "A" and r["kind"] == "compositionend")
    except (RuntimeError, subprocess.SubprocessError) as error:
        result["error"] = str(error)
    finally:
        result["restored"] = call("source-after", "ime-restore", previous["current"],
                                  *("enabled" if previous[key] else "disabled"
                                    for key in ("parentEnabled", "paletteEnabled"))) == 0
    page = rows(out / "page.jsonl")
    steps = {op: [r for r in rows(out / f"{op}.jsonl") if r["kind"] == "input-step"] for op in operations}
    if marked:
        confirm = next((r["t"] for r in rows(out / "confirm.jsonl") if r["kind"] == "ime-key"), None)
        ending = [r for r in page if r["role"] == "A" and r["kind"] == "compositionend"]
        stop = confirm or time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
        a = [r for r in page if r["role"] == "A" and marked["received"] <= r["received"] < stop]
        watch = [r for r in rows(out / "watch.jsonl") if marked["received"] <= r["t"] < stop]
        result.update(
            aConfirmed=bool(confirm and len(ending) == 1 and ending[0]["received"] >= confirm
                            and ending[0]["compositionData"] == "か"),
            aDOMIntact=all(r["focused"] and r["active"] == "human" and r["human"] == "か"
                           and r["bounds"] == marked["bounds"] and r["kind"] not in ("blur", "compositionend")
                           for r in a),
            aNativeIntact=bool(watch) and all(r["aFocused"] and all(r[k] == watch[0][k]
                                             for k in ("x", "y", "z", "front", "aFrame")) for r in watch),
            samples=len(watch))
    last_b = max((r for r in page if r["role"] == "B"), key=lambda r: r["seq"])
    captures = [r for r in rows(out / "capture.jsonl") if r["kind"] == "behind-capture" and r["hash"] != "missing"]
    result.update(
        axStatuses={op: [r["status"] for r in entries if "status" in r] for op, entries in steps.items()},
        clicked=last_b["clicks"], text=last_b["value"],
        inputEvents=[{"value": r["value"], "type": r["inputType"], "trusted": r["trusted"]}
                     for r in page if r["role"] == "B" and r["kind"] == "input" and r["eventTarget"] == "value"],
        submitted=last_b["submissions"], scrolled=last_b["scroll"], maxScroll=last_b["maxScroll"],
        linkOpenedFromB=any(r["role"] == "C" and r["openerIsB"] for r in page),
        destination=[r for r in page if r["role"] == "C" and r["kind"] == "ready"],
        pixels={stage: {r["mode"]: [r["marker"], r["clock"]] for r in rows(out / f"{stage}.jsonl")
                        if r["kind"] == "fresh-capture"} for stage in ("before", "after", "later")}
        if mode.startswith("fresh-") else {},
        freshHashes=len({r["hash"] for r in captures}), occluded=placed["occluded"])
    (out / "result.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(out.name, json.dumps(result, ensure_ascii=False), flush=True)
    if not result["restored"]:
        raise RuntimeError("input source restoration failed; aborting suite")


def trial(out, command, force, enhanced=False, cover=False, display=None, history=False, extra_windows=0):
    out.mkdir()
    profile = ROOT / ".work" / f"takeover-chromium-{time.monotonic_ns()}"
    flags = ["--no-first-run", "--no-default-browser-check", "--disable-background-networking",
             f"--user-data-dir={profile}"]
    if force:
        flags += ["--force-renderer-accessibility"]
    try:
        with pages(out) as url, child(out / "chrome.log", CHROME, *flags,
                                      f"{url}?role=B" + ("&seed=1" if history else "")) as chrome:
            wait_for(out / "page.jsonl", lambda r: r["kind"] == "ready" and r["role"] == "B")
            if history:
                wait_for(out / "page.jsonl", lambda r: r["kind"] == "history-seeded")
            for number in range(2, extra_windows + 2):
                subprocess.run([CHROME, *flags, "--new-window", f"{url}?role=B&window={number}"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5, check=True)
                wait_for(out / "page.jsonl", lambda r: r["kind"] == "ready" and r.get("window") == str(number))
            subprocess.run([CHROME, *flags, "--new-window", f"{url}?role=A"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5, check=True)
            wait_for(out / "page.jsonl", lambda r: r["kind"] == "ready" and r["role"] == "A")
            pid = str(chrome.pid)
            if invoke(out / "layout.jsonl", BIN, "layout", pid, *(["cover"] if cover else [])) != 0:
                raise RuntimeError("layout failed")
            if display and invoke(out / "virtual-layout.jsonl", BIN, "layout-virtual-b", pid, str(display)) != 0:
                raise RuntimeError("virtual layout failed")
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
        elif mode == "key-control":
            status = invoke(out / "agent.jsonl", BIN, mode, pid, method)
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
    keys = [f"{r['role']}:{r['testKey']}" for r in page if r.get("testKey") not in (None, "other")]
    result = {"status": status, "aText": a.get("human", ""), "keys": keys,
              "b": {key: b.get(key) for key in ("clicks", "scroll", "value", "caret", "editable", "model",
                                                 "submissions", "shortcuts", "active", "focused")}}
    if mode == "enable":
        result["web"] = any(r.get("web") for r in agent)
    elif mode == "inputs":
        samples = [r for r in rows(out / "watch.jsonl") if agent and r["t"] >= agent[0]["t"]]
        result["aFocusMaintained"] = bool(samples) and all(r["aFocused"] for r in samples)
        if method in ("focused-selection", "editable-value"):
            selection = method == "focused-selection"
            field, value, model, expected = (("controlled", "controlled", "model", "st#art") if selection else
                                              ("editable", "editable", "editableModel", "head|#tail"))
            edits = [r for r in page if r["role"] == "B" and r["kind"] == "input" and r["eventTarget"] == field]
            a_inputs = sorted((r for r in page if r["role"] == "A" and r["kind"] == "input"), key=lambda r: r["seq"])
            expected_a = "a" * 48
            result.update(domChanged=b[value] == expected, modelChanged=b[model] == expected,
                          inputEvents=[{"inputType": r["inputType"], "trusted": r["trusted"]} for r in edits],
                          aInputExact=[r["human"] for r in a_inputs] == [expected_a[:i] for i in range(1, 49)],
                          aBlur=sum(r["role"] == "A" and r["kind"] == "blur" and r["received"] >= agent[0]["t"]
                                    for r in page) if agent else None)
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(out.name, json.dumps(result, ensure_ascii=False), flush=True)
    return status


def move_experiment(out, pid, method):
    with ExitStack() as stack:
        display = None
        if method not in ("ax-local", "display-add"):
            stack.enter_context(child(out / "display.jsonl", ROOT / ".work/takeover-display"))
            display = wait_for(out / "display.jsonl", lambda r: r["kind"] == "virtual")
            time.sleep(0.5)
            if invoke(out / "virtual-layout.jsonl", BIN, "layout", pid) != 0:
                raise RuntimeError("layout failed")
        if invoke(out / "preflight.jsonl", BIN, "identify", pid) != 0:
            raise RuntimeError("movement preflight failed")
        identity = rows(out / "preflight.jsonl")[-1]
        bx, by, bw, _ = identity["bFrame"]
        other = []
        if method == "ax-separate":
            stack.enter_context(child(out / "external.jsonl", FIXTURE, "A"))
            fixture = wait_for(out / "external.jsonl", lambda r: r["kind"] == "ready")
            wait_for(out / "external.jsonl", lambda r: r["kind"] == "ui" and r["key"])
            other = [str(fixture["pid"]), str(fixture["wid"])]
        stack.enter_context(child(out / "watch.jsonl", BIN, "move-watch", pid, *other))
        initial = wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch" and r["aFocused"])
        human = stack.enter_context(child(out / "human.jsonl", BIN, "human", pid, *other))
        begin = wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-key" and r["i"] == 3)
        coords = [bx - 70, by + 80] if method.startswith("ax-local") or display is None else [
            display["x"] + (display["width"] - bw) / 2, display["y"] + 45]
        route = "ax" if method.startswith("ax-") else "display-only" if method == "display-add" else method
        extra = [method.removeprefix("ax-")] if method in ("ax-restore-focus", "ax-restore-key", "ax-enforce-focus") else []
        try:
            if method == "display-add":
                stack.enter_context(child(out / "display.jsonl", ROOT / ".work/takeover-display"))
                wait_for(out / "display.jsonl", lambda r: r["kind"] == "virtual")
            status = invoke(out / "agent.jsonl", BIN, "move-probe", pid, route, *map(str, coords), *extra, timeout=5)
            human_status = human.wait(timeout=6)
            time.sleep(0.2)
        finally:
            logs = rows(out / "agent.jsonl")
            start = next((r for r in logs if r["kind"] == "move-probe-start"), {})
            end = next((r for r in logs if r["kind"] == "move-probe-end"), {})
            if start and start.get("bCG") != end.get("bCG"):
                invoke(out / "restore-fallback.jsonl", BIN, "restore", pid, str(identity["b"]),
                       *map(str, identity["bFrame"]), timeout=4)
    agent = rows(out / "agent.jsonl")
    human = rows(out / "human.jsonl")
    watch = [r for r in rows(out / "watch.jsonl") if r["t"] >= begin["t"]]
    settled = next(r for r in agent if r["kind"] == "move-probe-settled")
    end = next(r for r in agent if r["kind"] == "move-probe-end")
    first_bad = next((r for r in watch if not r["aFocused"]), {})
    a = None
    if other:
        a = next(r for r in reversed(rows(out / "external.jsonl")) if r["kind"] == "ui")
    else:
        a = max((r for r in rows(out / "page.jsonl") if r["role"] == "A"), key=lambda r: r["seq"])
    result = {"method": method, "status": status, "moveStatus": settled["status"], "aFocusedAtSettle": settled["aFocused"],
              "aObservedKeyLoss": bool(first_bad), "bFocusAtFirstLoss": first_bad.get("focusedWindow") == "B",
              "aKeys": sum(r["kind"] == "human-key" for r in human), "aReceived": len(a.get("human", a.get("value", ""))),
              "humanStatus": human_status, "frontChanged": any(r["front"] != initial["front"] for r in watch),
              "pointerChanged": any((r["x"], r["y"]) != (initial["x"], initial["y"]) for r in watch),
              "orderChanged": any(r["z"] != initial["z"] for r in watch),
              "maxGapMs": round(max((r["t"] - l["t"] for l, r in zip(watch, watch[1:])), default=0) / 1e6, 3),
              "observedKeyLossMs": spans(watch, lambda r: not r["aFocused"]),
              "bOriginal": start["bCG"], "bAtSettle": settled["bCG"], "bRestored": end["bCG"] == start["bCG"]}
    if other:
        result["aFocusedAtSettle"] = min(watch, key=lambda r: abs(r["t"] - settled["t"]))["aFocused"]
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(out.name, json.dumps(result), flush=True)


def space_move_trial(out, pid, display, method):
    status = None
    reason = None
    try:
        with child(out / "watch.jsonl", BIN, "watch", pid):
            wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch" and r["aFocused"])
            with child(out / "human.jsonl", BIN, "human", pid) as human:
                wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-key" and r["i"] >= 3)
                wid = rows(out / "identify.jsonl")[-1]["b"]
                status = invoke(out / "agent.jsonl", BIN, "space-move", pid, str(wid), str(display["did"]), method)
                human.wait(timeout=6)
                time.sleep(0.2)
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        reason = str(error)
    identity = rows(out / "identify.jsonl")[-1]
    snapshots = {r["stage"]: r for r in rows(out / "agent.jsonl") if r["kind"] == "space-move"}
    start = snapshots.get("start", {})
    ended = snapshots.get("restored", {})
    settled = snapshots.get("settled", {})
    if not ended or ended.get("bFrame") != identity["bFrame"]:
        invoke(out / "restore-fallback.jsonl", BIN, "restore", pid, str(identity["b"]),
               *map(str, identity["bFrame"]))
    ax_restored = invoke(out / "after.jsonl", BIN, "identify", pid) == 0
    after = rows(out / "after.jsonl")[-1]
    first = next((r for r in snapshots.values() if r.get("bSpaces") != start.get("bSpaces") or not r["aFocused"]), {})
    a = sorted((r for r in rows(out / "page.jsonl") if r["role"] == "A"), key=lambda r: r["seq"])
    fx, fy, fw, fh = settled.get("bFrame") or [0, 0, 0, 0]
    reached = (display["x"] <= fx < fx + fw <= display["x"] + display["width"]
               and display["y"] <= fy < fy + fh <= display["y"] + display["height"])
    result = {"status": status, "reason": reason, "aText": a[-1]["human"],
              "aBlur": sum(r["kind"] == "blur" and r["received"] >= start.get("t", 0) for r in a),
              "reached": reached, "source": start.get("bSpaces"), "spaceAtPreassign": snapshots.get("preassign", {}).get("bSpaces"),
              "spaceAtSettle": settled.get("bSpaces"), "firstTransition": first.get("stage"),
              "aFocusedAtSettle": settled.get("aFocused"),
              "restored": ax_restored and after.get("b") == identity["b"] and after.get("bFrame") == identity["bFrame"],
              "spaceRestored": bool(start) and ended.get("bSpaces") == start.get("bSpaces")}
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(out.name, json.dumps(result), flush=True)


def space_moves(out, methods, reps, enhanced, force, shared):
    display = None
    try:
        with child(out / "display.jsonl", ROOT / ".work/takeover-display", "240"):
            display = wait_for(out / "display.jsonl", lambda r: r["kind"] == "virtual")
            time.sleep(0.5)
            if invoke(out / "topology.jsonl", BIN, "display-spaces") != 0:
                raise RuntimeError("cannot query managed display Spaces")
            topology = rows(out / "topology.jsonl")[-1]
            displays = topology["displays"]
            separate = topology["separate"]
            current = {item["current"] for item in displays}
            if not current or 0 in current or separate != (len(current) >= 2) or shared == separate:
                print("space-moves refused: topology does not match requested regime", topology, flush=True)
                return
            for method in methods:
                for i in range(reps):
                    path = out / f"{method}-{i + 1}"
                    try:
                        trial(path, lambda p, pid: space_move_trial(p, pid, display, method), force, enhanced)
                    except (RuntimeError, subprocess.TimeoutExpired) as error:
                        (path / "result.json").write_text(json.dumps({"setupFailure": str(error)}) + "\n")
                        print(path.name, "setup failure:", error, flush=True)
    finally:
        if display:
            invoke(out / "display-after.jsonl", BIN, "mirror-display-released", str(display["did"]))


def appkit_move(out):
    out.mkdir()
    with ExitStack() as stack:
        def launch(log, *cmd):
            return stack.enter_context(child(out / log, *cmd))
        launch("display.jsonl", ROOT / ".work/takeover-display")
        display = wait_for(out / "display.jsonl", lambda r: r["kind"] == "virtual")
        launch("fixture.jsonl", FIXTURE, "same")
        ready = {role: wait_for(out / "fixture.jsonl", lambda r: r["kind"] == "ready" and r["role"] == role)
                 for role in ("A", "B")}
        a, b = ready["A"], ready["B"]
        wait_for(out / "fixture.jsonl", lambda r: r["kind"] == "ui" and r["role"] == "A" and r["key"])
        launch("watch.jsonl", PROBE, "observe", str(a["wid"]), str(b["wid"]), "5")
        wait_for(out / "watch.jsonl", lambda r: r["kind"] == "sample")
        human = launch("human.jsonl", PROBE, "human", str(a["pid"]), str(a["wid"]), str(b["wid"]), *map(str, a["entry"]))
        first = wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-send")
        time.sleep(.15)
        dest = [display["x"] + 100, display["y"] + 100]
        def move(log, target):
            return invoke(out / log, ROOT / ".work/display-probe", "move", str(b["pid"]), str(b["wid"]), *map(str, target))
        try:
            status = move("move.jsonl", dest)
            time.sleep(.2)
            dx, dy = (dest[i] - b["frame"][i] for i in range(2))
            invoke(out / "moved.jsonl", ROOT / ".work/display-probe", "capture", str(b["pid"]), str(b["wid"]),
                   str(b["clock"][0] + dx), str(b["clock"][1] + dy), timeout=8)
        finally:
            move("restore.jsonl", b["frame"][:2])
        invoke(out / "restored.jsonl", ROOT / ".work/display-probe", "capture", str(b["pid"]), str(b["wid"]),
               *map(str, b["clock"]), timeout=8)
        human_status = human.wait(timeout=5)
    trace = rows(out / "fixture.jsonl")
    typing = [r for r in rows(out / "human.jsonl") if r.get("event") == 10]
    a_states = [r for r in trace if r["kind"] == "ui" and r["role"] == "A"]
    b_states = [r for r in trace if r["kind"] == "ui" and r["role"] == "B"]
    moved = next((r for r in rows(out / "moved.jsonl") if r["kind"] == "capture"), {})
    restored = next((r for r in rows(out / "restored.jsonl") if r["kind"] == "capture"), {})
    result = {"status": status, "humanStatus": human_status, "aTyped": len(typing),
              "aReceived": len(a_states[-1]["value"]), "aLostKey": any(not r["key"] for r in a_states if r["t"] > first["t"]),
              "bGainedKey": any(r["key"] for r in b_states if r["t"] > first["t"]),
              "moved": [moved.get("x"), moved.get("y")] == dest,
              "restored": [restored.get("x"), restored.get("y")] == b["frame"][:2]}
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(out.name, json.dumps(result), flush=True)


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
                                                       "focused-selection", "editable-value",
                                                       "key", "key-fields", "tap-listen", "tap-rewrite",
                                                       "cua", "cua-no-focus", "cua-no-primer", "focus-key", "make-key",
                                                       "submit", "field-confirm", "tab-focus", "enter", "tab", "shortcut", "ax-japanese"])
    parser.add_argument("--key-control", nargs="+", choices=["enter", "tab", "shortcut"])
    parser.add_argument("--buffer-keys", nargs="+", choices=["forced", "idle", "forced-copy", "idle-copy"])
    parser.add_argument("--behind", nargs="+", choices=["occluded", "offscreen"])
    parser.add_argument("--mirror", nargs="+", choices=["inplace-ax", "inplace-pid", "inplace-point",
                                                      "occluded-ax", "occluded-pid", "occluded-point",
                                                      "extended-ax", "extended-pid"])
    parser.add_argument("--takeover", type=int, metavar="REPS")
    parser.add_argument("--move-probe", nargs="+", choices=["display-only", "display-add", "ax-local", "ax-local-with-display",
                                                           "ax-cross", "ax-separate", "ax-restore-focus", "ax-restore-key", "ax-enforce-focus",
                                                           "sl", "cgs", "appkit"])
    parser.add_argument("--space-moves", nargs="+", choices=["jump", "step", "preassign"])
    parser.add_argument("--shared-space", action="store_true")
    parser.add_argument("--ime", nargs="+", choices=["control", "relay"])
    parser.add_argument("--background-ax", choices=("editable", "link", "fresh-main", "fresh-virtual",
                                                   "ax-link-local", "ax-link-unfocus", "ax-link-menu", "ax-omnibox-inventory",
                                                   "ax-link-web", "ax-omnibox-go", "ax-history-back",
                                                   "ax", "sls", "straddle", "new", "placement-restore",
                                                   "placement-new-pixel", "staged-ax", "staged-sls",
                                                   "staged-cgs", "physical-pixel") + SPACE_PLACEMENT)
    parser.add_argument("--reps", type=int, default=1)
    parser.add_argument("--virtual", action="store_true")
    parser.add_argument("--experiment-active-move", action="store_true")
    parser.add_argument("--expect-handoff", action="store_true")
    parser.add_argument("--force-ax", action="store_true")
    parser.add_argument("--runtime-ax", action="store_true")
    parser.add_argument("--allow-synthetic-hid", action="store_true")
    args = parser.parse_args()
    modes = (args.inputs, args.takeover, args.move_probe, args.key_control, args.buffer_keys, args.behind, args.mirror,
             args.space_moves, args.ime, args.background_ax)
    if sum(mode is not None for mode in (*modes, args.enable)) != 1:
        parser.error("choose exactly one experiment")
    if any(mode is not None for mode in modes) and not args.allow_synthetic_hid:
        parser.error("input trials require --allow-synthetic-hid on an idle test desktop")
    if (args.takeover is not None and args.takeover < 1) or args.reps < 1:
        parser.error("REPS must be positive")
    if (args.virtual or args.expect_handoff) and args.takeover is None:
        parser.error("--virtual and --expect-handoff require --takeover")
    if args.experiment_active_move and (not args.virtual or args.expect_handoff):
        parser.error("--experiment-active-move requires --virtual without --expect-handoff")
    if args.runtime_ax and (args.force_ax or args.enable):
        parser.error("--runtime-ax is a separate normal-launch condition")
    if args.background_ax and not args.runtime_ax:
        parser.error("--background-ax requires --runtime-ax")
    if args.shared_space and (not args.space_moves or "preassign" in args.space_moves):
        parser.error("--shared-space requires --space-moves without preassign")
    args.out.mkdir(parents=True, exist_ok=False)
    if args.background_ax:
        with ExitStack() as stack:
            display = None
            if args.background_ax in ("fresh-virtual", "ax", "sls", "straddle", "new", "placement-restore",
                                      "placement-new-pixel", "staged-ax", "staged-sls", "staged-cgs", "physical-pixel") + SPACE_PLACEMENT:
                log = args.out / "display.jsonl"
                stack.enter_context(child(log, ROOT / ".work/takeover-display", "--persistent"))
                display = wait_for(log, lambda r: r["kind"] == "virtual")["did"]
            for i in range(args.reps):
                trial(args.out / f"background-ax-{i + 1}", lambda out, pid: background_ax(out, pid, args.background_ax),
                      args.force_ax, args.runtime_ax, cover=True,
                      display=display if args.background_ax in ("fresh-virtual", "placement-restore") else None,
                      history=args.background_ax == "ax-history-back")
    if args.space_moves:
        space_moves(args.out, args.space_moves, args.reps, args.runtime_ax, args.force_ax, args.shared_space)
    for method in args.ime or []:
        for i in range(args.reps):
            trial(args.out / f"{method}-{i + 1}", lambda out, pid: ime_trial(out, pid, method),
                  args.force_ax, args.runtime_ax)
    for method in args.buffer_keys or []:
        for i in range(args.reps):
            trial(args.out / f"{method}-{i + 1}", lambda out, pid: buffer_trial(out, pid, method), args.force_ax, args.runtime_ax)
    for method in args.behind or []:
        for i in range(args.reps):
            trial(args.out / f"{method}-{i + 1}", lambda out, pid: behind_trial(out, pid, method),
                  args.force_ax, args.runtime_ax, cover=method == "occluded")
    for method in args.mirror or []:
        for i in range(args.reps):
            trial(args.out / f"{method}-{i + 1}", lambda out, pid: mirror_trial(out, pid, method),
                  args.force_ax, args.runtime_ax, cover=method.startswith("occluded-"))
    for mode, methods in (("enable", args.enable), ("inputs", args.inputs), ("key-control", args.key_control)):
        for method in methods or []:
            for i in range(args.reps):
                name = method if args.reps == 1 else f"{method}-{i + 1}"
                trial(args.out / name, lambda out, pid: experiment(out, pid, mode, method), args.force_ax, args.runtime_ax)
    for method in args.move_probe or []:
        for i in range(args.reps):
            out = args.out / f"{method}-{i + 1}"
            if method == "appkit":
                appkit_move(out)
            else:
                trial(out, lambda run_out, pid: move_experiment(run_out, pid, method), args.force_ax, args.runtime_ax)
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
