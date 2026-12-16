import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import subprocess
import uuid

from continuity import run
from harness import WORK, emit, engine, page, read_log, wait_for, window
from presentation import windows


@contextmanager
def menu_target(path):
    with path.open("w") as trace:
        proc = subprocess.Popen([WORK / "fixture", "menu-probe"], stdout=trace, stderr=trace)
        try:
            ready = wait_for(lambda: next((r for r in read_log(path) if r["event"] == "windows"), None))
            assert ready, path
            yield {"pid": ready["pid"], "windowID": ready["target"]}
        finally:
            proc.terminate()
            proc.wait(timeout=5)


PREDICTIONS = {
    "move": ([], False),
    "dialog": (["target-modal"], False),
}


def predict(output, journal):
    token = uuid.uuid4().hex[:8]
    document = output / f"Capture {token}.applescript"
    document.write_text('return "Synthetic experiment"\n')
    for app, expected_title, extra in (("Calculator", "Calculator", []),
                                        ("Script Editor", document.stem, [document])):
        subprocess.run(["open", "-a", app, *extra], check=True, timeout=10)
        target = wait_for(lambda: window(app, expected_title), 12)
        if not target:
            emit("holdout-setup", app=app, outcome="window not identified")
            continue
        rows = json.loads(subprocess.check_output([WORK / "control", "--windows"], timeout=5))
        bounds = next(r["kCGWindowBounds"] for r in rows if r["kCGWindowNumber"] == target["windowID"])
        arms = [("move", "moveWindow", {"x": bounds["X"] + 22, "y": bounds["Y"] + 22})]
        if app == "Script Editor":
            arms.append(("dialog", "pressMenuItem", {"menuItem": "Open…"}))
        for route, operation, args in arms:
            domains, predicted = PREDICTIONS[route]
            arm = f"{app.lower().replace(' ', '-')}-{route}"
            emit("prediction", arm=arm, domains=domains, typingInterrupted=predicted)
            report = run(output, journal, arm, "type", target, operation, args, tap=True)
            result = report["result"]
            sheet_roles = []
            if route == "dialog" and result.get("route"):
                inspection = engine(journal, target, "inspect")
                sheet_roles = [n["role"] for n in inspection.get("nodes", []) if n["role"] == "AXSheet"]
                after = json.loads(subprocess.check_output([WORK / "control", "--windows"], timeout=5))
                before_ids = {r["kCGWindowNumber"] for r in rows}
                sheet_roles.extend("Open panel" for r in after
                                   if r["kCGWindowOwnerPID"] == target["pid"]
                                   and r["kCGWindowNumber"] not in before_ids
                                   and r.get("kCGWindowName") == "Open")
            effect = result.get("effectObserved") is True if route == "move" else bool(sheet_roles)
            interrupted = report["original"] != 70
            emit("score", arm=arm, effect=effect, sheetRoles=sheet_roles,
                 correct=(interrupted == predicted) if effect else None)


def presentation(output, journal):
    with page() as (url, _, _):
        for owner, executable, commands in (
            ("Google Chrome", "Google Chrome", ["make", "workspace", "open-g"]),
            ("Code", "Visual Studio Code", ["workspace", "open-g"]),
        ):
            for command in commands:
                token = uuid.uuid4().hex[:8]
                item = output / f"Capture {token}.txt"
                item.write_text("Synthetic presentation probe\n")
                local_url = item.as_uri() if owner == "Code" else f"{url}?semanticProbe={token}"
                before = windows(owner)
                if not before:
                    emit("presentation-setup", owner=owner, outcome="no existing window")
                    break
                pid = next(iter(before.values()))["kCGWindowOwnerPID"]
                if command == "open-g":
                    settings = ["open", "-g", "-a", executable, local_url]
                else:
                    settings = [WORK / "presentation-probe", command, str(pid)]
                    if command == "workspace":
                        settings.append(local_url)

                def invoke():
                    p = subprocess.run(settings, capture_output=True, text=True, timeout=8)
                    return dict(exit=p.returncode, stderr=p.stderr.strip(),
                                **(json.loads(p.stdout) if p.returncode == 0 and p.stdout else {}))

                label = owner.lower().replace(" ", "-") + "-" + command
                after = run(output, journal, label, "type", None, None, {}, tap=True, invoke=invoke)
                current = windows(owner)
                emit("presentation-effect", arm=label, newIDs=sorted(current.keys() - before.keys()),
                     matchingIDs=sorted(wid for wid, r in current.items() if token in r.get("kCGWindowName", "")),
                     original=after["original"], frontChanged=after["frontChanged"])


def safari(output, journal):
    with page() as (url, _, _):
        token = uuid.uuid4().hex[:8]
        subprocess.run(["open", "-a", "Safari", f"{url}?semanticProbe={token}"], check=True, timeout=10)
        target = wait_for(lambda: window("Safari", token), 15)
        assert target, "Safari test page not identified"
        run(output, journal, "safari-context", "type", target, "rightClick",
            {"element": {"role": "AXTextField", "name": "Editor"}}, tap=True)


def main(output, mode):
    output.mkdir()
    journal = output / "journal"
    journal.mkdir(mode=0o700)
    if mode == "holdout":
        predict(output, journal)
        return
    if mode == "presentation":
        presentation(output, journal)
        return
    if mode == "safari":
        safari(output, journal)
        return
    with menu_target(output / "target.jsonl") as target:
        run(output, journal, "idle", "type", None, None, {}, tap=True)
        for label, operation, selector in (
            ("context", "rightClick", {"name": "Tracking Context"}),
            ("popup", "click", {"name": "Tracking Popup", "role": "AXPopUpButton"}),
        ):
            run(output, journal, label, "type", target, operation, {"element": selector}, tap=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("mode", choices=["owned", "holdout", "presentation", "safari"])
    args = parser.parse_args()
    main(args.output.resolve(), args.mode)
