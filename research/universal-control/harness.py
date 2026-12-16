import argparse
import hashlib
import http.server
import json
from pathlib import Path
from queue import Queue, Empty
import subprocess
import threading
import time
import uuid
from contextlib import contextmanager


ROOT = Path(__file__).resolve().parent
WORK = ROOT / ".work"


def read_log(path):
    lines = path.read_text().splitlines()
    records = []
    for line in lines:
        try:
            records.append(json.loads(line))
        except json.JSONDecodeError:
            pass
    return records


def wait_for(find, seconds=8):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        value = find()
        if value:
            return value
        time.sleep(0.05)
    return None


def emit(case, **info):
    result = {"case": case, **info}
    print(json.dumps(result, sort_keys=True), flush=True)
    return result


def engine(journal, target, operation, **fields):
    request = dict(target=target, operation=operation, **fields)
    result = subprocess.check_output(
        [WORK / "control", journal], text=True, input=json.dumps(request) + "\n", timeout=15
    )
    return json.loads(result)


def find_node(inspection, role, name=None):
    matches = [n for n in inspection.get("nodes", []) if n["role"] == role
               and (name is None or name in n["name"].split(" | "))]
    return matches[0] if len(matches) == 1 else None


def window(owner, title):
    rows = json.loads(subprocess.check_output([WORK / "control", "--windows"], timeout=5))
    matching = [row for row in rows if row.get("kCGWindowOwnerName") == owner
                and title in row.get("kCGWindowName", "")]
    if len(matching) == 1:
        return {"pid": matching[0]["kCGWindowOwnerPID"], "windowID": matching[0]["kCGWindowNumber"]}
    return None


def capture(target, path):
    result = subprocess.run(["screencapture", "-x", "-o", f"-l{target['windowID']}", path],
                            capture_output=True, timeout=5)
    return hashlib.sha256(path.read_bytes()).hexdigest() if result.returncode == 0 and path.exists() else None


@contextmanager
def human_fixture(log, variant):
    with log.open("w") as file:
        proc = subprocess.Popen([WORK / "fixture", variant], stdin=subprocess.PIPE, stdout=file, stderr=file)
        try:
            ready = wait_for(lambda: next((row for row in read_log(log) if row["event"] == "windows"), None))
            marked = wait_for(lambda: any(row["event"] == "human" and row["active"] and row["key"] and row["marked"]
                                          for row in read_log(log)))
            yield proc, ready, marked
        finally:
            proc.terminate()
            proc.wait(timeout=5)


def continuity(records):
    human = [row for row in records if row["event"] == "human"]
    interruptions = [row["event"] for row in records if row["event"] in {"resign-key", "resign-active"}
                     or (row["event"] == "human-unmark" and row["hadMark"])]
    return dict(markedSamples=sum(row["marked"] for row in human), samples=len(human), interruptions=interruptions,
                preserved=bool(human) and not interruptions and
                all(row["marked"] and row["key"] and row["active"] and row["responder"] for row in human))


def native(output, variant, journal):
    log = output / f"{variant}.jsonl"
    with human_fixture(log, variant) as (proc, ready, marked):
        if not ready or not marked:
            return [emit(variant, outcome="setup failure", windows=ready is not None, marked=bool(marked))]
        target = {"pid": ready["pid"], "windowID": ready["target"]}
        inspection = engine(journal, target, "inspect")
        (output / f"{variant}-ax.json").write_text(json.dumps(inspection, indent=2))
        button = find_node(inspection, "AXButton", "Count")
        if not button:
            return [emit(variant, outcome="setup failure", inspection=inspection["outcome"])]
        pixel_a = capture(target, output / f"{variant}-before.png")
        pixel_control = capture(target, output / f"{variant}-idle.png")
        trials = []
        for label, operation, fields in [
            ("click-name", "click", {"element": {"role": "AXButton", "name": "Count"},
                                     "expect": {"element": {"name": "Counter"}, "value": "1"}}),
            ("click-coordinate", "click", {"element": {"x": button["x"], "y": button["y"]}}),
            ("replace-text", "replaceText", {"element": {"role": "AXTextField", "name": "Editor"}, "text": "雪😀"}),
            ("select-text", "selectText",
             {"element": {"role": "AXTextField", "name": "Editor"}, "selection": {"location": 1, "length": 2}}),
        ]:
            start = len(read_log(log))
            request_id = str(uuid.uuid4())
            response = engine(journal, target, operation, id=request_id, **fields)
            if label in {"click-name", "click-coordinate"}:
                replay = engine(journal, target, operation, id=request_id, **fields)
            else:
                replay = None
            if label == "click-name":
                pixel_b = capture(target, output / f"{variant}-after.png")
                pixels = dict(idleStable=pixel_a == pixel_control if pixel_a and pixel_control else None,
                              changed=pixel_control != pixel_b if pixel_control and pixel_b else None)
            else:
                pixels = None
            records = read_log(log)[start:]
            events = [row for row in records if row["event"].startswith(("model-", "storage-"))]
            trials.append(emit(f"{variant}/{label}", target=target, engine=response, replay=replay,
                               human=continuity(records), internal=events, pixels=pixels))
        if variant == "appkit":
            request_id = str(uuid.uuid4())
            for operation, required in [
                ("hover", {"pointer", "buttons", "tracking"}),
                ("drag", {"pointer", "buttons", "keyWindow", "tracking"}),
                ("composeText", {"keyWindow", "responder", "composition"}),
            ]:
                reply = engine(journal, target, operation, id=request_id)
                assert reply["outcome"] == "refused" and "route" not in reply, reply
                assert reply["virtualizedReceiverAvailable"] is False, reply
                assert set(reply["requiredReceiverState"]) == required, reply
            assert not (journal / request_id.upper()).exists()
            emit("appkit/state-policy", outcome="passed")
            start = len(read_log(log))
            proc.stdin.write(b"drag\n")
            proc.stdin.flush()
            events = wait_for(lambda: [row for row in read_log(log)[start:] if row["event"] == "scoped-drag"])
            time.sleep(0.12)
            trials.append(emit("appkit/scoped-drag", target=target, samples=events or [],
                               human=continuity(read_log(log)[start:])))
        return trials


@contextmanager
def page():
    events = []
    commands = Queue()
    base = f"/{uuid.uuid4().hex}/"

    class FixtureServer(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == base + "commands":
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                try:
                    while True:
                        try:
                            command = commands.get(timeout=2)
                            self.wfile.write(f"data: {json.dumps(command)}\n\n".encode())
                        except Empty:
                            self.wfile.write(b": keepalive\n\n")
                        self.wfile.flush()
                except (BrokenPipeError, ConnectionResetError):
                    pass
                return
            if self.path.split("?")[0] != base:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write((ROOT / "canvas.html").read_bytes())

        def do_POST(self):
            if self.path != base + "event":
                self.send_error(404)
                return
            event = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            events.append(event)
            self.send_response(204)
            self.end_headers()

        def log_message(self, format, *args):
            pass

    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), FixtureServer) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}{base}", events, commands
        finally:
            server.shutdown()


def stock(output, variant, journal):
    with page() as (url, events, commands):
        proc = None
        suffix = uuid.uuid4().hex[:8]
        try:
            if variant == "chrome":
                owner = "Google Chrome"
                url += "?cooperative"
                proc = subprocess.Popen(
                    ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                     f"--user-data-dir={output / 'chrome-profile'}", "--no-first-run", url],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                )
            else:
                owner = {"safari": "Safari", "textedit": "TextEdit", "finder": "Finder"}[variant]
                if variant == "textedit":
                    item = output / f"Universal Control Draft {suffix}.txt"
                    item.write_text("Synthetic draft\n")
                elif variant == "finder":
                    item = output / f"Universal Control Test Files {suffix}"
                    item.mkdir()
                    (item / "Synthetic.txt").write_text("Synthetic data\n")
                else:
                    item = url
                subprocess.run(["open", "-a", owner, item], check=True, timeout=10)
            title = "Universal Control Canvas" if variant in {"chrome", "safari"} else item.stem
            target = wait_for(lambda: window(owner, title), 12)
            if not target:
                emit(variant, outcome="setup failure: target window not found")
                return
            with human_fixture(output / f"{variant}.jsonl", "appkit") as (_, _, marked):
                if not marked:
                    emit(variant, outcome="setup failure: human marked text not established")
                    return
                inspection = engine(journal, target, "inspect")
                (output / f"{variant}-ax.json").write_text(json.dumps(inspection, indent=2))
                if variant in {"safari", "chrome"}:
                    button = find_node(inspection, "AXButton", "Count")
                    element = {"role": "AXButton", "name": "Count"}
                    if button:
                        element = {"x": button["x"], "y": button["y"]}
                    ops = [("click", {"element": element}),
                           ("replaceText", {"element": {"role": "AXTextField", "name": "Editor"}, "text": "雪😀"}),
                           ("click", {"element": {"role": "AXImage", "name": "Canvas"}})]
                elif variant == "textedit":
                    ops = [("replaceText", {"element": {"role": "AXTextArea"}, "text": "Background synthetic draft."})]
                else:
                    ops = [("click", {"element": {"name": "Synthetic.txt"}})]
                for operation, fields in ops:
                    log = output / f"{variant}.jsonl"
                    start = len(read_log(log))
                    initial_events = len(events)
                    response = engine(journal, target, operation, id=str(uuid.uuid4()), **fields)
                    emit(variant, operation=operation, target=target, request=fields, engine=response,
                         human=continuity(read_log(log)[start:]), internal=events[initial_events:],
                         roles=sorted({node["role"] for node in inspection.get("nodes", [])}))
                if variant == "chrome":
                    log = output / "chrome.jsonl"
                    for sequence, buttons in enumerate([0, 1], start=1):
                        start = len(read_log(log))
                        initial_events = len(events)
                        commands.put({"sequence": sequence, "buttons": buttons})
                        completion = wait_for(lambda: next(
                            (event for event in events if event.get("sequence") == sequence), None), 5)
                        sample = events[initial_events:]
                        moves = wait_for(lambda: [
                            event for event in events[initial_events:] if event["event"] == "mousemove"
                        ] if sum(event["event"] == "mousemove" for event in events[initial_events:]) == 2 else None, 2)
                        emit("chrome/renderer-scope", target=target, buttons=buttons, complete=completion,
                             human=continuity(read_log(log)[start:]), internal=moves or sample)
        finally:
            if proc is not None:
                proc.terminate()
                proc.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("variants", nargs="*", default=["appkit", "swiftui"])
    parser.add_argument("--assert-native", action="store_true")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir()
    journal = output / "journal"
    journal.mkdir(mode=0o700)
    for variant in args.variants:
        if variant in {"appkit", "swiftui"}:
            records = native(output, variant, journal)
            if args.assert_native:
                assert len(records) == (5 if variant == "appkit" else 4), records
                for count, record in enumerate(records[:2], start=1):
                    assert record["replay"]["outcome"] == "duplicate", record
                    assert [event["value"] for event in record["internal"] if event["event"] == "model-count"] == [count], record
                    assert record["human"]["preserved"], record
                assert records[1]["engine"]["outcome"] == "unknown", records[1]
                if variant == "appkit":
                    strokes = records[-1]["samples"]
                    assert {event["policy"]: event["painted"] for event in strokes} == {"local": True, "global": False}, strokes
                    assert all(not event["globalHeld"] for event in strokes), strokes
                    assert records[-1]["human"]["preserved"], records[-1]
                emit(f"{variant}/assertions", outcome="passed")
        elif variant in {"chrome", "safari", "finder", "textedit"}:
            stock(output, variant, journal)
        else:
            parser.error(f"unknown variant: {variant}")


if __name__ == "__main__":
    main()
