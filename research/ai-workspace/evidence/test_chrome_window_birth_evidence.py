import json
from pathlib import Path
import unittest


class ChromeWindowBirthEvidence(unittest.TestCase):
    def test_installed_observer_did_not_prevent_physical_popup(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "chrome-window-birth.jsonl").read_text().splitlines()]
        self.assertEqual([row["route"] for row in rows],
                         ["ax-new-window", "applescript", "dock", "blank", "popup"])
        for row in rows:
            if row["route"] == "blank":
                self.assertIsNone(row["wid"])
                self.assertIsNone(row["externalAX"])
                self.assertTrue(row["pageFocused"])
                continue
            self.assertEqual(row["physical"]["space"], 1)
            self.assertEqual(row["virtual"]["space"], 40)
            self.assertLess(row["physical"]["ns"], row["virtual"]["ns"])
            self.assertLess(row["started"], row["externalAX"])
        popup = rows[-1]
        self.assertLess(popup["physical"]["ns"], popup["externalAX"])
        self.assertLess(popup["externalAX"], popup["virtual"]["ns"])
        self.assertEqual((popup["marker"]["count"], popup["complete"]), (1, 7))
        self.assertLess(popup["marker"]["pts"], popup["virtual"]["ns"] / 1e9)
