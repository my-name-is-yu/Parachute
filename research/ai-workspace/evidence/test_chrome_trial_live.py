import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

import chrome_trial_live as live
from test_chrome_trial_preflight import packet


class ChromeTrialLiveTests(unittest.TestCase):
    def setUp(self):
        data = packet()
        self.expected, self.observed = data["expected"], data["observed"]
        self.send = Mock()
        self.edit = json.dumps({"op": "edit", "windowId": 72})

    def test_fresh_inventory_checked_before_send_and_target_is_bound(self):
        with patch.object(live, "collect", return_value=self.observed) as collect:
            live.dispatch_fixture_command(self.expected, "inventory", self.edit, self.send)
            collect.assert_called_once_with(self.expected, "inventory")
            raw, ns = self.send.call_args.args
            self.assertEqual(raw, self.edit)
            self.assertGreater(ns, 0)
            with self.assertRaisesRegex(live.Rejected, "fixture B"):
                live.dispatch_fixture_command(self.expected, "inventory",
                    json.dumps({"op": "edit", "windowId": 71}), self.send)
            self.assertEqual(self.send.call_count, 1)

    def test_foreign_process_is_rejected_before_browser_or_network_observation(self):
        with patch.object(live, "output", return_value="9876\n"), \
             patch.object(live, "approved_browser_url") as socket, \
             patch.object(live, "process") as process:
            with self.assertRaisesRegex(live.Rejected, "disposable PID"):
                live.dispatch_fixture_command(self.expected, "inventory", self.edit, self.send)
            socket.assert_not_called()
            process.assert_not_called()
            self.send.assert_not_called()

    def test_socket_discovery_without_existing_connection_never_connects(self):
        with patch.object(live, "browser_process", return_value=self.observed["chrome_browsers"][0]), \
             patch.object(live, "listener", side_effect=[True, False]), \
             patch.object(live.http.client, "HTTPConnection") as connect:
            with self.assertRaisesRegex(live.Rejected, "no existing approved browser connection"):
                live.dispatch_fixture_command(self.expected, "inventory", self.edit, self.send)
            connect.assert_not_called()
            self.send.assert_not_called()

    def test_auth_fixture_cli_does_not_queue_a_command_without_proof(self):
        fixture = Path(__file__).with_name("fixture-debugger") / "auth_site.py"
        with TemporaryDirectory() as directory:
            missing = str(Path(directory) / "unavailable-proof")
            result = subprocess.run([sys.executable, str(fixture), "0", "--preflight", missing,
                                     "--inventory", missing], input=self.edit + "\nstop\n",
                                    text=True, capture_output=True, timeout=10, check=True)
        lines = result.stdout.splitlines()
        self.assertTrue(lines[0].endswith("/auth/login"))
        self.assertEqual([json.loads(line)["path"] for line in lines[1:]], ["refused"])
