import json
from pathlib import Path
import unittest


class PointerRouteEvidenceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = Path(__file__).with_name("pointer-route-matrix.jsonl")
        cls.rows = [json.loads(line) for line in source.read_text().splitlines()]

    def test_inverted_and_corrected_native_delivery(self):
        phases = {row["phase"]: row for row in self.rows if "phase" in row}
        inverted = phases["filter-inverted"]
        corrected = phases["filter-explicit"]
        self.assertEqual(inverted["nativeCallbacks"]["down:False"], 8)
        self.assertEqual(inverted["aiRelayFull"], 0)
        self.assertEqual(corrected["nativeCallbacks"]["down:True"], 8)
        self.assertEqual(corrected["aiRelayFull"], 8)
        self.assertEqual(sum(corrected["humanReceived"].values()), 100)

    def test_tap_drop_does_not_imply_cursor_isolation(self):
        trials = {(row["route"], row["dropAt"], row["test"]): row
                  for row in self.rows if "route" in row}
        self.assertEqual(len(trials), 34)
        for route in ("hid", "session"):
            click = trials[route, route, "click"]
            self.assertTrue(all(event["drop"] and event["stage"] == route for event in click["tap"]))
            self.assertEqual(click["proxyCallbacks"], [])
            self.assertEqual(click["maxDistance"], 1280)
            self.assertTrue(click["nsEventMoved"])
            self.assertGreater(click["physicalAbsentFrames"], 0)
        pid = trials["pid", "none", "click"]
        self.assertEqual(pid["proxyCallbacks"], ["down", "up"])
        self.assertEqual(pid["maxDistance"], 0)
        self.assertFalse(pid["nsEventMoved"])
        self.assertEqual(trials["pid", "annotated", "click"]["proxyCallbacks"], [])
