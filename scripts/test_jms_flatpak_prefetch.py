"""Host policy tests. Never invoke Flatpak, D-Bus or systemd."""
import contextlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1] / "flatpak"
HELPER = ROOT / "prefetch"
spec = importlib.util.spec_from_file_location("jms_prefetch", HELPER / "jms_prefetch.py")
host = importlib.util.module_from_spec(spec)
spec.loader.exec_module(host)
ORIGIN = json.loads((ROOT / "jms-origin.json").read_text("utf-8"))
APP = ORIGIN["appId"]


class FlatpakPrefetchTest(unittest.TestCase):
    def setUp(self):
        self.set_branch("beta")
        self.network = ['u 70', 's "802-11-wireless"', 'u 2', 'o "/"']
        self.apps = ["org.example.Other\t101"]
        self.commands = []
        self.child = Mock()
        self.child.wait.return_value = 0
        self.child.poll.return_value = 0
        self.spawn = self.start(patch.object(subprocess, "Popen"))
        self.spawn.return_value.__enter__.return_value = self.child
        self.run = self.start(patch.object(subprocess, "run", side_effect=self.probe))
        self.uid = self.start(patch.object(host.os, "geteuid", return_value=1000, create=True))
        self.start(patch.object(sys, "platform", "linux"))
        self.start(patch.dict(host.os.environ, {}, clear=True))
        self.in_sandbox = self.start(patch.object(host.os.path, "exists", return_value=False))
        self.output = io.StringIO()
        self.start(contextlib.redirect_stdout(self.output))
        self.start(contextlib.redirect_stderr(self.output))

    def start(self, manager):
        value = manager.__enter__()
        self.addCleanup(manager.__exit__, None, None, None)
        return value

    def set_branch(self, branch):
        self.ref = f"app/{APP}/{ORIGIN['arch']}/{branch}"
        self.origin = "jms-" + branch
        url = ORIGIN["channels"][branch]["repositoryUrl"]
        self.remotes = [self.origin + "\t\t" + url]

    def probe(self, command, **options):
        self.commands.append(command)
        self.assertTrue(options["check"])
        self.assertTrue(options["capture_output"])
        self.assertEqual(options["stdin"], subprocess.DEVNULL)
        self.assertGreater(options["timeout"], 0)
        if command[:4] == ("flatpak", "info", "--user", "--show-ref"):
            lines = [self.ref]
        elif command[:4] == ("flatpak", "info", "--user", "--show-origin"):
            lines = [self.origin]
        elif command == ("flatpak", "remotes", "--user", "--columns=name:full,options:full,url:full"):
            lines = self.remotes
        elif command == ("flatpak", "ps", "--columns=application:full,pid"):
            lines = self.apps
        elif command == host.NETWORK:
            self.assertEqual(command[-4:], ("State", "PrimaryConnectionType", "Metered", "ActivatingConnection"))
            lines = self.network
        else:
            self.fail(f"Unexpected side effect in probe: {command}")
        return subprocess.CompletedProcess(command, 0, stdout="\n".join(lines), stderr="")

    def test_dry_run_resolves_exact_signed_branch_but_does_not_download(self):
        for branch in ("stable", "beta"):
            with self.subTest(branch=branch):
                self.set_branch(branch)
                self.assertEqual(host.main([branch, "--dry-run"]), 0)
                self.assertIn("Would run", self.output.getvalue())
                self.assertIn(self.ref, self.output.getvalue())
                self.assertEqual(self.commands[-5][-1], self.ref)
                self.assertEqual(self.commands[-4][-1], self.ref)
        self.spawn.assert_not_called()

    def test_unmetered_wifi_and_ethernet_download_only_the_selected_ref(self):
        for branch, link in (("stable", "802-11-wireless"), ("beta", "802-3-ethernet")):
            with self.subTest(branch=branch):
                self.set_branch(branch)
                self.network[1] = f's "{link}"'
                self.assertEqual(host.main([branch]), 0)
                self.spawn.assert_called_once()
                self.assertEqual(self.spawn.call_args.args[0],
                                 ("flatpak", "update", "--user", "--app", "--noninteractive",
                                  "--no-deploy", "--no-related", "--no-deps", self.ref))
                self.spawn.reset_mock()
        self.child.terminate.assert_not_called()

    def test_ref_and_remote_cannot_cross_channel_or_disable_verification(self):
        remote = self.remotes[0]
        for remotes in ([], [remote, remote], [remote.replace("beta/", "repo/")],
                        [remote.replace("https:", "http:")], [remote + "?spoof"],
                        [remote.replace("\t\t", "\tno-gpg-verify\t")],
                        [remote.replace("\t\t", "\tdisabled\t")]):
            with self.subTest(remotes=remotes):
                self.remotes = remotes
                host.main(["beta"])
                self.spawn.assert_not_called()
        self.set_branch("stable")
        host.main(["beta"])
        self.spawn.assert_not_called()

    def test_unverified_or_metered_network_never_downloads(self):
        for index, value in ((0, 'u 50'), (1, 's "gsm"'), (1, 's "vpn"'),
                             (2, 'u 0'), (2, 'u 1'), (2, 'u 3'), (2, 'u 4'),
                             (3, 'o "/org/freedesktop/NetworkManager/ActiveConnection/1"')):
            with self.subTest(index=index, value=value):
                old = self.network[index]
                self.network[index] = value
                self.assertEqual(host.main(["beta"]), 0)
                self.network[index] = old
        self.network = []
        self.assertEqual(host.main(["beta"]), 1)
        self.spawn.assert_not_called()

    def test_running_app_unknown_ps_or_failed_probes_fail_closed(self):
        for apps in ([f"{APP}\t150"], ["unknown"], ["app pid"], ["org.example.Other 0"]):
            self.apps = apps
            host.main(["beta"])
        for error in (FileNotFoundError(), subprocess.TimeoutExpired("busctl", 10),
                      subprocess.CalledProcessError(1, "flatpak")):
            self.run.side_effect = error
            self.assertEqual(host.main(["beta"]), 1)
        self.run.side_effect = None
        self.run.return_value = subprocess.CompletedProcess("probe", 0, stdout=self.ref, stderr="warning")
        self.assertEqual(host.main(["beta"]), 1)
        self.spawn.assert_not_called()

    def test_host_only_no_privilege_or_unscoped_execution(self):
        self.uid.return_value = 0
        self.assertEqual(host.main(["beta"]), 1)
        self.uid.return_value = 1000
        self.in_sandbox.return_value = True
        self.assertEqual(host.main(["beta"]), 1)
        self.in_sandbox.return_value = False
        host.os.environ["FLATPAK_ID"] = APP
        self.assertEqual(host.main(["beta"]), 1)
        for bad in ([], ["main"], ["--user"], ["beta", APP], ["beta", "--dry"]):
            with self.assertRaises(SystemExit):
                host.main(bad)
        self.run.assert_not_called()
        self.spawn.assert_not_called()

    def test_jms_start_or_network_loss_interrupts_only_our_transfer(self):
        for event in ("app", "network"):
            self.apps = []
            self.network[2] = 'u 2'

            def interrupted(timeout):
                if event == "app":
                    self.apps = [f"{APP}\t180"]
                else:
                    self.network[2] = "u 1"
                raise subprocess.TimeoutExpired("flatpak", timeout)

            self.child.wait.side_effect = interrupted
            self.child.poll.return_value = None
            self.assertEqual(host.main(["beta"]), 0)
            self.child.terminate.assert_called_once()
            self.child.terminate.reset_mock()

    def test_update_status_returned_to_user_unit(self):
        self.child.wait.return_value = 1
        self.assertEqual(host.main(["beta"]), 1)
        self.child.terminate.assert_not_called()

    def test_user_timer_is_opt_in_and_preserves_branch(self):
        service = (HELPER / "jms-flatpak-prefetch@.service").read_text("utf-8")
        timer = (HELPER / "jms-flatpak-prefetch@.timer").read_text("utf-8")
        self.assertIn("ConditionUser=!root", service)
        self.assertIn("jms_prefetch.py", service)
        self.assertIn("%i", service)
        self.assertNotIn("DefaultInstance", timer)
        self.assertIn("OnUnitInactiveSec=", timer)
        self.assertIn("WantedBy=timers.target", timer)


if __name__ == "__main__":
    unittest.main()
