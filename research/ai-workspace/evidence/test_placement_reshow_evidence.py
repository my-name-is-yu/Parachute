from collections import Counter
import json
from pathlib import Path
import unittest


class PlacementReshowEvidenceTest(unittest.TestCase):
    def test_parked_window_readback_distinguishes_restore_from_noop(self):
        path = Path(__file__).with_name("placement-reshow.jsonl")
        rows = [json.loads(line) for line in path.read_text().splitlines()]
        trials = [row for row in rows if "wid" in row]
        self.assertEqual(Counter(row["mode"] for row in trials),
                         {"order-in": 2, "float": 2, "dock-restore": 2, "dock-menu": 2})
        for trial in trials:
            with self.subTest(mode=trial["mode"], rep=trial["rep"]):
                _, parked, operation = trial["steps"]
                self.assertTrue(parked["state"]["minimized"])
                self.assertFalse(parked["state"]["listedOnScreen"])
                self.assertEqual(parked["state"]["spaces"], [trial["target"]])
                result = operation["state"]
                self.assertEqual(result["spaces"], [trial["target"]])
                self.assertEqual(result["front"], trial["chrome"])
                messages = [entry["message"] for entry in operation["appearance"]]
                if trial["mode"] == "dock-menu":
                    self.assertEqual(operation["result"], {"open": 0, "press": 0})
                    self.assertFalse(result["minimized"])
                    self.assertTrue(result["listedOnScreen"])
                    for kind in ("key", "main"):
                        self.assertTrue(any(f"set active {kind} appearance" in m for m in messages))
                    self.assertEqual(trial["early"], ["blur", "compositionend"])
                    self.assertFalse(trial["focusKept"])
                else:
                    self.assertTrue(result["minimized"])
                    self.assertFalse(result["listedOnScreen"])
                    self.assertFalse(any("set active" in m for m in messages))
                    self.assertEqual(trial["early"], [])
                    self.assertTrue(trial["focusKept"])
