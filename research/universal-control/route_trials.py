import argparse
import json
from pathlib import Path
import subprocess
import uuid

from continuity import run
from harness import WORK, emit, engine, page, wait_for, window
from presentation import windows


def probe(*args):
    r = subprocess.run([WORK / "menu-probe", *map(str, args)], capture_output=True, text=True, timeout=8)
    return json.loads(r.stdout) if r.returncode == 0 else {"exit": r.returncode, "error": r.stderr.strip()}


def setup(journal, app, title):
    subprocess.run(["open", "-a", app], check=True, timeout=10)
    if app == "Grapher":
        def ready():
            return window(app, title) or window(app, "New Graph")

        candidate = wait_for(ready, 12)
        if candidate and not window(app, title):
            with_human = dict(id=str(uuid.uuid4()), element={"name": "Choose", "role": "AXButton"})
            emit("grapher-setup", result=run(journal.parent, journal, "choose", "type", candidate, "click",
                                            with_human)["result"])
    return wait_for(lambda: window(app, title), 12)


def prediction(output, journal):
    predictions = []
    dock_pid = int(subprocess.check_output(["pgrep", "-x", "Dock"], text=True).strip())
    for app, title, role in (("Grapher", "Untitled", "AXMenuButton"), ("Font Book", "All Fonts", "AXTextField")):
        target = setup(journal, app, title)
        assert target, app
        pid, wid = target["pid"], target["windowID"]
        slug = app.lower().replace(" ", "-")
        bounds = windows(app)[wid]["kCGWindowBounds"]
        label = f"{slug}-geometry"
        emit("prediction", arm=label, interrupted=False, domains=[])
        geometry = run(output, journal, label, "type", target, "moveWindow",
                       {"x": bounds["X"] + 18, "y": bounds["Y"] + 18}, tap=True)
        if geometry["result"].get("effectObserved"):
            predictions.append((False, geometry["original"] != 70))
        nodes = engine(journal, target, "inspect")["nodes"]
        matches = [n for n in nodes if n["role"] == role and "AXShowMenu" in n["actions"]]
        if role == "AXMenuButton":
            matches = [n for n in matches if "_NS:461" in n["name"].split(" | ")]
        label = f"{slug}-tracking"
        emit("prediction", arm=label, interrupted=True, domains=["capture", "keyWindow"])
        if len(matches) != 1:
            emit("unscorable", arm=label, reason="no unique menu control", matches=len(matches))
        else:
            node = matches[0]
            selector = {"role": role, "x": node["x"], "y": node["y"]}

            def tracked():
                before = set(probe("menus", pid).get("ids", []))
                receipt = engine(journal, target, "rightClick", id=str(uuid.uuid4()), element=selector)
                return {**receipt, "menuIDs": sorted(set(probe("menus", pid).get("ids", [])) - before)}

            menu = run(output, journal, label, "type", target, "rightClick", {}, tap=True, invoke=tracked)
            if menu["result"].get("effectObserved") or menu["result"]["menuIDs"]:
                predictions.append((True, menu["original"] != 70))
            else:
                emit("unscorable", arm=label, reason="no independently observed menu")
        label = f"{slug}-dock-capture"
        emit("prediction", arm=label, interrupted=True, domains=["capture", "keyWindow"])
        menu = run(output, journal, label, "type", None, None, {}, tap=True,
                   invoke=lambda: probe("dock", dock_pid, app, ""))
        if menu["result"].get("show") == 0 and menu["result"].get("itemCount", 0) > 0:
            predictions.append((True, menu["original"] != 70))
        else:
            emit("unscorable", arm=label, reason="no independently observed Dock menu")
    tp = predictions.count((True, True))
    tn = predictions.count((False, False))
    fp = predictions.count((True, False))
    fn = predictions.count((False, True))
    emit("accuracy", tp=tp, tn=tn, fp=fp, fn=fn, precision=tp / (tp + fp) if tp + fp else None,
         recall=tp / (tp + fn) if tp + fn else None)


def popup(output, journal):
    with page() as (url, events, _):
        token = uuid.uuid4().hex[:8]
        subprocess.run(["open", "-a", "Safari", f"{url}?semanticProbe={token}&popupProbe"], check=True)
        safari = wait_for(lambda: window("Safari", token), 15)
        grapher = setup(journal, "Grapher", "Untitled")
        for app, target, current, item in (
            ("safari", safari, "Alpha", "Beta"),
            ("grapher", grapher, "_NS:461", "New Equation"),
        ):
            assert target, app
            pid, wid = target["pid"], target["windowID"]
            emit("popup-caps", app=app, result=probe("popup", pid, wid, "inspect"))
            for route in ("value", "selected", "press"):
                result = run(output, journal, f"{app}-closed-{route}", "type", None, None, {},
                             tap=True, invoke=lambda: probe("select", pid, wid, route, current, item))
                emit("popup-effect", app=app, route=route, result=result["result"],
                     domChanges=[r for r in events if r.get("event") == "popup-change"])
        run(output, journal, "safari-closed-command", "type", safari, "newWindow",
            {"menuItem": "New Window"}, tap=True)
        previous = sum(n["role"] == "AXRow" for n in engine(journal, grapher, "inspect")["nodes"])
        run(output, journal, "grapher-closed-command", "type", grapher, "pressMenuItem",
            {"menuItem": "New Equation"}, tap=True)
        current = sum(n["role"] == "AXRow" for n in engine(journal, grapher, "inspect")["nodes"])
        emit("grapher-equations", before=previous, after=current)


def dock(output, journal):
    dock_pid = int(subprocess.check_output(["pgrep", "-x", "Dock"], text=True).strip())
    for owner, title in (("Google Chrome", "Google Chrome"), ("Code", "Visual Studio Code"), ("Safari", "Safari")):
        before = windows(owner)
        assert before, owner
        pid = next(iter(before.values()))["kCGWindowOwnerPID"]
        emit("services", app=owner, inspect=probe("services", pid))
        label = f"{owner.lower().replace(' ', '-')}-dock"
        report = run(output, journal, label, "type", None, None, {},
                     tap=True, invoke=lambda: probe("dock", dock_pid, title, "New Window"))
        emit("dock-effect", app=owner, original=report["original"], frontChanged=report["frontChanged"],
             newIDs=sorted(windows(owner).keys() - before.keys()))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("mode", choices=["prediction", "popup", "dock"])
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir()
    journal = output / "journal"
    journal.mkdir(mode=0o700)
    {"prediction": prediction, "popup": popup, "dock": dock}[args.mode](output, journal)
