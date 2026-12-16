from collections import Counter
import json
from pathlib import Path
import unittest


class WindowAnchorEvidenceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = Path(__file__).with_name("window-anchor.jsonl")
        cls.rows = [json.loads(line) for line in path.read_text().splitlines()]

    def test_geometry_anchor_changes_recipient_not_composition_outcome(self):
        trials = [row for row in self.rows if row.get("stage") == "result"
                  and row["mode"].endswith(":geometry")]
        self.assertEqual(Counter(row["mode"] for row in trials),
                         {"chrome:geometry": 2, "peer:geometry": 2, "removed:geometry": 2})
        for row in trials:
            with self.subTest(mode=row["mode"], rep=row["rep"]):
                self.assertEqual(row["parkedAnchor"]["spaces"], [row["target"]])
                self.assertEqual(row["end"]["spaces"], [row["target"]])
                self.assertEqual(row["end"]["front"], row["chrome"])
                self.assertEqual(set(row["early"]), {"blur", "compositionend"})
                self.assertIsNone(row["relays"])
                self.assertIsNone(row["rendering"])
                if row["mode"] == "chrome:geometry":
                    self.assertEqual(row["steps"][0]["result"], 1000)
                    self.assertEqual(row["end"]["chromeAXFocusedWID"], row["anchor"])
                    order = row["end"]["onScreenOrder"]
                    self.assertLess(order.index(row["anchor"]), order.index(row["wid"]))
                    move = row["steps"][-1]["messages"]
                    self.assertTrue(any("resign key appearance" in m for m in move))
                    self.assertFalse(any("set active" in m for m in move))
                    messages = [m for _, m in row["anchorServerThroughCleanup"]]
                else:
                    self.assertEqual(row["end"]["chromeAXFocusedWID"], row["wid"])
                    messages = row["steps"][-1]["messages"]
                for appearance in ("key", "main"):
                    self.assertTrue(any(f"set active {appearance} appearance" in m for m in messages))

    def test_controls_isolate_restore_from_minimized_park(self):
        trials = [row for row in self.rows if row.get("stage") == "result"
                  and row["mode"] in ("peer:restore", "removed:restore")]
        self.assertEqual(Counter(row["mode"] for row in trials),
                         {"peer:restore": 2, "removed:restore": 2})
        for row in trials:
            park, restore = row["steps"][-2:]
            self.assertTrue(park["state"]["minimized"])
            self.assertEqual(park["state"]["chromeAXFocusedWID"], row["a"])
            self.assertFalse(any("set active" in m for m in park["messages"]))
            self.assertFalse(restore["state"]["minimized"])
            for appearance in ("key", "main"):
                self.assertTrue(any(f"set active {appearance} appearance" in m
                                    for m in restore["messages"]))
            self.assertEqual(set(row["early"]), {"blur", "compositionend"})

    def test_chrome_anchor_needs_a_fresh_composition_before_restore(self):
        trials = [row for row in self.rows if row.get("stage") == "result"
                  and row["mode"] == "chrome:restore"]
        self.assertEqual(len(trials), 2)
        for row in trials:
            park, restore = row["steps"][-2:]
            self.assertTrue(row["regated"])
            self.assertTrue(park["state"]["minimized"])
            self.assertEqual(park["state"]["chromeAXFocusedWID"], row["anchor"])
            self.assertEqual(set(row["prepEarly"]), {"blur", "compositionend"})
            self.assertEqual(set(row["early"]), {"blur", "compositionend"})
            self.assertFalse(restore["state"]["minimized"])
            self.assertEqual(row["end"]["chromeAXFocusedWID"], row["wid"])
            for appearance in ("key", "main"):
                request = f"set active {appearance} appearance"
                self.assertTrue(any(request in m for m in row["prepAnchorMessages"]))
                self.assertTrue(any(request in m for m in restore["messages"]))
