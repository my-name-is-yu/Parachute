import json
from pathlib import Path
import unittest


class ForegroundParkRelayEvidenceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = Path(__file__).with_name("foreground-park-relay.jsonl")
        cls.rows = [json.loads(line) for line in path.read_text().splitlines()]

    def check_relays(self, row):
        self.assertEqual(row["before"]["chromeAXFocusedWID"], row["wid"])
        self.assertEqual(row["before"]["front"], row["human"])
        self.assertEqual(row["after"]["front"], row["human"])
        self.assertEqual(row["after"]["spaces"], [row["target"]])
        self.assertNotEqual(row["before"]["spaces"], row["after"]["spaces"])
        self.assertEqual(row["returned"]["chromeAXFocusedWID"], row["a"])
        self.assertEqual(row["final"]["chromeAXFocusedWID"], row["a"])
        self.assertEqual(row["final"]["front"], row["chrome"])
        self.assertEqual(row["commit"], "か")
        stream = row["stream"]
        self.assertEqual(stream["wid"], row["wid"])
        self.assertGreater(stream["distinctHashes"], 1)
        self.assertGreaterEqual(stream["complete"], stream["distinctHashes"])
        effects = {}
        for operation, result, events, early, _ in row["relays"]:
            self.assertEqual(result[0], 0)
            self.assertEqual(early, [])
            effects[operation] = events
        self.assertTrue(any(e["kind"] == "count" and e["clicks"] == 1 for e in effects["relay-click"]))
        self.assertTrue(any(e["kind"] == "input" and e["value"] == "にほんご比較"
                            for e in effects["relay-fixture-value"]))
        self.assertTrue(any(e["kind"] == "scroll" and e["scroll"] == 160 for e in effects["relay-scroll"]))
        self.assertTrue(any(e["kind"] == "canvas-mousedown" and e["metaKey"]
                            for e in effects["relay-fixture-canvas"]))

    def test_two_research_trials(self):
        trials = [row for row in self.rows if row.get("stage") == "result" and row["mode"] == "parachute:relay"]
        self.assertEqual(len(trials), 2)
        for row in trials:
            with self.subTest(rep=row["rep"]):
                self.check_relays(row)

    def test_installed_relays_and_restore_readback(self):
        trial, = [row for row in self.rows if row.get("stage") == "installed-relays"]
        self.check_relays(trial)
        restore, = [row for row in self.rows if row.get("stage") == "restore-mismatch"]
        self.assertEqual(restore["expected"]["frame"], trial["before"]["frame"])
        self.assertEqual(restore["observed"]["spaces"], restore["expected"]["spaces"])
        self.assertNotEqual(restore["observed"]["frame"][:2], restore["expected"]["frame"][:2])

    def test_installed_restore_matches_pre_park_state(self):
        trial, = [row for row in self.rows if row.get("stage") == "result" and row["mode"] == "installed:relay"]
        self.check_relays(trial)
        before_action, = [row for row in self.rows if row.get("stage") == "before-restore-action"]
        readback, = [row for row in self.rows if row.get("stage") == "restore-readback"]
        after_return, = [row for row in self.rows if row.get("stage") == "restore-return"]
        self.assertEqual(before_action["ime"], [])
        self.assertEqual(readback["events"], [])
        self.assertEqual(after_return["commit"], "か")
        for state in (trial["restored"], readback["state"], after_return["state"]):
            self.assertEqual(state["frame"], trial["before"]["frame"])
            self.assertEqual(state["spaces"], trial["before"]["spaces"])
            self.assertEqual(state["front"], trial["chrome"])
            self.assertEqual(state["chromeAXFocusedWID"], trial["a"])
