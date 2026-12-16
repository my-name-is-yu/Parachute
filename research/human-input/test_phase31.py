import unittest

from phase31 import REGIONS, live_trial, model_matrix, model_trial, score_model


class WholeTrialTests(unittest.TestCase):
    def test_local_next_press_preserves_a_in_every_region(self):
        for region in REGIONS:
            for a_moves in (True, False):
                with self.subTest(region=region, a_moves=a_moves):
                    control = score_model(model_trial("solo", None, a_moves))
                    local = score_model(model_trial("local", region, a_moves))
                    self.assertEqual(local, control)
                    self.assertEqual(local["aReleaseDestination"], "A")
                    self.assertFalse(local["aSelectionContinuesAfterRelease"])

    def test_next_caret_alone_masks_wrong_recipient(self):
        for trial in model_matrix():
            condition = trial["condition"]
            if condition["secondBRoute"] != "normal-with-injected-shared-capture":
                continue
            with self.subTest(trial=trial["id"]):
                score = score_model(trial)
                control = score_model(model_trial("solo", None, condition["aMovesDuringB"]))
                self.assertEqual(score["aNextCaret"], control["aNextCaret"])
                self.assertEqual(score["aMoveDestinationsDuringB"], ["B"] if condition["aMovesDuringB"] else [])
                self.assertEqual(score["aReleaseDestination"], "B")
                self.assertEqual(score["aCaptureAtIdle"], "A")
                self.assertTrue(score["aSelectionContinuesAfterRelease"])

    def test_actor_button_release_does_not_infer_view_release(self):
        trial = model_trial("normal-with-injected-shared-capture", "inside-selection", False)
        release = next(event for event in trial["events"] if event["stage"] == "a-release")
        self.assertEqual(release["actorDown"], {"A": False, "B": True})
        self.assertEqual(release["effect"]["captureOwner"]["A"], "A")
        self.assertEqual(release["receipts"][0]["target"], "B")

    def test_textedit_pid_release_alone_does_not_prove_effect(self):
        raw = {"app": "TextEdit", "arm": "normal", "region": "inside-selection",
               "moves": False, "repeat": 1, "status": 0, "dom": [], "probe": [
                   {"kind": "phase31-post", "id": 1, "ns": 100, "actor": "A", "checkpoint": "a-release",
                    "type": 2, "point": [40, 40], "actorDown": {"A": False, "B": True}, "sharedButtons": {}},
                   {"kind": "phase31-tap", "id": 1, "ns": 105, "recipient": "A", "type": 2},
                   {"kind": "phase31-sample", "checkpoint": "idle-after-a-release", "range": [4, 2],
                    "ns": 300, "queryStartNs": 250},
                   {"kind": "phase31-sample", "checkpoint": "settled-after-follow-up", "range": [15, 0],
                    "ns": 500, "queryStartNs": 450},
               ]}
        score = live_trial(raw)["score"]
        self.assertEqual(score["aReleaseReceipts"][0]["layer"], "pid-tap")
        self.assertEqual(score["aNextCaret"], [15, 15])
        self.assertIsNone(score["aReleaseApplied"])
        self.assertIsNone(score["aSelectionContinuesAfterRelease"])


if __name__ == "__main__":
    unittest.main()
