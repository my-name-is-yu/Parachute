import json
from pathlib import Path
import unittest


class FixtureDebuggerEvidence(unittest.TestCase):
    def test_debugger_matrix(self):
        rows = [json.loads(line) for line in Path(__file__).with_name(
            "fixture-debugger.jsonl").read_text().splitlines()]
        results = [row for row in rows if row["channel"] == "/debugger-result"]
        self.assertEqual([row["op"] for row in results],
                         ["attach", "click", "canvas", "keys", "navigate", "tab", "window",
                          "capture", "capture", "capture"])
        self.assertTrue(all("value" in row and "error" not in row for row in results))
        self.assertEqual([row["value"] for row in results[-3:]],
                         [{"frames": n, "distinct": n} for n in (25, 1, 21)])
        a = [row for row in rows if row.get("role") == "A"]
        for start, end in [(13_830_000_458, results[-2]), (103_803_823_625, results[-1])]:
            self.assertEqual([row for row in a if start < row["ns"] <= end["ns"]
                              and row["kind"] in ("blur", "compositionend", "keydown")], [])
            marked = [row for row in a if row["ns"] <= start and row["kind"] == "input"]
            self.assertTrue(marked[-1]["composing"])
            self.assertEqual(marked[-1]["marked"], "か")
        self.assertEqual(a[-1]["kind"], "compositionend")
        self.assertTrue(a[-1]["focused"])
        b = [row for row in rows if row.get("role") == "B"]
        self.assertEqual([row["count"] for row in b if row["kind"] == "click"], [1])
        self.assertEqual([row["buttons"] for row in b if "buttons" in row], [1, 1, 1, 0])
        self.assertEqual([row["value"] for row in b if row["kind"] == "input"], ["x", "x日本語"])
        self.assertTrue(any("navigated=1" in row.get("url", "") for row in b))
