import argparse
from contextlib import contextmanager, nullcontext
import json
from pathlib import Path
import subprocess
import uuid

from harness import WORK, continuity, emit, human_fixture, page, read_log, wait_for, window
from phase2 import CHROME


@contextmanager
def target_pair(out, variant, url, token):
    if variant == "appkit":
        log = out / "target.jsonl"
        with human_fixture(log, "eventprobe") as (proc, ready, marked):
            if not ready or not marked:
                yield None, None
                return
            proc.stdin.write(b"observe-routing\n")
            proc.stdin.flush()
            wait_for(lambda: any(x["event"] == "routing-observe" for x in read_log(log)))
            yield {"pid": ready["pid"], "windowID": ready["target"]}, log
        return

    title = f"Universal Control Key B {token}"
    if variant == "textedit":
        for letter in ["B", "A"]:
            file = out / f"Universal Control Key {letter} {token}.txt"
            file.write_text("seed\n")
            subprocess.run(["open", "-a", "TextEdit", file], check=True, timeout=8)
            if not wait_for(lambda: window("TextEdit", file.stem), 6):
                yield None, None
                return
        yield window("TextEdit", title), None
        return

    launch = [CHROME, f"--user-data-dir={out / 'profile'}", "--no-first-run",
              "--force-renderer-accessibility=complete", "--new-window"]
    with (out / "chrome.log").open("w") as log:
        with subprocess.Popen([*launch, f"{url}?keyProbe=B-{token}&routing"], stdout=log, stderr=log) as proc:
            try:
                b = wait_for(lambda: window("Google Chrome", title), 12)
                if not b or b["pid"] != proc.pid:
                    yield None, None
                    return
                subprocess.run([*launch, f"{url}?keyProbe=A-{token}&routing"], stdout=log, stderr=log,
                               check=True, timeout=10)
                a = wait_for(lambda: window("Google Chrome", f"Universal Control Key A {token}"), 12)
                yield (b if a and a["pid"] == b["pid"] and a["windowID"] != b["windowID"] else None), None
            finally:
                proc.terminate()


def trial(out, variant, attribute, inactive):
    token = uuid.uuid4().hex[:8]
    label = f"{variant}/{attribute}/{'inactive' if inactive else 'same-app'}"
    with page() as (url, events, _), target_pair(out, variant, url, token) as (target, target_log):
        if not target:
            emit(label, setup="distinct B window not found")
            return
        if variant == "chrome" and not wait_for(lambda: any(
            e["event"] == "key-probe-ready" and e["label"] == "A" and e["focused"] for e in events
        )):
            emit(label, setup="Chrome A was not focused")
            return
        separate_log = out / "foreground.jsonl"
        foreground = human_fixture(separate_log, "appkit") if inactive else nullcontext((None, None, True))
        with foreground as (_, ready, marked):
            if not marked:
                emit(label, setup="foreground composition unavailable")
                return
            observer_log = separate_log if inactive else target_log
            start = len(read_log(observer_log)) if observer_log else 0
            fixture_start = len(read_log(target_log)) if target_log else 0
            dom_start = len(events)
            element = {"role": "AXTextField", "name": "Editor"} if variant == "chrome" else {"role": "AXTextArea"}
            if attribute == "omnibox":
                element = {"role": "AXTextField", "name": "Address and search bar"}
            answer = subprocess.run([WORK / "routing-probe"], capture_output=True, check=True, timeout=10,
                                    input=json.dumps(dict(target=target, attribute=attribute,
                                                          element=element, inactive=inactive)), text=True)
            result = json.loads(answer.stdout)
            fixture = read_log(target_log)[fixture_start:] if target_log else []
            emit(label, target=target, observer=ready, probe=result, dom=events[dom_start:],
                 human=continuity(read_log(observer_log)[start:]) if observer_log else None,
                 appkit=[row for row in fixture if row["event"] != "human"],
                 responderSamples=sorted({(row["targetKey"], row["targetResponder"]) for row in fixture
                                          if row["event"] == "human"}))
            (out / "dom.json").write_text(json.dumps(events, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("variants", nargs="+", choices=["appkit", "textedit", "chrome"])
    args = parser.parse_args()
    root = args.output.resolve()
    root.mkdir()
    for variant in args.variants:
        cases = [(x, True) for x in ("windowMain", "windowFocused", "elementFocused")]
        cases.append(("elementFocused", False))
        if variant == "chrome":
            cases.extend([("edit", False), ("value", False), ("omnibox", False)])
        for attribute, inactive in cases:
            out = root / f"{variant}-{attribute}-{'inactive' if inactive else 'same-app'}"
            out.mkdir()
            trial(out, variant, attribute, inactive)
