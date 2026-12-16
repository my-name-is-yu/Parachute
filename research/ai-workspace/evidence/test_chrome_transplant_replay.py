import unittest
from pathlib import Path

from chrome_transplant_replay import jsonl, park_gates


class TransplantReplayTests(unittest.TestCase):
    def fixture(self, trial):
        return jsonl(Path(__file__).with_name(f"chrome-preview-replay-{trial}.jsonl"))

    def test_recorded_birth_is_too_early_in_both_trials(self):
        for trial, marker_ms, gone_ms, clear_ms in (
            ("d", 35.9, 123.5, 135.3),
            ("e", 33.4, 109.2, 119.5),
        ):
            with self.subTest(trial=trial):
                gates = park_gates(self.fixture(trial))
                birth = gates["birth_ns"]
                for key, expected in (("last_marker_ns", marker_ms), ("source_absent_ns", gone_ms),
                                      ("confirmed_clear_ns", clear_ms)):
                    self.assertAlmostEqual((gates[key] - birth) / 1e6, expected, places=1)
                self.assertLess(gates["confirmed_clear_ns"], gates["registered_ns"])
                self.assertLess(gates["registered_ns"], gates["first_edit_reply_ns"])

    def test_late_marker_invalidates_earlier_clean_frames(self):
        events = self.fixture("d")
        preview = next(row["ns"] for row in events if row["stage"] == "preview-open-request")
        events.append(dict(stage="physical-frame", ns=preview - 1, status=0, marker_pixels=3905))
        gates = park_gates(sorted(events, key=lambda row: row["ns"]))
        self.assertEqual(gates["last_marker_ns"], preview - 1)
        self.assertIsNone(gates["confirmed_clear_ns"])

    def test_delayed_old_frame_revokes_clean_result_until_another_clean_frame(self):
        events = self.fixture("d")
        gates = park_gates(events)
        clear = gates["confirmed_clear_ns"]
        first_clean = next(row for row in events if row["ns"] == clear)
        old_frame = next(row for row in events if row["ns"] == gates["last_marker_ns"])
        self.assertLess(old_frame["pts"], first_clean["pts"])
        before_delay = [row for row in events if row["stage"] != "physical-frame" or row["ns"] <= clear]
        self.assertEqual(park_gates(before_delay)["confirmed_clear_ns"], clear)

        delayed = dict(old_frame, ns=clear + 100_000_000)
        with_delay = sorted([*before_delay, delayed], key=lambda row: row["ns"])
        held = park_gates(with_delay)
        self.assertEqual(held["last_marker_ns"], delayed["ns"])
        self.assertIsNone(held["confirmed_clear_ns"])

        recovered = next(row for row in events if row["stage"] == "physical-frame"
                         and row["ns"] > delayed["ns"] + 100_000_000
                         and row["status"] == 0 and row["marker_pixels"] <= 100)
        with_recovery = sorted([*with_delay, recovered], key=lambda row: row["ns"])
        self.assertEqual(park_gates(with_recovery)["confirmed_clear_ns"], recovered["ns"])
