from collections import Counter
import json
from pathlib import Path
import unittest


class ActivePlacementRetryEvidenceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = Path(__file__).with_name("active-placement-retry.jsonl")
        cls.rows = [json.loads(line) for line in path.read_text().splitlines()]

    def test_inactive_chrome_focus_and_actual_return_key_are_distinct(self):
        trials = [row for row in self.rows if row.get("stage") == "result"
                  and row["mode"] in ("parachute:tab", "parachute:click")]
        self.assertEqual(Counter(row["mode"] for row in trials),
                         {"parachute:tab": 2, "parachute:click": 2})
        for row in trials:
            with self.subTest(mode=row["mode"], rep=row["rep"]):
                self.assertNotEqual(row["human"], row["chrome"])
                self.assertEqual(row["before"]["front"], row["human"])
                self.assertEqual(row["after"]["front"], row["human"])
                self.assertEqual(row["after"]["spaces"], [row["target"]])
                self.assertEqual(row["after"]["chromeAXFocusedWID"], row["wid"])
                self.assertFalse(any("set active" in msg and
                                     f"window {row['wid']:x} " in msg for _, msg, _ in row["server"]))
                self.assertEqual(row["returned"]["front"], row["chrome"])
                self.assertEqual(row["returned"]["chromeAXFocusedWID"], row["a"])
                probes = [e for e in row["keys"] if e["kind"] == "next-key"]
                self.assertEqual([(e["role"], e["key"]) for e in probes], [("A", "7")])

    def test_physical_cursor_and_floating_window_do_not_pin_menu_bar(self):
        trials = [row for row in self.rows if row.get("stage") == "result" and row["mode"] == "pinned"]
        self.assertEqual(len(trials), 2)
        for row in trials:
            with self.subTest(rep=row["rep"]):
                states = [sample for sample in row["displayTrace"] if sample["state"]]
                initial = states[0]["state"]
                final = states[-1]["state"]
                self.assertEqual(initial["displays"], final["displays"])
                self.assertNotEqual(initial["menuBar"], final["menuBar"])
                self.assertTrue(all(sample["state"]["cursor"] == [300, 325] for sample in states))
                floating = next(item["window"] for item in self.rows if item.get("stage") == "regular-parachute"
                                and item["batch"] == row["batch"])
                self.assertEqual(floating["layer"], 3)
                self.assertLess(floating["box"]["X"] + floating["box"]["Width"], row["after"]["frame"][0])
                virtual = next(d for d in final["displays"] if d["currentSpace"] == row["target"])
                self.assertEqual(final["menuBar"], virtual["uuid"])
                first_virtual = next(sample for sample in states if sample["state"]["menuBar"] == virtual["uuid"])
                key = next(tick for tick, msg, _ in row["server"]
                           if f"window {row['wid']:x} set active key appearance" in msg)
                self.assertGreater(key, first_virtual["menuRead"])
                self.assertEqual(row["after"]["chromeAXFocusedWID"], row["wid"])
