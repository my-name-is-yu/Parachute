import argparse
from pathlib import Path
import subprocess
import uuid

from harness import continuity, emit, engine, find_node, human_fixture, page, read_log, wait_for, window
from phase2 import CHROME


def trial(out, variant, operation, target, element, log, events):
    journal = out / "journal"
    journal.mkdir(mode=0o700)
    inspection = engine(journal, target, "inspect")
    node = find_node(inspection, element["role"], element.get("name"))
    emit(f"{variant}/range-capabilities", outcome=inspection["outcome"], node=node)

    def mutate(op, required_range, request_id=None, **fields):
        start, before = len(read_log(log)), len(events)
        response = engine(journal, target, op, id=request_id or str(uuid.uuid4()),
                          element=element, selection=required_range, **fields)
        notices = read_log(log)[start:]
        emit(f"{variant}/{op}", engine=response, human=continuity(notices),
             internal=events[before:] + [row for row in notices if row["event"].startswith("model-")])
        return response

    span = {"location": 1, "length": 2}
    if operation == "selected":
        selected = mutate("selectText", span)
        if variant == "appkit":
            assert selected["outcome"] == "observed", selected
        if selected["outcome"] not in {"observed", "alreadySatisfied"}:
            emit(f"{variant}/replaceSelectedText", setup="selection was not verified without interference; not sent")
            return
        if variant == "chrome" and node and "AXSelectedText" in node["writable"]:
            refused = mutate("replaceSelectedText", {"location": 0, "length": 1}, text="雪😀")
            assert refused["reason"] == "current selection does not match requested text range", refused
        request_id = str(uuid.uuid4())
        result = mutate("replaceSelectedText", span, request_id, text="雪😀")
        if variant == "appkit":
            assert result["outcome"] == "observed" and result["effectObserved"], result
        if result.get("route") == "AXSelectedText":
            replay = mutate("replaceSelectedText", span, request_id, text="雪😀")
            assert replay["outcome"] == "duplicate", replay
    else:
        mutate("replaceRangeWithText", span, text="雪😀")


def run(out, variant, operation):
    human_log = out / "human.jsonl"
    if variant == "appkit":
        with human_fixture(human_log, "eventprobe") as (_, ready, marked):
            if ready and marked:
                trial(out, variant, operation, {"pid": ready["pid"], "windowID": ready["target"]},
                      {"role": "AXTextArea"}, human_log, [])
            else:
                emit(variant, setup="fixture mark or windows unavailable")
        return

    with page() as (url, events, _):
        proc = None
        try:
            if variant == "chrome":
                owner, title = "Google Chrome", "Universal Control Canvas"
                proc = subprocess.Popen([CHROME, f"--user-data-dir={out / 'profile'}", "--no-first-run",
                                         "--force-renderer-accessibility=complete", url],
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            elif variant == "safari":
                owner, title = "Safari", "Universal Control Canvas"
                subprocess.run(["open", "-a", owner, url], check=True, timeout=10)
            else:
                owner, title = "TextEdit", f"Parachute Range {uuid.uuid4().hex[:8]}"
                file = out / f"{title}.txt"
                file.write_text("seed\n")
                subprocess.run(["open", "-a", owner, file], check=True, timeout=10)

            target = wait_for(lambda: window(owner, title), 15)
            if not target or (variant != "textedit" and not wait_for(lambda: any(e["event"] == "ready" for e in events))):
                emit(variant, setup="unique target window or fixture page unavailable")
                return
            with human_fixture(human_log, "appkit") as (_, _, marked):
                if not marked:
                    emit(variant, setup="human mark unavailable")
                    return
                element = {"role": "AXTextArea"} if variant == "textedit" else {"role": "AXTextField", "name": "Editor"}
                trial(out, variant, operation, target, element, human_log, events)
        finally:
            if proc is not None and proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("variant", choices=["appkit", "chrome", "safari", "textedit"])
    parser.add_argument("operation", choices=["selected", "range"])
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir()
    run(output, args.variant, args.operation)
