import json
from pathlib import Path
import unittest


class ChromeDisplaySetupEvidenceTest(unittest.TestCase):
    def test_shift_did_not_require_migration_or_application_activation(self):
        path = Path(__file__).with_name("chrome-display-setup.jsonl")
        trace = [json.loads(line) for line in path.read_text().splitlines()]
        geometry = [row for row in trace if "windows" in row]
        a, b = zip(*(row["windows"] for row in geometry))
        self.assertEqual({tuple(window["frame"]) for window in a}, {(60, 110, 640, 540)})
        self.assertEqual([window["frame"][0] for window in b], [830, 830, 830, 60])
        self.assertTrue(all(window["spaces"] == [1] for window in a + b))
        self.assertTrue(all(window["physical"] and window["onScreen"] for window in b))
        self.assertEqual({row["front"] for row in trace}, {11754})
        self.assertEqual([row["id"] for row in trace if row["kind"] == "focus" and row["status"] == 0],
                         [2905, 2905])
