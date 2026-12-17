"""Synthetic Deck launches only. No real accounts, keyring, packages or network."""

from contextlib import nullcontext
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import jms_steamdeck_runtime as runtime


APP = r'''#!/usr/bin/env python3
import json, os, subprocess, sys, time
from pathlib import Path

env = os.environ
mode = Path("action").read_text()
root = Path(env["JMS_DECK_ROOT"])
ready = env["JMS_DECK_READY"]
config = Path(env["XDG_CONFIG_HOME"]) / "prefs"
data = Path(env["XDG_DATA_HOME"]) / "history"
record = dict(version=env["JMS_DECK_VERSION"], code=env["JMS_DECK_BUILD"],
              argv=sys.argv[1:], rollback=env["JMS_DECK_CAN_ROLLBACK"],
              notice=env["JMS_DECK_NOTICE"], ready=ready,
              prefs=config.read_text(), history=data.read_text(),
              runtime=env.get("XDG_RUNTIME_DIR"), bus=env.get("DBUS_SESSION_BUS_ADDRESS"))
with (Path(env["TMPDIR"]) / "events").open("a") as f:
    print(json.dumps(record), file=f)
if mode == "restart":
    subprocess.run([sys.executable, "-I", "-B", str(root / "jms_steamdeck_runtime.py"),
                    "stage", str(root.parent / "89"), "c"*64, "1", "0.12.1-jms.78",
                    "89", "d"*12], check=True)
    sys.exit(42)
if mode != "ok":
    config.write_text("trial-only")
    data.write_text("trial-only")
if mode == "hang":
    time.sleep(30)
if ready and mode != "no-marker":
    Path(ready).write_bytes(b"invalid" if mode == "invalid" else b"ready\n")
if mode == "crash":
    sys.exit(1)
'''


def release(folder, version, code, action="ok"):
    folder.mkdir(exist_ok=True)
    (folder / "JMS_STEAMDECK_TEST.json").write_text(json.dumps({
        "applicationId": "com.jim608.jms", "platform": "linux-x64",
        "distribution": "steamdeck-test-portable", "versionName": version, "versionCode": code,
    }))
    (folder / "action").write_text(action)
    (folder / "jms").write_bytes(APP.encode())
    (folder / "jms").chmod(0o755)
    (folder / "SHA256SUMS.txt").write_text("".join(
        f"{runtime.digest(p)}  {p.name}\n" for p in sorted(folder.iterdir())
        if p.is_file() and p.name != "SHA256SUMS.txt"))


class RuntimeTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve() / "Deck with spaces"
        self.version = "0.12.1-jms.76"
        release(self.root, self.version, 87)
        self.app = runtime.Runtime(self.root)
        for folder in runtime.PROFILE:
            (self.app.profile / folder).mkdir()
        self.config = self.app.profile / "config/prefs"
        self.config.write_text("installed")
        self.data = self.app.profile / "data/history"
        self.data.write_text("s02e04")
        self.extract = mock.Mock(side_effect=lambda archive, target, *_: shutil.copytree(archive, target))
        self.patch(mock.patch.dict(sys.modules, {"jms_steamdeck_extract": mock.Mock(extract_update=self.extract)}))
        if os.name == "nt":
            # The shipped launcher uses POSIX flock and a native executable.
            # Windows also cannot fsync read-only descriptors.
            self.patch(mock.patch.object(runtime.os, "fsync", lambda fd: None))
            self.patch(mock.patch.object(runtime, "lock", lambda path: nullcontext(-1)))
            popen = subprocess.Popen

            def python_stub(argv, cwd, env, pass_fds):
                return popen([sys.executable, "-I", "-B", *argv], cwd=cwd, env=env)

            self.patch(mock.patch.object(runtime.subprocess, "Popen", python_stub))

    def patch(self, patcher):
        self.addCleanup(patcher.stop)
        return patcher.start()

    @property
    def events(self):
        return [json.loads(line) for line in (self.app.profile / "tmp/events").read_text().splitlines()]

    def stage(self, code=89, action="ok"):
        path = self.root.parent / str(code)
        version = f"0.12.1-jms.{code - 11}"
        release(path, version, code, action)
        self.app.stage(path, "c" * 64, 1, version, code, "d" * 12)


    def test_missing_library_reports_exact_names_without_running_an_installer(self):
        check = self.patch(mock.patch.object(runtime.subprocess, "run"))
        check.side_effect = [
            subprocess.CompletedProcess([], 0, "\tlibmpv.so.2 => not found\n"
                                              "libok.so => /example/libok.so\n"
                                              "libavutil.so.58 => not found\n"
                                              "libmpv.so.2 => not found\n"),
            subprocess.CompletedProcess([], 0),
        ]
        self.patch(mock.patch.object(runtime.shutil, "which", return_value="kdialog"))
        self.patch(mock.patch.object(runtime.sys, "stderr"))
        runtime.report_missing_libraries(self.root)
        self.assertEqual(check.call_count, 2)
        self.assertEqual(check.call_args_list[0].args[0], ["/usr/bin/ldd", str(self.root / "jms")])
        dialog = check.call_args_list[1].args[0]
        self.assertEqual(dialog[:2], ["kdialog", "--error"])
        self.assertIn("libavutil.so.58, libmpv.so.2", dialog[2])
        self.assertEqual(dialog[2].count("libmpv.so.2"), 1)
        self.assertNotIn("libok.so", dialog[2])

    def test_diagnostics_are_limited_to_loader_failures_and_optional(self):
        child = mock.Mock()
        child.wait.side_effect = [127, 1, 0]
        self.patch(mock.patch.object(self.app, "start", return_value=child))
        check = self.patch(mock.patch.object(runtime.subprocess, "run", side_effect=FileNotFoundError))
        for code in (127, 1, 0):
            self.assertEqual(self.app.launch([]), code)
        check.assert_called_once()

    def test_profile_and_arguments_preserved_across_upgrade_and_manual_rollback(self):
        args = ["two words", "$(do not execute)", "--demo"]
        with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": "runtime", "DBUS_SESSION_BUS_ADDRESS": "bus"}):
            self.assertEqual(self.app.launch(args), 0)
        original = self.events[0]
        self.assertEqual(original["argv"], ["--handheld", "--skipNotifications", *args])
        self.assertEqual((original["runtime"], original["bus"]), ("runtime", "bus"))
        self.assertEqual(original["ready"], "")
        self.stage()
        self.assertEqual(self.app.read()["active"], runtime.BASE)
        self.data.write_text("after staging")
        self.assertEqual(self.app.launch(args), 0)
        new = self.events[-1]
        self.assertEqual((new["code"], new["rollback"], new["history"]), ("89", "1", "after staging"))
        self.assertEqual(Path(new["ready"]).parent, self.app.profile / "tmp")
        self.assertFalse(Path(new["ready"]).exists())
        self.assertFalse(self.app.backup.exists())
        self.config.write_text("latest")
        self.app.rollback()
        self.assertEqual(self.app.launch([]), 0)
        restored = self.events[-1]
        self.assertEqual((restored["version"], restored["rollback"], restored["notice"]), (self.version, "0", ""))
        self.assertEqual(restored["prefs"], "latest")
        self.assertIsNone(self.app.read()["previous"])
        with self.assertRaises(ValueError):
            self.app.rollback()

    def test_only_one_previous_slot_retained(self):
        for code in (89, 90, 93):
            self.stage(code)
            self.assertEqual(self.app.launch([]), 0)
        self.assertEqual(len(list(self.app.updates.glob("slot-*"))), 2)
        self.app.rollback()
        self.assertEqual(self.app.launch([]), 0)
        self.assertEqual(self.events[-1]["code"], "90")

    def test_no_marker_corrupt_marker_and_crash_after_marker_restore_data(self):
        for mode in ("no-marker", "invalid", "crash"):
            with self.subTest(mode=mode):
                self.stage(action=mode)
                self.assertEqual(self.app.launch([]), 0)
                self.assertEqual([x["code"] for x in self.events[-2:]], ["89", "87"])
                self.assertEqual(self.events[-1]["notice"], "rolledBack")
                self.assertEqual(self.config.read_text(), "installed")
                self.assertEqual(self.data.read_text(), "s02e04")
                self.assertFalse(self.app.backup.exists())
                self.assertIsNone(self.app.read()["pending"])
                self.assertFalse(self.app.read()["trial"])
                self.assertEqual(self.app.launch([]), 0)
                self.assertEqual(self.events[-1]["notice"], "")

    def test_hung_trial_times_out_before_previous_launch(self):
        self.stage(action="hang")
        with mock.patch.object(runtime, "START_TIMEOUT", 1):
            self.assertEqual(self.app.launch([]), 0)
        self.assertEqual(self.events[-1]["notice"], "rolledBack")
        self.assertEqual(self.config.read_text(), "installed")

    def test_staged_tampering_never_runs(self):
        self.stage()
        candidate = self.app.folder(self.app.read()["pending"])
        (candidate / "jms").write_text("changed")
        self.assertEqual(self.app.launch([]), 0)
        self.assertEqual([x["code"] for x in self.events], ["87"])
        self.assertEqual(self.events[-1]["notice"], "rolledBack")

    def test_snapshot_error_keeps_profile_and_old_app(self):
        self.stage()
        with mock.patch.object(runtime, "copy_profile_file", side_effect=OSError("full")):
            self.assertEqual(self.app.launch([]), 0)
        self.assertEqual([x["code"] for x in self.events], ["87"])
        self.assertEqual(self.config.read_text(), "installed")
        self.assertFalse(self.app.backup.exists())

    def test_interrupted_trial_and_interrupted_restore(self):
        self.stage()
        state = self.app.read()
        self.app.backup.mkdir()
        for name in runtime.SNAPSHOT:
            shutil.copytree(self.app.profile / name, self.app.backup / name)
        self.app.save(dict(state, trial=True))
        self.config.write_text("failed migration")
        self.data.write_text("failed migration")
        (self.app.profile / "config").rename(self.app.backup / "failed-config")
        (self.app.backup / "config").rename(self.app.profile / "config")
        (self.app.profile / "data").rename(self.app.backup / "failed-data")
        self.assertEqual(runtime.Runtime(self.root).launch([]), 0)
        self.assertEqual([x["code"] for x in self.events], ["87"])
        self.assertEqual(self.events[0]["notice"], "rolledBack")
        self.assertEqual(self.config.read_text(), "installed")
        self.assertEqual(self.data.read_text(), "s02e04")

    def test_refuses_unordered_versions_and_double_staging(self):
        for version, code in (("0.12.1-jms.78", 87), (self.version, 90), ("0.12.1-jms.69", 91)):
            with self.assertRaises(ValueError):
                self.app.stage(self.root.parent, "0" * 64, 1, version, code, "a" * 12)
        self.extract.assert_not_called()
        self.stage()
        with self.assertRaises(ValueError):
            self.stage(90)
        with self.assertRaises(ValueError):
            self.app.rollback()
        self.assertEqual(self.extract.call_count, 1)

    def test_extraction_error_cleans_partial_files(self):
        def fail(archive, target, *_):
            target.mkdir()
            (target / "partial").write_text("partial")
            raise ValueError("broken package")
        self.extract.side_effect = fail
        with self.assertRaises(ValueError):
            self.stage()
        self.assertFalse(self.app.incoming.exists())
        self.assertEqual(self.app.read()["active"], runtime.BASE)

    def test_rejects_state_path_escape(self):
        self.app.save(dict(self.app.read(), active="../other"))
        with self.assertRaises(ValueError):
            self.app.launch([])

    @unittest.skipUnless(os.name == "posix", "POSIX launcher locks")
    def test_single_instance_and_serialized_updates(self):
        with runtime.lock(self.app.updates / "instance.lock"):
            with self.assertRaises(BlockingIOError):
                self.app.launch([])
        with runtime.lock(self.app.transaction):
            with self.assertRaises(BlockingIOError):
                self.stage()
        self.extract.assert_not_called()

    @unittest.skipUnless(os.name == "posix", "Direct POSIX child execution")
    def test_cli_stages_while_running_and_restarts_once(self):
        script = self.root / "jms_steamdeck_runtime.py"
        shutil.copyfile(runtime.__file__, script)
        (self.root / "jms_steamdeck_extract.py").write_text(
            "import shutil\ndef extract_update(src, dst, *args): shutil.copytree(src, dst)\n")
        release(self.root, self.version, 87, "restart")
        release(self.root.parent / "89", "0.12.1-jms.78", 89)
        result = subprocess.run([sys.executable, "-I", "-B", str(script), "launch", "still here"],
                                timeout=10, cwd=self.root.parent)
        self.assertEqual(result.returncode, 0)
        self.assertEqual([x["code"] for x in self.events], ["87", "89"])
        self.assertEqual(self.events[-1]["argv"][-1], "still here")


if __name__ == "__main__":
    unittest.main()
