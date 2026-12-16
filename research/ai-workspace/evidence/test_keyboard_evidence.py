from collections import Counter
import json
from pathlib import Path
import unittest


class KeyboardEvidenceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = Path(__file__).with_name("keyboard-independence.jsonl")
        cls.rows = [json.loads(line) for line in path.read_text().splitlines()]

    def test_value_relay_matches_order_and_ime_control(self):
        rows = [row for row in self.rows if row["arm"] in ("hid:value", "pid:value")]
        self.assertEqual(Counter(r["arm"] for r in rows), {"hid:value": 2, "pid:value": 2})
        for row in rows:
            stage = "hid" if row["arm"] == "hid:value" else "annotated"
            self.assertEqual(row["aiTapCounts"], {stage + ":down:drop": 5, stage + ":up:drop": 5})
            self.assertEqual([action["index"] for action in row["proxy"]], list(range(5)))
            self.assertEqual([event[1] for event in row["bDOM"] if event[0] == "keyboard-value"],
                             ["x", "x日本語", "x日本語y"])
            self.assertEqual([event[2] for event in row["bDOM"] if event[0] == "submit"], [1])
            self.assertEqual(row["front"], row["a"])
            self.assertFalse(row["panel"]["key"])
            self.assertEqual([key[0] for key in row["keys"]["A"]], ["KeyK", "KeyA"] * 6)
            commits = [event for event in row["composition"] if event["kind"] == "actual-commit"]
            self.assertEqual(commits, [{"kind": "actual-commit", "early": False, "value": "か" * 7}])

    def test_later_tap_is_required_for_targeted_baseline(self):
        rows = [row for row in self.rows if row["arm"] == "pid:none"]
        self.assertEqual(len(rows), 2)
        for row in rows:
            self.assertEqual(row["aiTapCounts"], {"annotated:down": 5, "annotated:up": 5})
            self.assertEqual(row["front"], row["b"])
            self.assertIn("blur", [event["kind"] for event in row["composition"]])
