import json
from pathlib import Path
import unittest


class ActivePlacementEvidenceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        evidence = Path(__file__).with_name("active-placement.jsonl")
        cls.rows = [json.loads(line) for line in evidence.read_text().splitlines()]

    def test_menu_display_switch_precedes_active_appearance_in_foreground(self):
        trials = [row for row in self.rows if row.get("stage") == "result"]
        self.assertEqual(len(trials), 2)
        for row in trials:
            with self.subTest(rep=row["rep"]):
                self.assertEqual(row["ime"], ["blur", "compositionend"])
                self.assertEqual(row["before"]["chromeAXFocusedWID"], row["a"])
                self.assertEqual(row["after"]["chromeAXFocusedWID"], row["wid"])
                states = [sample for sample in row["displayTrace"] if sample["state"]]
                initial = states[0]["state"]
                final = states[-1]["state"]
                self.assertEqual(initial["membership"], [1])
                self.assertEqual(final["membership"], [row["target"]])
                self.assertEqual(initial["displays"], final["displays"])
                self.assertEqual(initial["primary"], final["primary"])
                self.assertEqual(initial["appKitMain"], initial["primary"])
                self.assertNotEqual(final["appKitMain"], final["primary"])
                virtual = next(d for d in final["displays"] if d["currentSpace"] == row["target"])
                self.assertEqual(final["menuBar"], virtual["uuid"])
                first_virtual = next(sample for sample in states if sample["state"]["menuBar"] == virtual["uuid"])
                requests = [tick for tick, msg in row["server"]
                            if f"window {row['wid']:x} set active" in msg]
                self.assertEqual(len(requests), 2)
                self.assertGreater(min(requests), first_virtual["menuRead"])
                resign = next(tick for tick, msg in row["server"] if
                              f"window {row['wid']:x} resign key" in msg)
                self.assertLess(resign, first_virtual["menuRead"])

    def test_preflight_and_composition_failures_do_not_count_as_moves(self):
        failed = [row for row in self.rows if "error" in row]
        self.assertTrue(any(row["phase"] == "parachute-window" for row in failed))
        self.assertTrue(any(row.get("mode") == "textedit:tab" for row in failed))
        self.assertTrue(any(row["phase"] == "chrome-window" for row in failed))
        for row in failed:
            self.assertNotIn("moved", row)
            self.assertNotIn("server", row)
            self.assertNotIn("relays", row)
