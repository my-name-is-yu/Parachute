import unittest

from phase31 import REGIONS, model_matrix, model_trial, score_model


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


if __name__ == "__main__":
    unittest.main()
