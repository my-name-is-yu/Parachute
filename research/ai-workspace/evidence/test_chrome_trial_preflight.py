import copy
import json
import subprocess
import sys
import unittest
from pathlib import Path

from chrome_trial_preflight import Rejected, guarded_step


def packet():
    chrome = {"pid": 1234, "start": "chrome-start"}
    relay = {"pid": 2345, "start": "relay-start"}
    root = str(Path.home() / "parachute-disposable-fixtures")
    profile = root + "/phase3"
    windows = [
        {"windowserver_id": 11, "chrome_id": 71, "nonce": "fixture-a"},
        {"windowserver_id": 12, "chrome_id": 72, "nonce": "fixture-b"},
    ]
    options_url = "chrome-extension://" + "a" * 32 + "/options.html"
    browser_socket = "ws://127.0.0.1:9222/devtools/browser/synthetic"
    relay_listener = "http://127.0.0.1:7001"
    expected = dict(chrome=chrome, relay=relay, disposable_root=root, profile=profile, windows=windows,
                    options_url=options_url, browser_socket=browser_socket, relay_listener=relay_listener)
    observed = dict(
        chrome_browsers=[dict(chrome, argv=["Chrome", "--user-data-dir=" + profile])],
        relay_process=relay,
        native_windows=[dict(chrome, id=w["windowserver_id"], nonce=w["nonce"]) for w in windows]
        + [dict(chrome, id=13, nonce="fixture-options")],
        browser_windows=[dict(chrome, id=w["chrome_id"], nonce=w["nonce"]) for w in windows],
        options_page=dict(chrome, url=options_url, active_in_verified_window=True,
                          windowserver_id=13, window_nonce="fixture-options"),
        browser_socket=dict(chrome, url=browser_socket),
        relay_listener=dict(relay, url=relay_listener),
    )
    return {"expected": expected, "observed": observed}


class TrialPreflightTests(unittest.TestCase):
    def setUp(self):
        data = packet()
        self.expected, self.observed = data["expected"], data["observed"]
        self.actions = []

    def step(self):
        return guarded_step(self.expected, lambda: self.observed, lambda: self.actions.append("dispatch"))

    def test_matching_proof_and_recheck_before_next_action(self):
        self.step()
        self.assertEqual(self.actions, ["dispatch"])
        self.observed["chrome_browsers"][0]["start"] = "reused-pid"
        with self.assertRaises(Rejected):
            self.step()
        self.assertEqual(self.actions, ["dispatch"])

    def test_mismatches_never_dispatch(self):
        cases = [
            ("second Chrome", lambda o: o["chrome_browsers"].append({"pid": 9876})),
            ("profile", lambda o: o["chrome_browsers"][0]["argv"].append("--user-data-dir=/wrong")),
            ("page PID", lambda o: o["options_page"].update(pid=9876)),
            ("page inactive", lambda o: o["options_page"].update(active_in_verified_window=False)),
            ("page native window", lambda o: o["native_windows"][2].update(pid=9876)),
            ("window PID", lambda o: o["native_windows"][1].update(pid=9876)),
            ("window identity", lambda o: o["browser_windows"][1].update(nonce="not-b")),
            ("socket", lambda o: o["browser_socket"].update(pid=9876)),
            ("relay", lambda o: o["relay_listener"].update(url="http://127.0.0.1:7002")),
            ("missing", lambda o: o.pop("options_page")),
        ]
        original = self.observed
        for name, mutate in cases:
            with self.subTest(name=name):
                self.observed = copy.deepcopy(original)
                mutate(self.observed)
                with self.assertRaises(Rejected):
                    self.step()
                self.assertEqual(self.actions, [])

    def test_dry_run_cli(self):
        probe = Path(__file__).with_name("chrome_trial_preflight.py")
        data = packet()
        for allowed in (True, False):
            if not allowed:
                data["observed"]["options_page"]["pid"] = 9876
            result = subprocess.run([sys.executable, str(probe), "--dry-run", "-"],
                                    input=json.dumps(data), text=True, capture_output=True, check=False)
            self.assertEqual(result.returncode, 0 if allowed else 1)
            self.assertIn("dry-run only" if allowed else "REFUSED", result.stdout + result.stderr)


if __name__ == "__main__":
    if sys.argv[1:] == ["--sample"]:
        print(json.dumps(packet()))
    else:
        unittest.main()
