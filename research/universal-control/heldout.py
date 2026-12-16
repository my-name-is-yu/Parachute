import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import uuid

from harness import WORK, continuity, emit, engine, human_fixture, read_log, wait_for, window


def evaluate(output, owner):
    title = f"Background control holdout {uuid.uuid4().hex[:8]}"
    document = output / f"{title}.txt"
    document.write_text("".join(f"seed line {line:02d}\n" for line in range(90)))
    subprocess.run(["open", "-a", owner, document], check=True, timeout=10)
    target = wait_for(lambda: window(owner, title), 12)
    if not target:
        emit("holdout/setup", outcome="unique synthetic document window not found")
        return
    journal = output / "journal"
    journal.mkdir(mode=0o700)
    log = output / "human.jsonl"
    with human_fixture(log, "appkit") as (_, _, marked):
        if not marked:
            emit("holdout/setup", outcome="foreground marked text not established")
            return
        digest = hashlib.sha256((WORK / "control").read_bytes()).hexdigest()
        inventory = engine(journal, target, "inspect")
        (output / "inventory.json").write_text(json.dumps(inventory, indent=2))
        emit("holdout/inspect", target=target, brokerSHA256=digest, outcome=inventory["outcome"])
        editor = {"role": "AXTextArea"}
        button = {"role": "AXButton", "name": "Find"}
        menu = {"role": "AXMenuItem", "name": "Find"}
        span = {"location": 0, "length": 4}
        operations = [
            ("click", "click", {"element": button}),
            ("type", "replaceText", {"element": editor, "text": "typed via held-out test\n"}),
            ("select", "selectText", {"element": editor, "selection": span}),
            ("scroll", "scrollToVisible", {"element": editor}),
            ("drag", "drag", {"element": editor}),
            ("menu", "pressMenuItem", {"element": menu}),
            ("shortcut", "shortcut", {}),
            ("newWindow", "newWindow", {}),
        ]
        for label, operation, fields in operations:
            start = len(read_log(log))
            request_id = str(uuid.uuid4())
            response = engine(journal, target, operation, id=request_id, **fields)
            replay = (engine(journal, target, operation, id=request_id, **fields)
                      if response.get("route") is not None else None)
            emit(f"holdout/{label}", request=fields, engine=response, replay=replay,
                 human=continuity(read_log(log)[start:]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("owner")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir()
    evaluate(output, args.owner)
