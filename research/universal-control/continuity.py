import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import subprocess
import time
import uuid

from harness import WORK, emit, engine, find_node, page, read_log, wait_for, window


@contextmanager
def fixture(path, mode, *, mouse=False):
    with path.open("w") as log:
        proc = subprocess.Popen([WORK / "fixture", "continuity-probe", f"continuity-{mode}",
                                 *(["continuity-mouse"] if mouse else [])],
                                stdin=subprocess.PIPE, stdout=log, stderr=log)
        try:
            ready = wait_for(lambda: next((r for r in read_log(path) if r["event"] == "windows"), None))
            assert ready, read_log(path)[-5:]
            assert wait_for(lambda: any(r["event"] == "human" and r["key"] and r["active"] and r["responder"]
                                        and r["marked"] == (mode == "mark") for r in read_log(path)))
            yield proc, ready
        finally:
            proc.terminate()
            proc.wait(timeout=5)


def run(output, journal, arm, mode, target, operation, args, *, tap=False, invoke=None, mouse=False):
    prefix = output / f"{arm}-{mode}"
    fixture_log, stream_log = prefix.with_suffix(".fixture"), prefix.with_suffix(".stream")
    with fixture(fixture_log, mode, mouse=mouse) as (human, ready), stream_log.open("w") as trace:
        stream = subprocess.Popen([WORK / "fixture", "continuity-stream", str(ready["pid"]),
                                   str(ready["human"]), mode, *(["tap"] if tap else [])],
                                  stdout=trace, stderr=trace)
        try:
            assert wait_for(lambda: any(r["event"] == "frontmost" for r in read_log(stream_log)), 3)
            time.sleep(0.24)
            start = time.clock_gettime(time.CLOCK_UPTIME_RAW)
            if invoke:
                result = invoke()
            elif operation:
                result = engine(journal, target, operation, id=str(uuid.uuid4()), **args)
            elif arm == "idle":
                result = None
            else:
                human.stdin.write(f"continuity-{arm}\n".encode())
                human.stdin.flush()
                result = None
            end = time.clock_gettime(time.CLOCK_UPTIME_RAW)
            stream.wait(timeout=5)
            time.sleep(0.10)
            records = read_log(fixture_log)
            samples = [r for r in records if r["event"] == "human" and r["time"] >= start]
            events = read_log(stream_log)
            assert samples and any(e["time"] < start for e in events), (start, end, samples[:1], events[:1])
            sent = {r["serial"]: r["character"] for r in events if r["event"] == "stream-post"}
            storage = [r for r in records if r["event"] == "stream-storage"]
            seen = {r["serial"] for r in storage}
            for role in {r["role"] for r in storage}:
                committed = [r for r in storage if r["role"] == role]
                assert committed[-1]["value"] == "".join(sent[r["serial"]] for r in committed), committed[-1]
            report = dict(mode=mode, result=result, start=start, end=end,
                          ax=sum(r["event"] == "ax-focus-notification" for r in events),
                          keyResigns=sum(r["event"] == "resign-key" and r["window"] == ready["human"]
                                         and r["time"] >= start for r in records),
                          keyLost=any(not r["key"] for r in samples),
                          responderChanged=any(not r["responder"] for r in samples),
                          frontChanged=any(r["event"] == "frontmost" and r["pid"] != ready["pid"] for r in events),
                          markLost=mode == "mark" and any(not r["marked"] for r in samples),
                          original=sum(r["role"] == "original" for r in storage),
                          wrong=len(storage) - sum(r["role"] == "original" for r in storage),
                          missing=len(sent.keys() - seen),
                          blocked=sum(r["event"] == "stream-blocked" for r in events),
                          sent=len(sent))
            if mode == "type":
                assert report["sent"] + report["blocked"] == 70, report
                assert len(seen) == len(storage) and seen <= sent.keys(), report
            return emit(arm, **report)
        finally:
            if stream.poll() is None:
                stream.terminate()
                stream.wait(timeout=5)


def targets(output, url):
    token = uuid.uuid4().hex[:8]
    title = f"Universal Semantic {token}"
    doc = output / f"{title}.txt"
    doc.write_text("seed\n" * 150)
    browser_url = f"{url}?semanticProbe={token}"
    for app, input_value in [("CotEditor", doc), ("Safari", browser_url), ("Google Chrome", browser_url)]:
        subprocess.run(["open", "-a", app, input_value], check=True, timeout=10)
        target = wait_for(lambda: window(app, title), 15)
        assert target, app
        yield app, target


def main(output):
    output.mkdir()
    journal = output / "journal"
    journal.mkdir(mode=0o700)
    for arm in ("idle", "notify", "resign", "responder", "switch"):
        for mode in ("type", "mark"):
            result = run(output, journal, arm, mode, None, None, {})
            if arm in ("idle", "notify") and mode == "type":
                assert result["original"] == 70 and result["wrong"] == 0, result
            if arm == "notify":
                assert result["ax"] > 0 and not result["keyResigns"] and not result["markLost"], result
            if arm in ("switch", "responder") and mode == "type":
                assert result["wrong"] > 0 and not result["frontChanged"], result
    with page() as (url, _, _):
        for app, target in targets(output, url):
            if app == "CotEditor":
                for mode, value in (("type", 0.65), ("mark", 0.35)):
                    run(output, journal, "scroll", mode, target, "scroll",
                        {"element": {"role": "AXScrollArea"}, "value": value})
            elif app == "Safari":
                for mode in ("type", "mark"):
                    run(output, journal, "safari-new", mode, target, "newWindow", {"menuItem": "New Window"})
                tree = engine(journal, target, "inspect")
                editor = find_node(tree, "AXTextField", "Editor")
                if editor and "AXShowMenu" in editor["actions"]:
                    for mode in ("type", "mark"):
                        run(output, journal, "safari-context", mode, target, "rightClick",
                            {"element": {"role": "AXTextField", "name": "Editor"}})
                else:
                    emit("safari-context", setup="test editor lacks AXShowMenu")
            else:
                for mode in ("type", "mark"):
                    run(output, journal, "chrome-new", mode, target, "newWindow", {"menuItem": "New Window"})


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    main(parser.parse_args().output.resolve())
