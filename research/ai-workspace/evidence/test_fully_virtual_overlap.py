import json
from pathlib import Path
import unittest


class FullyVirtualOverlapEvidence(unittest.TestCase):
    def test_owned_window_capture_and_display_visibility_are_separate(self):
        row = json.loads(Path(__file__).with_name("owned-overlap.jsonl").read_text())
        self.assertEqual(row["scale"], 2)
        arms = {arm["requestedStepPt"]: arm for arm in row["arms"]}
        self.assertEqual(len(set(arms[0]["x"])), 1)
        self.assertTrue(all(count > 1 for count in arms[0]["windowDistinct"]))
        self.assertEqual(arms[0]["displayDistinct"][1:], [None, None])
        self.assertEqual(len(set(arms[0.5]["x"])), 2)
        self.assertEqual(arms[0.5]["moveStatus"], [0, 0, 0])
        self.assertEqual(arms[1]["x"], list(range(arms[1]["x"][0], arms[1]["x"][0] - 3, -1)))
        self.assertTrue(all(count > 1 for count in arms[1]["displayDistinct"]))

    def test_stack_liveness_requires_distinct_frames_and_verified_spacing(self):
        rows = Path(__file__).with_name("fully-virtual-overlap.jsonl").read_text().splitlines()
        trials = {row["scale"]: row for row in map(json.loads, rows)}
        self.assertEqual(set(trials), {1, 2})
        for scale, run in trials.items():
            self.assertEqual(run["restore"]["frame"], run["original"])
            self.assertEqual(run["blur"], [])
            self.assertEqual([end["value"] for end in run["end"]], ["か"])
            self.assertGreater(run["end"][0]["ns"], run["returnNs"])
            arms = {arm["arm"]: arm for arm in run["arms"]}
            for arm in arms.values():
                self.assertTrue(arm["axMatches"])
                self.assertEqual(arm["focus"], "Parachute Debugger A - Google Chrome")
                vx, vy, width, height = arm["V"]
                for window in arm["order"]:
                    x, y, w, h = window["cg"]
                    self.assertEqual((w, h), (540, 320))
                    self.assertTrue(vx <= x and x + w <= vx + width <= 0)
                    self.assertTrue(vy <= y and y + h <= vy + height)
            for label in ("no-overlap", "one-point", "after-restore-one-point"):
                arm = arms[label]
                ids = {str(window["wid"]) for window in arm["order"]}
                self.assertEqual(set(arm["display"]["distinctByWindow"]), ids)
                self.assertTrue(all(count > 1 for count in arm["display"]["distinctByWindow"].values()))
                self.assertTrue(all(window["distinct"] > 1 for window in arm["windows"]))
            for label in ("one-point", "after-restore-one-point"):
                xs = [window["cg"][0] for window in arms[label]["order"]]
                self.assertEqual([(front - back) * scale for front, back in zip(xs, xs[1:])],
                                 [scale] * (len(xs) - 1))
            exact = arms["exact"]
            self.assertEqual(len({tuple(window["cg"]) for window in exact["order"]}), 1)
            self.assertEqual(sum(window["distinct"] == 1 for window in exact["windows"]), 2)
        rounded = trials[2]["arms"][2]
        self.assertEqual(rounded["arm"], "one-pixel")
        self.assertEqual(len({window["cg"][0] for window in rounded["order"]}), 2)
        self.assertEqual(sum(window["distinct"] == 1 for window in rounded["windows"]), 1)
