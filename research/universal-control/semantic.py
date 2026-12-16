import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import uuid

from harness import WORK, continuity, emit, engine, find_node, human_fixture, page, read_log, wait_for, window


def trial(output, owner, app, source, launcher):
    token = uuid.uuid4().hex[:8]
    title = f"Universal Semantic {token}"
    journal = output / "journal"
    journal.mkdir(mode=0o700)
    with page() as (url, dom, _):
        if source == "page":
            target_input = f"{url}?semanticProbe={token}"
        else:
            target_input = output / f"{title}.txt"
            target_input.write_text("".join(f"seed line {i}\n" for i in range(120)))
        command = [*launcher, target_input] if launcher else ["open", "-a", app, target_input]
        subprocess.run(command, check=True, timeout=10)
        target = wait_for(lambda: window(owner, title), 15)
        if not target:
            emit("setup", outcome="target window not found", owner=owner)
            return
        inventory = engine(journal, target, "inspect")
        (output / "inventory.json").write_text(json.dumps(inventory, indent=2))
        emit("inspect", result=inventory["outcome"], target=target,
             brokerSHA256=hashlib.sha256((WORK / "control").read_bytes()).hexdigest())
        browser = source == "page"
        button = find_node(inventory, "AXButton", "Count" if browser else "Find")
        editor_role = "AXTextField" if browser else "AXTextArea"
        editor_name = "Editor" if browser else None
        editor = {"role": editor_role, "name": editor_name}
        def point(node, otherwise):
            return {"x": node["x"], "y": node["y"]} if node and node.get("x") is not None else otherwise
        rows = json.loads(subprocess.check_output([WORK / "control", "--windows"], timeout=5))
        bounds = next(r["kCGWindowBounds"] for r in rows if r["kCGWindowNumber"] == target["windowID"])
        click = point(button, {"x": bounds["X"] + bounds["Width"] // 2, "y": bounds["Y"] + 85})
        context = point(find_node(inventory, editor_role, editor_name),
                        {"x": bounds["X"] + bounds["Width"] // 2, "y": bounds["Y"] + 110})
        menu_anchors = [n for n in inventory.get("nodes", [])
                        if "AXShowMenu" in n["actions"] and n["role"] in {"AXRadioButton", "AXPopUpButton", "AXMenuButton"}
                        and n["name"] and n.get("x") is not None
                        and bounds["Y"] <= n["y"] <= bounds["Y"] + bounds["Height"]]
        menu_probe = point(menu_anchors[0], context) if menu_anchors else context
        scroll_area = {"role": "AXScrollArea"}
        operations = [
            ("click", "click", {"element": {**click, "role": "AXButton", "name": "Count" if browser else "Find"}}),
            ("rightClick", "rightClick", {"element": context, "menuItem": "Select All"}),
            ("showMenu", "rightClick", {"element": {"role": menu_anchors[0]["role"],
                                                     "name": menu_anchors[0]["name"].split(" | ")[0]}
                                                    if menu_anchors else menu_probe}),
            ("scroll", "scroll", {"element": scroll_area, "value": 0.65}),
            ("scrollStep", "scroll", {"element": scroll_area, "step": -1}),
            ("scrollToVisible", "scrollToVisible", {"element": editor}),
            ("drag", "drag", {"element": editor}),
            ("move", "moveWindow", {"x": bounds["X"] + 20, "y": bounds["Y"] + 15}),
            ("resize", "resizeWindow", {"x": bounds["Width"] - 30, "y": bounds["Height"] - 30}),
            ("menu", "pressMenuItem", {"menuItem": "Find…"}),
            ("shortcut", "shortcut", {"commandChar": "F", "commandModifiers": 0}),
            ("newWindowShortcut", "shortcut", {"commandChar": "N", "commandModifiers": 0}),
            ("newWindow", "newWindow", {"menuItem": "New Window"}),
            ("type", "replaceText", {"element": editor, "text": "typed via generic trial"}),
            ("select", "selectText", {"element": editor, "selection": {"location": 0, "length": 4}}),
        ]
        for label, operation, args in operations:
            trace = output / f"{label}-human.jsonl"
            with human_fixture(trace, "appkit") as (_, _, marked):
                if not marked:
                    emit(label, setup="foreground marked text unavailable")
                    continue
                start = len(read_log(trace))
                start_dom = len(dom)
                identifier = str(uuid.uuid4())
                response = engine(journal, target, operation, id=identifier, **args)
                replay = (engine(journal, target, operation, id=identifier, **args)
                          if response.get("route") else None)
                emit(label, engine=response, replay=replay, request=args,
                     human=continuity(read_log(trace)[start:]), dom=dom[start_dom:])
                if replay:
                    assert replay["outcome"] == "duplicate", replay


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("owner")
    parser.add_argument("--app")
    parser.add_argument("--source", choices=["page", "text"], default="text")
    parser.add_argument("--launcher", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir()
    trial(output, args.owner, args.app or args.owner, args.source, args.launcher)
