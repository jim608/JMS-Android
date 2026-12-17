"""Offline Deck integration. No user data, installed copy or external release service."""
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import unittest

import jms_steamdeck_extract as reader
import package_jms_steamdeck as package
import test_jms_steamdeck_package as fixtures


class DeckReaderTests(unittest.TestCase):
    def setUp(self):
        self.build = fixtures.SteamDeckPackageTests()
        self.build.setUp()
        self.addCleanup(self.build.doCleanups)
        self.dest = self.build.root / "candidate"

    def archive(self, code=90, **kwargs):
        self.version = f"0.12.1-jms.{code - 11}"
        self.code = code
        self.proof = self.build.build(version=self.version, build_number=code, **kwargs)
        self.path = kwargs.get("output", self.build.output) / self.proof["artifact"]

    def extract(self, output=None):
        reader.extract_update(self.path, output or self.dest, package.sha256_file(self.path),
                              self.path.stat().st_size, self.version, self.code, "a" * 12)

    def rewrite(self, edit):
        data = self.path.read_bytes()
        with tarfile.open(fileobj=io.BytesIO(data)) as original, tarfile.open(self.path, "w:gz") as dest:
            for file in original:
                content = original.extractfile(file).read() if file.isfile() else None
                if file.name.endswith("/jms"):
                    content = edit(file, content, dest)
                dest.addfile(file, io.BytesIO(content) if content is not None else None)

    def test_exact_binding_and_no_overwrite(self):
        self.archive()
        self.extract()
        self.assertEqual((self.dest / "jms").read_bytes(), self.build.files["jms"])
        with self.assertRaises(FileExistsError):
            self.extract()
        self.assertTrue((self.dest / "jms").exists())
        for pos, bad in [(2, "b"*64), (3, 2), (4, "0.12.1-jms.80"), (5, 91), (6, "e"*12)]:
            target = self.dest.parent / "wrong"
            args = [self.path, target, package.sha256_file(self.path), self.path.stat().st_size,
                    self.version, self.code, "a"*12]
            args[pos] = bad
            with self.assertRaises(ValueError):
                reader.extract_update(*args)
            self.assertFalse(target.exists())

    def test_rejects_unsafe_or_modified_members_even_with_new_outer_digest(self):
        self.archive()
        baseline = self.path.read_bytes()
        for mode in ("link", "hardlink", "traversal", "profile", "duplicate", "changed"):
            def edit(member, data, dest):
                if mode in ("link", "hardlink"):
                    member.type = tarfile.SYMTYPE if mode == "link" else tarfile.LNKTYPE
                    member.size = 0
                    member.linkname = "../outside"
                    return None
                if mode == "traversal":
                    member.name += "/../../outside"
                if mode == "profile":
                    member.name += "/.jms-steamdeck-test/config"
                if mode == "duplicate":
                    dest.addfile(member, io.BytesIO(data))
                if mode == "changed":
                    return bytes(len(data))
                return data
            with self.subTest(mode=mode):
                self.path.write_bytes(baseline)
                self.rewrite(edit)
                with self.assertRaises(ValueError):
                    self.extract()
                self.assertFalse(self.dest.exists())
                self.assertFalse((self.dest.parent / "outside").exists())

    @unittest.skipUnless(sys.platform.startswith("linux"), "Needs the Linux launcher and a Linux x64 ELF")
    def test_packaged_supervisor_executes_verified_binary_and_rolls_back_failed_boot(self):
        # Use /usr/bin/true for the base; neither fixture is a JMS binary.
        jms = self.build.bundle / "jms"
        shutil.copyfile(shutil.which("true"), jms)
        self.archive()
        self.extract()
        launcher = self.dest / "Launch-JMS-SteamDeck.sh"
        cli = [sys.executable, "-I", "-B", str(self.dest / "jms_steamdeck_runtime.py")]
        subprocess.run([launcher], check=True, timeout=10)
        state = self.dest / ".jms-steamdeck-test"
        (state / "config/prefs").write_text("prior")
        shutil.copyfile(shutil.which("false"), jms)
        self.archive(91, output=self.build.root / "update")
        subprocess.run([*cli, "stage", str(self.path), package.sha256_file(self.path),
                        str(self.path.stat().st_size), self.version, "91", "a"*12], check=True)
        journal = state / "updates/state.json"
        self.assertTrue(json.loads(journal.read_text())["pending"])
        subprocess.run([launcher], check=True, timeout=10)
        info = json.loads(journal.read_text())
        self.assertEqual(info["active"], "base")
        self.assertIsNone(info["pending"])
        self.assertEqual((state / "config/prefs").read_text(), "prior")


if __name__ == "__main__":
    unittest.main()
