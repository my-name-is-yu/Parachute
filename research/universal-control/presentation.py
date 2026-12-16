import argparse
import json
from pathlib import Path
import subprocess
import time
import uuid

from continuity import fixture
from harness import WORK, emit, page, read_log


def windows(owner):
    rows = json.loads(subprocess.check_output([WORK / "control", "--windows"], timeout=5))
    return {r["kCGWindowNumber"]: r for r in rows if r.get("kCGWindowOwnerName") == owner}


def trial(output, app, owner, item, token):
    trace = output / f"{owner}-human.jsonl"
    with fixture(trace, "mark") as (_, ready):
        before = windows(owner)
        assert before, f"{owner} must have an existing visible window"
        start = time.clock_gettime(time.CLOCK_UPTIME_RAW)
        command = subprocess.run(["open", "-g", "-a", app, item], capture_output=True, text=True, timeout=10)
        time.sleep(1.4)
        after = windows(owner)
        records = [r for r in read_log(trace) if r["time"] >= start]
        samples = [r for r in records if r["event"] == "human"]
        assert samples, trace
        emit(owner, launcherExit=command.returncode, error=command.stderr.strip(),
             newIDs=sorted(after.keys() - before.keys()),
             matchingIDs=sorted(wid for wid, r in after.items() if token in r.get("kCGWindowName", "")),
             foregroundPIDs=sorted({r["front"] for r in samples}), humanPID=ready["pid"],
             keyResigns=sum(r["event"] == "resign-key" and r["window"] == ready["human"] for r in records),
             markedSamples=sum(r["marked"] for r in samples), samples=len(samples))


def main(output):
    output.mkdir()
    with page() as (url, _, _):
        for app, owner, source in (("Safari", "Safari", "page"), ("Google Chrome", "Google Chrome", "page"),
                                   ("Visual Studio Code", "Code", "file")):
            token = uuid.uuid4().hex[:8]
            item = f"{url}?semanticProbe={token}"
            if source == "file":
                item = output / f"Universal Semantic {token}.txt"
                item.write_text("Synthetic presentation sample\n")
            trial(output, app, owner, item, token)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    main(parser.parse_args().output.resolve())
