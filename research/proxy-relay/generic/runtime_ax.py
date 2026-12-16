import json
from contextlib import ExitStack
from pathlib import Path
import sys
import time

from coverage import BIN, lab, now, park_test_cursor


def trial(out, chrome, method):
    def call(name, *args):
        return lab.invoke(out / (name + ".log"), *map(str, args))

    page = out / "page.jsonl"
    wid = lab.rows(out / "identify.jsonl")[-1]["b"]
    with ExitStack() as stack:
        if not call("ime-source", lab.BIN, "ime-state"):
            source = lab.rows(out / "ime-source.log")[-1]
            stack.callback(call, "ime-restore", lab.BIN, "ime-restore", source["current"],
                           *("enabled" if source[key] else "disabled" for key in ("parentEnabled", "paletteEnabled")))
            if not call("ime-select", lab.BIN, "ime-select", chrome):
                call("ime-compose", lab.BIN, "ime-key", chrome, "compose")
        try:
            lab.wait_for(page, lambda r: r["role"] == "A" and
                         r.get("inputType") == "insertCompositionText" and r.get("human") == "か")
            marked = True
        except RuntimeError:
            marked = False
        park_test_cursor()
        watch = out / "watch.log"
        stack.enter_context(lab.child(watch, BIN, "watch", chrome, chrome, "Parachute Takeover A"))
        before = lab.wait_for(watch, lambda r: r["kind"] == "watch" and r["aFocused"])
        host_log = out / "host.log"
        with lab.child(host_log, BIN, "host", "regular", chrome, str(wid), f"generic-ax-{method}") as host:
            ready = lab.wait_for(host_log, lambda r: r["kind"] == "lab-ready")
            deadline = time.monotonic() + 8
            while time.monotonic() < deadline:
                if any(r.get("final") for r in lab.rows(host_log)):
                    break
                time.sleep(.1)
            position = call("point", BIN, "probe-point", wid, "AXButton", "Fixture increment")
            if not position:
                bx, by, bw, bh = ready["content"]
                fx, fy = lab.rows(out / "point.log")[-1]["fraction"]
                call("post", BIN, "post", "pid", "click", host.pid, bx + fx * bw, by + fy * bh, 0, chrome)
                time.sleep(.6)
            samples = [r for r in lab.rows(watch) if r["kind"] == "watch" and r["t"] >= before["t"]]
        confirm = now()
        if marked:
            call("ime-confirm", lab.BIN, "ime-key", chrome, "confirm")
            time.sleep(.25)
        timeline = lab.rows(page)
        ends = [r for r in timeline if r["role"] == "A" and r["kind"] == "compositionend"]
        print(json.dumps(dict(method=method, pid=chrome, pointStatus=position,
                              dom=any(r["role"] == "B" and r.get("clicks", 0) > 0 for r in timeline),
                              marked=marked, preserved=marked and len(ends) == 1 and ends[0]["received"] >= confirm,
                              blur=any(r["role"] == "A" and r["kind"] == "blur" and
                                       before["t"] < r["received"] < confirm for r in timeline),
                              changed={k: any(r[k] != before[k] for r in samples)
                                       for k in ("front", "aFocused", "focusedWindow", "x", "y", "z")},
                              runtime=[r for r in lab.rows(host_log) if r["kind"].startswith("runtime-ax")])), flush=True)


if __name__ == "__main__":
    base = Path(sys.argv[1])
    base.mkdir()
    for attempt in range(1, 4):
        for method in ("baseline", "manual", "enhanced"):
            try:
                lab.trial(base / f"{method}-{attempt}", lambda out, pid: trial(out, pid, method), force=False)
            except RuntimeError as error:
                print(json.dumps(dict(method=method, attempt=attempt, setupFailure=str(error))), flush=True)
