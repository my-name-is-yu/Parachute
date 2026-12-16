import json
from pathlib import Path
import unittest


class FixtureDebuggerEvidence(unittest.TestCase):
    def test_textedit_research_position_repair_after_space_restore(self):
        injected, rejected, written, settled = map(json.loads, Path(__file__).with_name(
            "textedit-research-repair.jsonl").read_text().splitlines())
        self.assertEqual(rejected["status"], 3)
        self.assertEqual(written["ax"], "0")
        self.assertEqual(injected["frame"], [986, 100, 586, 488])
        self.assertEqual(settled["frame"], [920, 180, 586, 488])
        for key in ("frame", "space", "front"):
            self.assertEqual(rejected[key], injected[key])
        for key in ("wid", "space", "front"):
            self.assertEqual(settled[key], injected[key])
        self.assertEqual(settled["draft"], "edited while parked")

    def test_human_actions_end_marked_composition_without_parachute(self):
        rows = Path(__file__).with_name("native-human-ime-controls.jsonl").read_text().splitlines()
        trials = {row["action"]: row for row in map(json.loads, rows)}
        self.assertEqual(set(trials), {"chrome-new", "textedit-activate"})
        self.assertIsNotNone(trials["chrome-new"]["newWindow"])
        self.assertIsNone(trials["textedit-activate"]["newWindow"])
        for row in trials.values():
            self.assertFalse(row["parachuteRunning"])
            self.assertEqual(row["value"], "か")
            times = [row[k] for k in ("markedNs", "dispatchNs", "blurNs", "endNs")]
            self.assertTrue(all(a < b for a, b in zip(times, times[1:])))

    def test_foreground_new_controls_distinguish_native_identity_and_ime_boundaries(self):
        chrome, textedit = map(json.loads, Path(__file__).with_name(
            "foreground-new-continuity-controls.jsonl").read_text().splitlines())
        for row in (chrome, textedit):
            self.assertFalse(row["qualifying"])
            self.assertEqual(row["original"]["frame"], row["restored"]["frame"])
            self.assertEqual(row["original"]["space"], row["restored"]["space"])
            self.assertEqual(row["humanNew"]["frame"], row["humanNew"]["frameAfterRestore"])
            self.assertIsNone(row["postRestoreElement"])
        self.assertEqual(len({chrome[phase]["id"] for phase in ("original", "parked", "restored")}), 3)
        self.assertEqual(chrome["humanNew"]["space"], chrome["humanNew"]["spaceAfterRestore"])
        self.assertEqual(chrome["humanNew"]["space"], chrome["original"]["space"])
        self.assertLess(chrome["aCompositionEndNs"], chrome["humanNew"]["firstOnScreenNs"])
        self.assertFalse(chrome["postRestoreInputVerified"])
        self.assertEqual(len({textedit[phase]["id"] for phase in ("original", "parked", "restored")}), 1)
        self.assertNotEqual(textedit["humanNew"]["firstReadbackFrame"], textedit["humanNew"]["frame"])
        self.assertEqual(textedit["humanNew"]["space"], textedit["parked"]["space"])
        self.assertLess(textedit["humanActivationNs"], textedit["aCompositionEndNs"])
        self.assertLess(textedit["aCompositionEndNs"], textedit["humanCommandNNs"])
        actual = textedit["postRestoreInputA"]
        self.assertEqual(actual["marked"], "か￥")
        self.assertLess(actual["intentionalReturnNs"], actual["compositionEndNs"])
        self.assertLess(actual["compositionEndNs"], actual["counterClickNs"])

    def test_textedit_continuity_control_keeps_draft_and_routes_next_input_to_a(self):
        row = json.loads(Path(__file__).with_name("textedit-continuity-control.jsonl").read_text())
        self.assertEqual(row["original"]["frame"], row["restored"]["frame"])
        self.assertEqual(row["original"]["space"], row["restored"]["space"])
        self.assertNotEqual(row["original"]["draft"], row["restored"]["draft"])
        self.assertEqual(row["edit"]["draft"], row["restored"]["draft"])
        self.assertEqual(row["backgroundOpen"]["space"], row["parked"]["space"])
        self.assertEqual(row["backgroundOpen"]["frame"], row["restored"]["backgroundFrame"])
        self.assertIsNone(row["restored"]["focusedElement"])
        timeline = [row[stage]["ns"] for stage in
                    ("original", "parked", "edit", "backgroundOpen", "restored")]
        timeline += [row["nextInputA"][field] for field in
                     ("printableNs", "markedNs", "returnNs", "compositionEndNs", "clickNs")]
        self.assertEqual(timeline, sorted(set(timeline)))
        self.assertEqual(row["nextInputA"]["marked"], "か￥")

    def test_windowserver_birth_uses_readback_and_owner_controls(self):
        rows = {row["probe"]: row for row in map(json.loads, Path(__file__).with_name(
            "windowserver-birth-placement.jsonl").read_text().splitlines())}
        for action, owner_spaces in (("move", [90]), ("swap", [90]), ("add", [1, 90])):
            self.assertIsNone(rows[action]["status"])
            self.assertEqual(rows[action]["firstOnScreen"]["spaces"], [1])
            self.assertEqual(rows["owner-" + action]["settled"][0], owner_spaces)
        for action in ("workspace", "owner-workspace"):
            self.assertEqual(rows[action]["status"], 1006)
        self.assertEqual(rows["alpha"]["status"], 0)
        self.assertEqual(rows["alpha"]["firstOnScreen"]["alpha"], 1)
        self.assertEqual(rows["owner-alpha"]["settled"], [[1], 0, True])
        self.assertEqual(rows["order"]["status"], 1000)
        self.assertEqual(rows["owner-order"]["settled"], [[1], 1, False])
        for action in ("alpha", "order"):
            row = rows[action]
            self.assertLess(row["axReceivedNs"], row["returnedNs"])
            self.assertLess(row["returnedNs"], row["firstOnScreen"]["ns"])
            self.assertTrue(row["firstOnScreen"]["onScreen"])
            self.assertTrue(row["reviewedJPEG"])
            self.assertTrue(rows["owner-" + action]["afterRestoreAttempt"][2])
        for action, status in (("binding", None), ("binding-compat", 0)):
            self.assertEqual([event["status"] for event in rows[action]["binding"]], [status, status])
            self.assertEqual(rows[action]["firstOnScreen"]["spaces"], rows["control"]["firstOnScreen"]["spaces"])
        for row in rows.values():
            self.assertEqual(row["callbacks"], 0)
            if "cleanup" in row:
                self.assertTrue(row["cleanup"]["sameWindowIDs"])
                self.assertIsNone(row["cleanup"]["binding"])

    def test_transient_binding_distinguishes_preference_writes_from_window_placement(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "transient-space-binding.jsonl").read_text().splitlines()]
        self.assertEqual(len(rows), 15)
        for row in rows:
            self.assertTrue(row["restored"])
            self.assertTrue(row["dockUnchanged"])
            self.assertGreater(row["completeFramesAtAI"], 0)
            self.assertGreater(row["ai"]["sinceBindMs"], row["bindToDispatchMs"])
            if row["app"] == "Google Chrome":
                self.assertIn("compositionend", [r["kind"] for r in row["aiEarly"]])
                self.assertEqual(row["aiReturn"], [])
                self.assertIn(row["seed"], [r["id"] for r in row["existingSpaceChangesBeforeAI"]])
            else:
                self.assertEqual(row["aiEarly"], [])
                self.assertEqual([r["marked"] for r in row["aiReturn"]], ["か"])

        ui = [r for r in rows if r["latencyReference"] == "Dock selection"]
        self.assertCountEqual([r["app"] for r in ui], ["Safari", "Safari", "TextEdit", "TextEdit", "Google Chrome"])
        self.assertEqual(sum(bool(r["existingSpaceChangesBeforeAI"]) for r in ui), 4)
        for row in ui:
            for birth in (row["ai"], row["human"], row["afterUnbind"]["ai"], row["activation"]["ai"]):
                self.assertEqual(birth["spaces"], [90])
            self.assertEqual(row["boundBeforeUnbind"]["seed"]["spaces"], row["afterUnbind"]["seed"]["spaces"])
            if row["activation"]["route"] == "cmd-tab":
                self.assertEqual(row["unbound-control"]["spaces"], [90] if row["app"] == "Safari" else [1])

        direct = [r for r in rows if r["latencyReference"] == "CFPreferences synchronize"]
        self.assertEqual(len(direct), 9)
        self.assertEqual(sum(r["ai"]["spaces"] == [90] for r in direct), 3)
        self.assertTrue(all(r["settings"].get("com.apple.textedit") for r in direct))
        control, = [r for r in rows if r["latencyReference"] == "no write"]
        self.assertIsNone(control["settings"])
        self.assertEqual(control["ai"]["spaces"], [1])

    def test_dock_assignment_distinguishes_new_birth_from_background_reuse(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "cross-app-dock-and-background-birth.jsonl").read_text().splitlines()]
        self.assertEqual(len(rows), 16)
        self.assertEqual({(r["run"], r["app"], r["rep"]) for r in rows}, {
            (run, app, rep) for run, app in (
                ("next-dock-ui", "Safari"), ("next-dock-ui", "TextEdit"),
                ("next-raise-verified", "Safari"), ("next-raise-verified", "TextEdit"),
                ("next-binding", "Safari"), ("next-binding", "TextEdit"),
                ("next-background-safari", "Safari"), ("next-background", "TextEdit"))
            for rep in (1, 2)})
        for row in rows:
            self.assertTrue(row["committedOnReturn"])
            self.assertFalse(row["earlyIME"])
            self.assertEqual(len(row["front"]), 1)
            self.assertEqual(row["menuBar"], [1])
            self.assertEqual(row["appearanceRequests"], [])
            self.assertGreater(row["completePhysicalFrames"], 0)
            self.assertEqual(len(row["physicalJPEGPair"]), 2)
            if row["run"] == "next-background-safari":
                self.assertIsNone(row["new"])
                self.assertIsNone(row["firstOnScreen"])
                self.assertEqual(row["seedSpaces"], [[90]])
                self.assertTrue(row["load"]["matchesSeed"])
                self.assertFalse(row["load"]["focused"])
                self.assertEqual(row["markerFrames"], 0)
                continue
            self.assertNotEqual(row["new"], row["seed"])
            first = row["firstOnScreen"]
            self.assertGreater(first[3], 0)
            if row["run"] == "next-dock-ui":
                self.assertEqual(set(row["bindings"]), {"com.apple.safari", "com.apple.textedit"})
                self.assertEqual(len(set(row["bindings"].values())), 1)
                self.assertTrue(row["bindingRestored"])
                self.assertEqual(first[2], [90])
                self.assertIsNone(row["firstPhysicalMs"])
            else:
                self.assertEqual(first[2], [1])
                self.assertEqual(first[0], row["firstPhysicalMs"])
            if row["run"] == "next-raise-verified":
                raise_result = row["raise"]
                self.assertTrue(raise_result["seedAndPeerOnV"])
                self.assertEqual(raise_result["status"], 0)
                self.assertEqual(raise_result["before"], raise_result["after"])

    def test_ax_hidden_birth_exposes_new_windows(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "cross-app-ax-hidden-birth.jsonl").read_text().splitlines()]
        self.assertEqual(len(rows), 9)
        for app in ("Safari", "TextEdit", "Finder"):
            arms = [row for row in rows if row["app"] == app]
            self.assertEqual({row["run"] for row in arms}, {
                "cross-app-ax-hidden", "cross-app-ax-direct", "cross-app-ax-observe"})
            for row in arms:
                self.assertTrue(row["hiddenBefore"])
                self.assertFalse(row["hiddenAtChildReadback"])
                self.assertEqual(row["firstOnScreen"][2], [1])
                self.assertEqual(row["firstOnScreen"][0], row["firstPhysical"])
                self.assertGreater(row["completePhysicalFrames"], 0)
                self.assertGreater(row["pixelFiles"], 0)
                self.assertEqual(row["early"], app == "Finder")
                self.assertIsNone(row["moved"])
                self.assertIsNone(row["unhide"])
                if row["run"] == "cross-app-ax-observe":
                    notification, check = row["observer"]
                    self.assertEqual(notification["kind"], "notification")
                    self.assertEqual(check["kind"], "pre-move-hidden")
                    self.assertFalse(check["hidden"])
                    self.assertLessEqual(notification["ms"], check["ms"])

    def test_paired_native_drag_button_state(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "cross-app-drag-state.jsonl").read_text().splitlines()]
        self.assertEqual({(row["app"], row["operation"]) for row in rows}, {
            (app, op) for app in ("Safari", "Electron", "AppKit")
            for op in ("paired-private", "paired-session")})
        for row in rows:
            sent = row["sent"]
            self.assertEqual([e[0] for e in sent], [1] + [6] * 18 + [2])
            self.assertEqual({tuple(e[3:6]) for e in sent}, {(2, 0, 1)})
            self.assertEqual([e[6] for e in sent], [1] * 19 + [0])
            self.assertEqual({e[7] == 0 for e in sent}, {row["operation"] == "paired-session"})
            self.assertTrue(all(e[8:] == [False, False] for e in sent))
            self.assertEqual(row["cursorChanges"], 0)
            if row["app"] == "AppKit":
                received = row["dispatch"]
                self.assertEqual([received[0][0], received[-1][0]], ["down", "up"])
                self.assertTrue(any(e[0] == "drag" for e in received))
                self.assertTrue(all(e[1:8] == [2, 0, 1, int(e[0] != "up"), 0, False, False]
                                    for e in received))
            else:
                self.assertEqual(row["early"], [])
                self.assertEqual(row["confirmation"][0]["marked"], "か")
                self.assertEqual(row["dom"][0][:4], ["mousedown", 36, 165, int(row["app"] == "Electron")])
                moves = [e for e in row["dom"] if e[0] == "mousemove"]
                self.assertTrue(moves)
                self.assertTrue(all(e[3] == 0 for e in moves))

    def test_installed_inactive_park_round_trips(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "cross-app-product-direct.jsonl").read_text().splitlines()]
        for app in ("Safari", "TextEdit", "Finder"):
            attempts = {}
            for row in rows:
                if row["app"] == app:
                    attempts.setdefault((row["run"], row["rep"]), {})[row["phase"]] = row
            self.assertEqual(len(attempts), 2)
            for phases in attempts.values():
                park, restore = phases["park"], phases["restore"]
                self.assertEqual(park["wid"], restore["wid"])
                self.assertEqual(park["before"], restore["frame"])
                self.assertEqual(park["spaces"], list(reversed(restore["spaces"])))
                self.assertEqual(park["spaces"][0], [1])
                self.assertNotEqual(park["spaces"][0], park["spaces"][1])
                self.assertGreater(park["render"][0], 0)
                for row in (park, restore):
                    self.assertEqual(row["menuBar"], [1])
                    self.assertEqual(row["front"], park["front"])
                    self.assertEqual(len(row["front"]), 1)
                    self.assertEqual(row["appearance"], [])
                    self.assertFalse(row["early"])
                    self.assertIsNotNone(row["aEndMs"])

    def test_cross_app_native_placement(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "cross-app-native-placement.jsonl").read_text().splitlines()]
        for app in ("Safari", "TextEdit", "Finder"):
            pair = [row for row in rows if row["app"] == app and row["set"] == "cross-app-inactive"]
            self.assertEqual({row["rep"] for row in pair}, {1, 2})
            for row in pair:
                park, restore = (row["phases"][step] for step in ("park", "restore"))
                self.assertEqual(park["spaces"], ["[1]", "[29]"])
                self.assertEqual(restore["spaces"], ["[29]", "[1]"])
                self.assertEqual(restore["restored"], row["before"])
                for phase in (park, restore):
                    self.assertEqual(phase["menu"], [1])
                    self.assertEqual(len(phase["front"]), 1)
                    self.assertEqual(phase["requests"], [])
                    self.assertFalse(phase["early"])
                    self.assertTrue(phase["returnCommit"])
        safari = [row for row in rows if row["app"] == "Safari" and row["set"] == "cross-app-live"]
        self.assertEqual({row["rep"] for row in safari}, {1, 2})
        for row in safari:
            for action in ("hover", "scroll", "click", "drag"):
                phase = row["phases"][action]
                self.assertEqual(phase["posted"]["changes"], 0)
                self.assertFalse(phase["early"])
                self.assertTrue(phase["returnCommit"])
            self.assertEqual(row["phases"]["scroll"]["received"], [["wheel", 36, 190, 0], ["scroll", None, 180, None]])
            self.assertEqual(row["phases"]["create"]["requests"], [])
            self.assertEqual(row["phases"]["create"]["new"][0]["frame"], [0, 73, 640, 540])

    def test_cross_app_native_stroke_controls(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "cross-app-native-tracking.jsonl").read_text().splitlines()]
        controls = ("stroke-only", "tracked-stroke", "command-down")
        for app in ("Safari", "Electron"):
            arms = [row for row in rows if row["app"] == app]
            self.assertEqual(tuple(row["operation"] for row in arms), controls)
            for row in arms:
                self.assertEqual(row["cursorChanges"], 0)
                self.assertFalse(row["early"])
                self.assertEqual(row["menuBar"], [1])
                self.assertEqual(row["appearance"], [])
                events = row["received"]
                command = row["operation"] == "command-down"
                self.assertEqual(row["commandDownObserved"], command)
                if app == "Safari" and not command:
                    self.assertEqual(events, [])
                else:
                    self.assertEqual(events[0][1:], ["mousedown", 36, 165, int(app == "Electron")])
                    self.assertEqual(events[-1][1], "click")
                    moves = [event for event in events if event[1] == "mousemove"]
                    self.assertTrue(moves)
                    self.assertTrue(all(event[-1] == 0 for event in moves))

    def test_cdp_canvas_boundary(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-canvas-boundary.jsonl").read_text().splitlines()]
        self.assertEqual([row["phase"] for row in rows], [
            "boundary-none", "boundary-left", "boundary-left", "boundary-none"])
        for row in rows:
            self.assertEqual(row["spaces"], [29])
            moves = [event for event in row["pointer"] if event[0] == "pointermove"]
            self.assertEqual([event[1:4] for event in moves], [
                [120, 170, 1], [220, 175, 1], [525, 180, 1], [550, 185, 1],
                [530, 190, 1], [170, 195, 1], [100, 201, 1]])
            outside = [event for event in moves if not event[5]]
            self.assertEqual(len(outside), 3)
            captured = row["phase"] == "boundary-left"
            self.assertTrue(all(event[6:] == [captured, captured] for event in outside))
            capture_events = [event[0] for event in row["pointer"] if "capture" in event[0]]
            self.assertEqual(capture_events, ["gotpointercapture", "lostpointercapture"] if captured else [])
            self.assertTrue(row["reentryInk"])
            self.assertFalse(row["earlyAEnd"])
            self.assertEqual(row["activeKeyRequests"], [])
            self.assertFalse(row["nextBKey"])
            self.assertEqual(row["nextA"]["value"], "か￥")
            self.assertTrue(row["nextA"]["composing"])
            self.assertLess(row["firstBPointerMs"], row["nextA"]["ms"])
            self.assertLess(row["nextA"]["ms"], row["enterMs"])
            self.assertLess(row["enterMs"], row["aCompositionEndMs"])

    def test_cross_app_picker_and_ax_coordinates(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "cross-app-picker-ax-followup.jsonl").read_text().splitlines()]
        picker = [row for row in rows if row["run"] == "cross-app-picker-reboot-visible"]
        park = {(row["app"], row["rep"]): row for row in picker if row["phase"] == "park"}
        restore = {(row["app"], row["rep"]): row for row in picker if row["phase"] == "restore"}
        self.assertEqual(len(park), 5)
        self.assertEqual(park.keys(), restore.keys())
        for key, row in park.items():
            self.assertEqual(row["spaces"], [[1], [22]])
            self.assertTrue(row["early"])
            self.assertLess(row["pickerForegroundMs"], row["aEndMs"])
            self.assertEqual(restore[key]["spaces"], [[22], [1]])
            self.assertEqual(restore[key]["frame"], row["before"])
            self.assertFalse(restore[key]["early"])

        electron = [row for row in rows if row["app"] == "Electron"]
        self.assertEqual([row["frame"] for row in electron if row["phase"] == "restore"], [[760, 140, 640, 520]] * 2)
        for row in [row for row in electron if row["phase"] == "input"]:
            self.assertEqual(row["coords"]["content"][1] - row["coords"]["window"][1], 32)
            self.assertEqual(row["cursorChanges"], 0)
            self.assertFalse(row["early"])
            received = {event[1]: event[2:5] for event in row["received"]}
            if row["operation"] == "scroll":
                self.assertEqual(received["wheel"][:2], [36, 165])
            elif row["operation"] == "click":
                self.assertEqual(received["click"][:2], [36, 165])
            elif row["operation"] == "drag":
                self.assertEqual(received["mousedown"], [36, 165, 1])
                self.assertEqual(received["mouseup"], [162, 201, 0])
                self.assertEqual(received["mousemove"][2], 0)
            else:
                self.assertEqual(received, {})

        safari = [row for row in rows if row["run"] == "cross-app-observer-birth"
                  and row["app"] == "Safari" and row["phase"] == "input"]
        self.assertEqual(len(safari), 8)
        for row in safari:
            self.assertEqual(row["coords"]["content"], [-1268, 96, 640, 488])
            self.assertEqual(row["cursorChanges"], 0)
            self.assertFalse(row["early"])
            if row["operation"] == "scroll":
                self.assertIn(["wheel", 36, 165, 0], [event[1:] for event in row["received"]])
            else:
                self.assertEqual(row["received"], [])

    def test_finder_pid_tap_order_and_controls(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "cross-app-picker-ax-followup.jsonl").read_text().splitlines()]
        finder = [row for row in rows if row["app"] == "Finder" and row["phase"] == "input"]
        self.assertEqual(len(finder), 8)
        event_types = {"hover": [5] * 5, "click": [1, 2], "scroll": [22], "drag": [5] * 5 + [1] + [6] * 18 + [2]}
        for row in finder:
            self.assertEqual([event[1] for event in row["targetTap"]], event_types[row["operation"]])
            self.assertLess(row["targetTap"][-1][0], row["aEndMs"])
            self.assertFalse(row["early"])
            self.assertEqual(row["aFocus"], [])

    def test_observer_birth_can_follow_first_on_screen_sample(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "cross-app-picker-ax-followup.jsonl").read_text().splitlines()]
        births = [row for row in rows if row["phase"] == "create"]
        self.assertEqual([(row["app"], row["rep"]) for row in births],
                         [("Safari", 1), ("Safari", 2), ("Finder", 1), ("Finder", 2)])
        for row in births:
            child, = row["children"]
            notification, move = row["observer"]
            self.assertEqual(notification[1:], ["notification", child["id"], 0])
            self.assertEqual(move[1:], ["move-return", child["id"], 0])
            if row["app"] == "Safari" and row["rep"] == 2:
                self.assertIsNone(child["firstVisiblePhysical"])
                self.assertEqual(child["firstVisible"][1][:2], [-1236, 68])
            else:
                self.assertLess(child["firstVisiblePhysical"], move[0])
            self.assertEqual(row["early"], row["app"] == "Finder")

        foreground = [row for row in rows if row["phase"] == "foreground-create"]
        self.assertEqual([(row["app"], row["rep"]) for row in foreground],
                         [(app, rep) for app in ("Safari", "TextEdit", "Finder") for rep in (1, 2)])
        for row in foreground:
            child, = row["children"]
            self.assertEqual(child["firstVisiblePhysical"], child["firstVisible"][0])
            self.assertEqual(child["firstVisible"][2], [1])
            self.assertEqual(len(row["front"]), 2 if row["app"] == "Finder" else 1)

    def test_native_canvas_ablation(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-canvas-native-ablation.jsonl").read_text().splitlines()]
        by_variant = {row["variant"]: row for row in rows}
        self.assertEqual(len(rows), 8)
        self.assertEqual(len({row["window"] for row in rows}), 1)
        self.assertTrue(all(row["cursorChanges"] == row["heldDrag"] == 0 for row in rows))
        for variant in ("baseline", "down-only", "no-handler", "pid", "psn"):
            self.assertEqual(by_variant[variant]["canvas"], [0, 0, 0])
            self.assertTrue(by_variant[variant]["imeInterrupted"])
            self.assertGreater(by_variant[variant]["blurAfterDownMs"], 0)
        for variant in ("move-only", "drag-only"):
            self.assertEqual(by_variant[variant]["canvas"], [0, 0, 0])
            self.assertFalse(by_variant[variant]["imeInterrupted"])
        self.assertEqual(by_variant["command-down"]["canvas"], [1, 18, 1])
        self.assertFalse(by_variant["command-down"]["imeInterrupted"])

    def test_canvas_window_routes(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-canvas-window.jsonl").read_text().splitlines()]
        self.assertEqual([row["route"] for row in rows], ["cdp", "native"])
        cdp, native = rows
        for row in rows:
            self.assertEqual(len(set(row["windows"])), 3)
            self.assertEqual(row["cursorChanges"], [0] * 3)
            self.assertEqual(row["parkMarkerAfterTail"][0], 0)
            self.assertGreater(row["parkMarkerAfterTail"][1], 0)
            self.assertGreater(row["restoreMarkerAfterTail"][0], 0)
            self.assertEqual(len(row["changedFrameGapMs"]), 3)
            for changed, complete in zip(row["changedFrames"], row["completeFrames"]):
                self.assertLess(1, changed)
                self.assertLessEqual(changed, complete)
        hover, drag = cdp["expected"]
        self.assertEqual((cdp["hover"], cdp["heldDrag"]), ([hover] * 3, [drag] * 3))
        self.assertEqual(cdp["maxOffsetCssPx"], [0] * 3)
        self.assertEqual(cdp["imeInterrupted"], [False] * 3)
        self.assertEqual((native["hover"], native["heldDrag"]), ([0] * 3, [0] * 3))
        self.assertEqual(native["maxOffsetCssPx"], [None] * 3)
        self.assertEqual(native["imeInterrupted"], [True] * 3)

    def test_authenticated_transplant(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-auth-transplant.jsonl").read_text().splitlines()]
        self.assertEqual(len(rows), 2)
        for row in rows:
            with self.subTest(trial=row["trial"]):
                self.assertEqual(len(set(row["windows"])), 3)
                self.assertEqual((row["tabs"], row["activeIndex"], row["saves"]), (3, 2, 1))
                self.assertEqual(row["ime"], ["か", "か"])
                self.assertEqual(row["session"], [True] * 3)
                self.assertEqual(row["httpOnly"], [True] * 3)
                self.assertEqual(row["scroll"], [[165, 206, 247]] * 3)
                for field in ("sameDocuments", "sameSPAStates", "sameWebSockets", "draftRetained"):
                    self.assertTrue(row[field])
                self.assertEqual([len(ticks) for ticks in row["ticks"]], [3, 3, 3])
                for before, parked, restored in zip(*row["ticks"]):
                    self.assertLess(before, parked)
                    self.assertLess(parked, restored)

    def test_chrome_tab_transplant_scroll_and_tail(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-tab-transplant-tail.jsonl").read_text().splitlines()]
        self.assertCountEqual([row["name"] for row in rows],
                              [f"{name}{n}" for name in ("scroll", "blank", "alpha", "order") for n in (1, 2)])
        for row in rows:
            with self.subTest(run=row["name"]):
                mode = row["name"][:-1]
                self.assertEqual(row["states"], [row["states"][0]] * 3)
                tabs = row["park"]["replica"]["tabs"]
                self.assertEqual(len(tabs), 3)
                self.assertEqual([tab["active"] for tab in tabs], [False, True, False])
                for direction in ("park", "restore"):
                    result = row[direction]
                    self.assertTrue(result["sourceClosed"])
                    self.assertEqual(result["replica"]["tabs"], tabs)
                    self.assertEqual(result["offsets"], [[0, 165]] * 3)
                    self.assertEqual(result["offsets"], result["afterRepair"])
                    self.assertEqual(result["first"]["spaces"], [243] if direction == "park" else [1])
                    self.assertEqual(result["sampledPhysical"], direction == "restore")
                    if direction == "park" and mode == "blank":
                        self.assertIn("compositionend", result["early"])
                        self.assertEqual(result["return"], [])
                        self.assertGreater(result["markerAfterBlankAck"][0], 0)
                    else:
                        self.assertEqual((result["early"], result["return"]), ([], ["か"]))
                park = row["park"]
                self.assertEqual(park["sourceAlpha"], [1])
                self.assertGreater(park["markerDuring"][0], 0)
                self.assertEqual(park["markerAfter"][0], 0)
                if mode in ("alpha", "order"):
                    self.assertEqual(park["hideStatus"], 0 if mode == "alpha" else 1000)
                    self.assertGreater(park["markerAfterNativeCall"][0], 0)
                if mode == "scroll":
                    self.assertNotEqual(park["beforeRepair"], park["afterRepair"])
                    self.assertNotEqual(row["restore"]["beforeRepair"], row["restore"]["afterRepair"])
                for history in row["history"]:
                    self.assertEqual(history, [{"id":tab["id"], "steps":[1, 2]} for tab in tabs])

    def test_chrome_tab_transplant(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-tab-transplant.jsonl").read_text().splitlines()]
        expected_scroll = {
            "all": [[165, 165, 165], [0, 165, 165], [0, 165, 0]],
            "active": [[165, 165, 165], [0, 165, 0], [0, 165, 0]],
            "single": [[165], [165], [165]],
        }
        self.assertCountEqual([row["name"] for row in rows],
                              [f"{name}{n}" for name in expected_scroll for n in (1, 2)])
        for row in rows:
            with self.subTest(run=row["name"]):
                self.assertEqual(row["inspectionErrors"], {})
                tabs = row["seedWindow"]["tabs"]
                boxes = [row["seedWindow"]["frame"]]
                for operation, space, physical in (("park", 243, False), ("restore", 1, True)):
                    result = row[operation]
                    self.assertEqual(result["early"], [])
                    self.assertEqual(result["returns"], ["か"])
                    self.assertEqual(result["appearance"], [])
                    self.assertEqual(len(result["menu"]), 1)
                    self.assertTrue(result["window"]["sourceClosed"])
                    dest = result["window"]["window"]
                    boxes.append(dest["frame"])
                    self.assertFalse(dest["focused"])
                    self.assertEqual(dest["tabs"], tabs)
                    self.assertEqual(result["first"][1]["spaces"], [space])
                    self.assertEqual(result["first"][1]["physical"], physical)
                    self.assertEqual(result["positive"][1]["physical"], physical)
                    self.assertGreater(result["marker"][1][0], 0)
                    self.assertGreater(result["marker"][2][1], 0)
                self.assertEqual(boxes[0], boxes[2])
                self.assertEqual(row["park"]["menu"], row["restore"]["menu"])
                self.assertEqual(row["park"]["marker"][2][0], 0)
                self.assertEqual(row["restore"]["marker"][0][0], 0)
                self.assertGreater(row["restore"]["marker"][2][0], 0)
                state = row["states"]
                self.assertEqual([[tab["scroll"] for tab in snapshot] for snapshot in state],
                                 expected_scroll[row["name"][:-1]])
                comparable = [[{k:v for k, v in tab.items() if k != "scroll"} for tab in snapshot]
                              for snapshot in state]
                self.assertEqual(comparable[0], comparable[1])
                self.assertEqual(comparable[0], comparable[2])
                for history in row["history"]:
                    self.assertEqual(history, [{"id":tab["id"], "steps":[1, 2]} for tab in tabs])

    def test_chrome_extension_placement(self):
        trials = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-extension-placement.jsonl").read_text().splitlines()]
        results = {
            "move1": (1, []), "move2": (1, []),
            "resize1": (2, ["key", "main"]), "resize2": (1, []),
            "restoreBounded1": (13, ["key"]), "restoreBounded2": (17, ["key", "main"]),
            "staged1": (10, ["key", "main"]), "staged2": (19, ["key", "main"]),
        }
        self.assertCountEqual([t["name"] for t in trials], [*results, "relaunch1", "relaunch2"])
        for trial in trials:
            name = trial["name"]
            with self.subTest(run=name):
                if name in results:
                    hits, requests = results[name]
                    self.assertEqual(trial["marked"], "か")
                    self.assertEqual(len(trial["front"]), 1)
                    self.assertEqual(len(trial["menu"]), 2)
                    self.assertEqual(trial["before"]["spaces"], [1])
                    self.assertEqual(trial["final"]["spaces"], [243])
                    self.assertFalse(trial["final"]["physical"])
                    self.assertEqual([kind for wid, kind in trial["keyMain"] if wid == trial["b"]], requests)
                    self.assertEqual(trial["marker"][1][0], hits)
                    self.assertEqual(trial["marker"][2][0], 0)
                    self.assertGreater(trial["marker"][2][1], 0)
                    if name == "restoreBounded1":
                        self.assertEqual((trial["early"], trial["return"]), ([], ["か"]))
                    else:
                        self.assertIn("compositionend", trial["early"])
                        self.assertEqual(trial["return"], [])
                else:
                    self.assertEqual(len(trial["physicalIDs"]), 1)
                    self.assertEqual(trial["marker"], 0)
                    self.assertGreater(trial["complete"], 0)
                    self.assertEqual(len(trial["samples"]), 2)
                    before = {window["url"]: window for window in trial["before"]}
                    self.assertEqual(len(before), 2)
                    self.assertCountEqual([update["url"] for update in trial["updates"]], before.keys())
                    for update in trial["updates"]:
                        self.assertEqual(update["before"], update["value"])
                        self.assertNotEqual(update["value"]["id"], before[update["url"]]["id"])
                        frame = [update["value"][key] for key in ("left", "top", "width", "height")]
                        sample = next(sample for sample in trial["samples"] if sample["first"]["frame"] == frame)
                        self.assertEqual(sample["first"]["spaces"], [243])
                        self.assertEqual(sample["first"]["alpha"], 0)
                        self.assertLess(trial["launchNs"], sample["firstNs"])
                        self.assertLess(sample["firstNs"], update["ns"])
                        self.assertLess(update["ns"], sample["positiveNs"])

    def test_minimize_capture_and_fixed_build_composition(self):
        trials = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-minimize-capture.jsonl").read_text().splitlines()]
        captures = [trial for trial in trials if trial["kind"] == "capture"]
        self.assertCountEqual([trial["mode"] for trial in captures],
                              ["control", "focus", "focus", "active", "active", "nopoll", "nopoll"])
        for trial in captures:
            self.assertEqual(len(trial["callbackGapMs"]), 3)
            self.assertGreater(min(trial["callbackGapMs"]), 1000)
            self.assertLess(trial["nextFrameProductionDeltaMs"], 200)
            self.assertGreater(trial["nextFrameAgeMs"], 1000)
            chrome, native = trial["sckChangedInsideGap"]
            self.assertGreater(chrome, 0)
            self.assertGreater(native, 0)
            self.assertEqual(trial["pollSuspended"], trial["mode"] == "nopoll")
        first, second = (trial for trial in trials if trial["kind"] == "compose")
        for trial in (first, second):
            self.assertEqual(trial["texts"], ["代理入力616", "代理入力1196", "代理入力1661"])
            self.assertEqual(trial["canvasAdvanced"], [True, True, True])
            self.assertEqual((trial["mark"], trial["commitOnReturn"], trial["earlyStops"]), ("か", "か", []))
            self.assertEqual((trial["markerWindows"], trial["markerFrames"]), ([616, 1196], 0))
            self.assertGreater(trial["physicalFrames"], 0)
        self.assertEqual(second["counterAfter"], [n + 1 for n in first["counterAfter"]])

    def test_installed_relaunch_layout_and_idle_heartbeats(self):
        layout, *idle = (json.loads(line) for line in Path(__file__).with_name(
            "chrome-engine-relaunch.jsonl").read_text().splitlines())
        self.assertNotEqual(layout["pidBefore"], layout["pidAfter"])
        self.assertTrue(layout["restoreLastSession"] and layout["silentDebuggerExtensionAPI"])
        self.assertTrue(layout["appReportedRestored"])
        self.assertEqual(layout["after"], layout["before"])
        self.assertEqual(layout["fixtureTabsAfter"], layout["fixtureTabsBefore"])
        self.assertEqual(len(idle), 2)
        for trial in idle:
            self.assertGreater(trial["seconds"], 300)
            self.assertEqual(trial["successfulPollReadbacks"], 32)
            self.assertEqual(trial["registeredDuringIdle"], 0)
            self.assertEqual(trial["postIdleTitle"], "Parachute Debugger B")

    def test_installed_relay_download_race_and_timing(self):
        relay, race, timing = (json.loads(line) for line in Path(__file__).with_name(
            "chrome-engine-installed.jsonl").read_text().splitlines())
        self.assertLess(relay["gateNs"], relay["lastRelayPageEventNs"])
        self.assertLess(relay["lastRelayPageEventNs"], relay["intentionalReturnNs"])
        self.assertLess(relay["intentionalReturnNs"], relay["compositionEndNs"])
        self.assertEqual(relay["humanStopsDuringRelay"], [])
        self.assertEqual(relay["humanCommit"], "か")
        self.assertEqual(relay["humanViewport"], [640, 453])
        self.assertEqual((relay["unauthorizedStatus"], relay["wrongWindowStatus"]), (401, 400))
        self.assertTrue(relay["allCommandsAcknowledged"] and relay["navigated"])
        self.assertEqual((relay["counter"], relay["value"], relay["scrollY"]), (1, "代理入力", 95))
        self.assertEqual(relay["dragButtons"], [1, 1, 1, 0])
        self.assertFalse(race["hasTabId"] or race["hasWindowId"] or race["humanAttributed"])
        self.assertTrue(race["aiAttributedByReturnedId"])
        for human in race["humanCreatedNs"]:
            self.assertLess(race["suppressedNs"], human)
            self.assertLess(human, race["restoredNs"])
        self.assertLess(race["restoredNs"], race["controlNs"])
        self.assertFalse(race["humanBubbleSampledDuringRace"])
        self.assertTrue(race["humanBubbleSampledAfterRestoration"])
        self.assertEqual(timing["relayDispatches"], 0)
        self.assertEqual(timing["holdMs"], [35, 125, 125, 35])
        self.assertEqual(timing["commits"], [9] * 4)
        self.assertEqual(timing["substitutions"], [0, 1, 0, 0])

    def test_registered_workspace_and_profile_download_ui(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-workspace-relay.jsonl").read_text().splitlines()]
        self.assertEqual(len(rows), 8)
        trials = {row["trial"]: row for row in rows}
        for i in (1, 2):
            with self.subTest(trial=i):
                for arm in ("ui", "frame", "public"):
                    row = trials[f"{arm}-{i}"]
                    self.assertLess(row["gateNs"], row["startNs"])
                    self.assertEqual(row["bSpaces"], [42])
                    self.assertEqual(row["newPhysicalIds"], [])
                    self.assertEqual(row["aUnfocused"], [])
                    self.assertEqual(row["keyMain"], [])
                    self.assertEqual({wid for wid, status in row["focusReads"] if status == 0}, {963})
                    self.assertGreater(row["completeFrames"], 0)
                    self.assertEqual(row["markerFrames"], 0)
                ui = trials[f"ui-{i}"]
                self.assertTrue(ui["fixtureMatched"])
                self.assertEqual(ui["aKeys"], {"Enter": 1})
                self.assertEqual(ui["aCommits"], ["か"])
                frame = trials[f"frame-{i}"]
                self.assertTrue(frame["inactiveMarkerTab"])
                self.assertEqual(frame["aCommits"], ["か"])
                proxy, received, closed = frame["frameEvents"]
                self.assertTrue(proxy["handle"])
                self.assertEqual(proxy["spa"], "#spa")
                self.assertEqual(proxy["readableLocation"], "undefined")
                self.assertEqual(received["data"], {"probe": 42})
                self.assertFalse(received["trusted"])
                self.assertFalse(received["source"])
                self.assertFalse(received["opener"])
                self.assertTrue(closed["closed"])
                public = trials[f"public-{i}"]
                self.assertTrue(public["inactiveDonations"])
                self.assertEqual(public["errors"], [])
                self.assertEqual(public["views"][0]["entry"], "Japanese language")
                self.assertIn("Search results", public["views"][-2]["title"])
                self.assertEqual(public["views"][-1]["title"], "Japanese language - Wikipedia")
                self.assertEqual(public["views"][-1]["y"], 550)
                self.assertGreater(public["screencast"]["distinct"], 1)
                for row in (public, trials[f"human-only-{i}"]):
                    self.assertEqual(row["aKeys"], {"Enter": 18, "k": 17, "a": 17})
                    self.assertEqual(row["aClicks"], 6)
                    self.assertEqual(len(row["aCommits"]), 18)
                    self.assertIn("あ", row["aCommits"])
                    self.assertLess(max(row["aCommitLagMs"]), 550)

    def test_chrome_preflight_routes(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-preflight.jsonl").read_text().splitlines()]
        arms = {
            "Tab-hookBlank": "hookBlank", "Tab-hookOpen": "hookOpen",
            "Window-hookBlank": "hookBlank", "Window-hookOpen": "hookOpen",
            "activate": "activateRouted", "beforeunload": "beforeunload",
            "apiDownload": "apiDownload", "browserDownload": "browserDownload",
        }
        self.assertEqual(len(rows), 2 * len(arms))
        by_name = {row["run"]: row for row in rows}
        for arm, op in arms.items():
            for trial in (1, 2):
                run = f"preflight-{arm}-{trial}"
                with self.subTest(run=run):
                    row = by_name[run]
                    self.assertEqual(row["operation"], op)
                    self.assertLess(row["markedNs"], row["readyNs"])
                    self.assertLess(row["readyNs"], row["issuedNs"])
                    self.assertLess(row["endNs"], row["returnNs"])
                    self.assertEqual(row["aStops"], [])
                    self.assertEqual(row["committed"], "か")
                    self.assertEqual(row["initialAX"], 963)
                    self.assertEqual(row["axChanges"], [])
                    self.assertEqual(row["appearance"], [])
                    self.assertGreater(row["physicalCapture"]["complete"], 0)
                    self.assertEqual(row["physicalCapture"]["markerFrames"], 0)
                    page = row["page"]
                    windows = row["firstOnScreen"]
                    reply = next(result for result in row["api"] if result.get("op") == op)
                    if op in ("hookBlank", "hookOpen"):
                        routed = next(result for result in row["api"] if result.get("event") == "preRouted")
                        self.assertFalse(routed["active"])
                        self.assertEqual(routed["source"], "open" if op == "hookOpen" else "blank")
                        child = next(event for event in page if event["role"] == "N" and event["kind"] == "load")
                        self.assertFalse(child["focused"])
                        if arm.startswith("Tab"):
                            self.assertEqual((routed["route"], routed["windowId"]), ("tab", 166260892))
                            self.assertEqual(windows, [])
                        else:
                            self.assertEqual(routed["route"], "window")
                            self.assertEqual(len(windows), 1)
                            self.assertEqual(windows[0]["frame"], [-1170, 135, 640, 540])
                            self.assertEqual(windows[0]["spaces"], [42])
                            self.assertFalse(windows[0]["physical"])
                        if op == "hookOpen":
                            self.assertFalse(next(event["hasHandle"] for event in page
                                                  if event["kind"] == "window-open-return"))
                    elif op == "activateRouted":
                        self.assertTrue(reply["value"]["active"])
                        self.assertEqual(reply["value"]["windowId"], 166260892)
                        self.assertIn(("N", "visible"), [(event["role"], event["visibility"]) for event in page])
                    elif op == "beforeunload":
                        self.assertEqual(windows, [])
                        self.assertIn("beforeunload-blocked", [result.get("event") for result in row["api"]])
                        self.assertEqual([event["role"] for event in page if event["kind"] == "load"], ["D"])
                        self.assertNotIn("beforeunload", [event["kind"] for event in page])
                    elif op == "apiDownload":
                        self.assertGreater(reply["value"], 0)
                        self.assertEqual(row["download"]["bytes"], 28)
                        self.assertTrue(row["download"]["matchesFixture"])
                        self.assertTrue(any(window["physical"] for window in windows))
                    else:
                        self.assertFalse(reply["value"]["browserTargetListed"])
                        self.assertFalse(reply["value"]["attached"])
                        self.assertIn("No target with given id browser", reply["value"]["error"])

    def test_chrome_foreground_window_birth(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-foreground-dialogs.jsonl").read_text().splitlines()]
        anchor = next(row for row in rows if row["arm"] == "anchor")
        self.assertEqual(anchor["firstOnScreen"]["spaces"], [42])
        self.assertEqual(anchor["appearance"], [])
        windows = [row for row in rows if row["arm"] == "window"]
        for op, count, space in (("unfocusedWindow", 4, 1), ("boundedWindow", 4, 42),
                                 ("spawnBlank", 2, None), ("spawnPopup", 2, 42)):
            trials = [row for row in windows if row["operation"] == op]
            self.assertEqual(len(trials), count)
            for row in trials:
                with self.subTest(run=row["run"]):
                    self.assertLess(row["markedNs"], row["observerReadyNs"])
                    self.assertLess(row["observerReadyNs"], row["issuedNs"])
                    self.assertEqual(row["initialAX"], 963)
                    self.assertGreater(row["physicalCapture"]["complete"], 0)
                    self.assertEqual(row["physicalCapture"]["markerFrames"], 0)
                    self.assertEqual([sample["spaces"] for sample in row["firstOnScreen"]],
                                     [] if space is None else [[space]])
                    if op.startswith("spawn"):
                        self.assertIn("compositionend", row["aStops"])
                        self.assertEqual({request[2] for request in row["appearance"]},
                                         {"key", "main"})
                        routed = next(event for event in row["api"] if event.get("event") == "tabRouted")
                        created = next(event for event in row["api"] if event.get("event") == "tabCreated")
                        self.assertLess(created["ns"], routed["ns"])
                        if op == "spawnPopup":
                            self.assertLess(routed["ns"], row["firstNontransparent"][0]["ns"])
                    else:
                        self.assertEqual(row["appearance"], [])
                        self.assertEqual(row["aStops"], [])
        self.assertGreater(next(row["markerFrames"] for row in rows if row["arm"] == "marker-control"), 0)

    def test_chrome_dialogs_and_proxy(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-foreground-dialogs.jsonl").read_text().splitlines()]
        for mode in ("native", "managed"):
            for op in ("alert", "confirm", "beforeunload", "openFile", "savePanel"):
                trials = [row for row in rows if row["arm"] == mode and row["operation"] == op]
                self.assertEqual(len(trials), 2)
                for row in trials:
                    with self.subTest(mode=mode, run=row["run"]):
                        self.assertLess(row["markedNs"], row["issuedNs"])
                        interrupted = op == "beforeunload" or (mode == "native" and op in ("openFile", "savePanel"))
                        self.assertEqual("compositionend" in row["aStops"], interrupted)
                        if interrupted:
                            self.assertIn("key", [request[2] for request in row["appearance"]])
                        if mode == "managed":
                            events = [event.get("event") for event in row["api"]]
                            if op in ("openFile", "savePanel"):
                                self.assertIn("Page.fileChooserOpened", events)
                                self.assertEqual(row["firstOnScreen"], [])
                                if op == "savePanel":
                                    self.assertEqual(row["page"][0]["error"], "AbortError")
                            else:
                                self.assertIn("handledDialog", events)
        download = next(row for row in rows if row["arm"] == "download-command")
        self.assertTrue(download["errors"])
        self.assertTrue(all("-32601" in error for error in download["errors"]))
        proxy = next(row for row in rows if row["arm"] == "proxy")
        self.assertLess(proxy["markedNs"], proxy["issuedNs"])
        self.assertEqual(proxy["aStops"], [])
        self.assertEqual(proxy["acknowledgments"], 10)
        self.assertEqual((proxy["clicks"], proxy["buttons"], proxy["text"], proxy["scroll"]),
                         ([1], [1, 1, 1, 0], ["代理入力"], [95]))
        self.assertEqual(proxy["committed"], "か")

    def test_silent_debugger_trials(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "silent-debugger.jsonl").read_text().splitlines()]
        for arm in ("input", "screencast", "inactive-tab", "minimized", "unfocused"):
            trials = [row for row in rows if row["arm"] == arm]
            self.assertEqual([row["trial"] for row in trials], [1, 2], arm)
            for row in trials:
                with self.subTest(arm=arm, trial=row["trial"]):
                    if arm in ("input", "screencast", "inactive-tab"):
                        self.assertEqual(row["aStopsBeforeReturn"], [])
                        self.assertEqual(row["committed"], "か")
                    if arm == "input":
                        self.assertLess(row["markedNs"], row["attachNs"])
                        self.assertEqual(row["warning"], {"A": False, "B": False})
                        self.assertEqual(row["aViewportBefore"], row["aViewportAtReturn"])
                        self.assertEqual((row["bClick"], row["bDrag"], row["bText"]), (1, [1, 1, 1, 0], "x日本語"))
                        self.assertTrue(row["bNavigated"])
                    if arm == "screencast":
                        self.assertLess(row["markedNs"], row["startNs"])
                        self.assertLessEqual(row["bFrame"][0] + row["bFrame"][2], 0)
                        self.assertGreater(row["distinct"], 1)
                        self.assertLessEqual(row["distinct"], row["frames"])
                    if arm == "inactive-tab":
                        self.assertLess(row["markedNs"], row["createNs"])
                        self.assertNotEqual(row["aWindow"], row["bWindow"])
                        self.assertEqual(row["presentIn"], [row["bWindow"]])
                        self.assertFalse(row["active"])
                        self.assertEqual((row["text"], row["visibility"]), ("日本語", "hidden"))
                    if arm in ("minimized", "unfocused"):
                        self.assertGreater(row["physicalCapture"]["complete"], 0)
                        self.assertEqual(row["physicalCapture"]["markerFrames"], 0)
                    if arm == "minimized":
                        self.assertTrue(row["axBeforeRestore"]["minimized"])
                        self.assertEqual(row["axBeforeRestore"]["spaces"], [])
                        self.assertGreaterEqual(row["physicalOnScreenFrame"][0], 0)
                        self.assertEqual(row["activeAppearance"], ["key", "main"])
                        self.assertEqual(row["aStops"], ["blur", "compositionend"])
                    if arm == "unfocused":
                        born = row["firstOnScreen"]
                        self.assertLessEqual(born["frame"][0] + born["frame"][2], 0)
                        self.assertLess(born["ns"], row["externalAXCreatedNs"])
                        self.assertEqual(row["activeAppearance"], [])
                        self.assertIsNone(row["markedTextGate"])
        self.assertGreater(rows[-1]["physicalCapture"]["markerFrames"], 0)

    def test_debugger_matrix(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "fixture-debugger.jsonl").read_text().splitlines()]
        results = [row for row in rows if row["channel"] == "/debugger-result"]
        self.assertEqual([row["op"] for row in results],
                         ["attach", "click", "canvas", "keys", "navigate", "tab", "window",
                          "capture", "capture", "capture"])
        self.assertTrue(all("value" in row and "error" not in row for row in results))
        self.assertEqual([row["value"] for row in results[-3:]],
                         [{"frames": n, "distinct": n} for n in (25, 1, 21)])
        a = [row for row in rows if row.get("role") == "A"]
        for start, end in [(13_830_000_458, results[-2]), (103_803_823_625, results[-1])]:
            self.assertEqual([row for row in a if start < row["ns"] <= end["ns"]
                              and row["kind"] in ("blur", "compositionend", "keydown")], [])
            marked = [row for row in a if row["ns"] <= start and row["kind"] == "input"]
            self.assertTrue(marked[-1]["composing"])
            self.assertEqual(marked[-1]["marked"], "か")
        self.assertEqual(a[-1]["kind"], "compositionend")
        self.assertTrue(a[-1]["focused"])
        b = [row for row in rows if row.get("role") == "B"]
        self.assertEqual([row["count"] for row in b if row["kind"] == "click"], [1])
        self.assertEqual([row["buttons"] for row in b if "buttons" in row], [1, 1, 1, 0])
        self.assertEqual([row["value"] for row in b if row["kind"] == "input"], ["x", "x日本語"])
        self.assertTrue(any("navigated=1" in row.get("url", "") for row in b))
