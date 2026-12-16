import json
from pathlib import Path
import unittest


class FixtureDebuggerEvidence(unittest.TestCase):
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
