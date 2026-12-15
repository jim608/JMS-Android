"""Offline file fixtures. Signature markers here are intentionally synthetic."""
import base64
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import jms_flatpak_channel as pages


class ChannelTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.docs = self.root / 'docs'
        self.docs.mkdir()
        (self.docs / '.nojekyll').touch()
        self.config = self.root / 'config.json'
        config = pages.read_json(pages.DEFAULT_CONFIG)
        self.public = b'fixture-only'
        config['publicKeySha256'] = pages.sha(self.public)
        self.config.write_text(json.dumps(config))
        self.build('stable', 51)
        self.sync('stage', 'stable')
        self.stable_files = self.inventory(self.docs)
        self.build('beta', 73)

    @staticmethod
    def inventory(root):
        return {p.relative_to(root).as_posix(): pages.digest(p) for p in root.rglob('*') if p.is_file()}

    def build(self, channel, number):
        config = pages.read_json(self.config)
        prefix, ref, _, url = pages.layout(config, channel)
        self.candidate = self.root / f'{channel}-{number}'
        self.repo = self.candidate / prefix
        self.repo.mkdir(parents=True)
        self.proof = self.root / f'{channel}-origin-proof.json'
        meta = dict(pages.identity(config, channel), versionCode=number, versionName=f'0.12.1-jms.{number}',
                    channel=channel, ciRunId=1, sourceCommit='a' * 40)
        title = 'JMS Beta' if channel == 'beta' else 'JMS'
        remote = config['channels'][channel]['originName']
        key = base64.b64encode(self.public).decode()
        self.descriptor = self.candidate / ref
        self.descriptor.write_text(f'[Flatpak Ref]\nName=com.jim608.jms\nIsRuntime=false\nBranch={channel}\n'
                                   f'Title={title}\nSuggestRemoteName={remote}\nUrl={url}\nGPGKey={key}\n'
                                   f'RuntimeRepo={config["runtimeRepositoryUrl"]}\n')
        (self.repo / 'config').write_text('[core]\nrepo_version=1\nmode=archive-z2\n')

        def store(data, kind):
            name = pages.sha(data)
            path = self.repo / 'objects' / name[:2] / (name[2:] + '.' + kind)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            return name, path

        for kind in ('filez', 'dirtree', 'dirmeta'):
            store(kind.encode(), kind)
        summary = b''
        for branch in (meta['appRef'], 'appstream/x86_64', 'appstream2/x86_64'):
            data = b'ostree.ref-binding\0\0' + branch.encode() + b'\0' + str(number).encode()
            commit, path = store(data, 'commit')
            path.with_suffix('.commitmeta').write_bytes(b'ostree.gpgsigs\0fixture')
            head = self.repo / 'refs' / 'heads' / branch
            head.parent.mkdir(parents=True, exist_ok=True)
            head.write_bytes(commit.encode() + b'\n')
            if branch == meta['appRef']:
                self.commit_file = path
                meta['targetOstreeCommit'] = commit
            summary += branch.encode() + b'\0'
            summary += bytes((-len(summary)) % 8) + len(data).to_bytes(8, 'little') + bytes.fromhex(commit)
        (self.repo / 'summary').write_bytes(summary)
        (self.repo / 'summary.sig').write_bytes(b'ostree.gpgsigs\0fixture')
        self.proof.write_text(json.dumps(dict(meta, files=self.inventory(self.candidate))))

    def rebind(self, **fields):
        record = pages.read_json(self.proof)
        record['files'] = self.inventory(self.candidate)
        record.update(fields)
        self.proof.write_text(json.dumps(record))

    def sync(self, action='stage', channel='beta'):
        return pages.run(action, channel, self.candidate, self.docs, config=self.config)

    def test_local_staging_and_idempotent_readback(self):
        self.assertGreater(self.sync('check')['changedFiles'], 0)
        self.assertEqual(self.inventory(self.docs), self.stable_files)
        with self.assertRaisesRegex(ValueError, 'readback'):
            self.sync('readback')
        receipt = self.sync()
        self.assertTrue(receipt['sourceReleaseUrl'].endswith('/JMS-Linux/releases/tag/v0.12.1-jms.73'))
        for name, value in self.stable_files.items():
            self.assertEqual(pages.digest(self.docs / name), value)
        with patch.object(pages.os, 'replace', side_effect=AssertionError):
            self.assertEqual(self.sync()['changedFiles'], 0)
            self.assertEqual(self.sync('readback')['changedFiles'], 0)

    def test_upgrade_keeps_previous_objects_and_rejects_downgrade(self):
        self.sync()
        previous = self.candidate
        previous_proof = self.proof.read_bytes()
        old = self.docs / self.commit_file.relative_to(previous)
        self.build('beta', 74)
        self.sync()
        self.assertTrue(old.exists())
        self.sync('readback')
        self.candidate = previous
        self.proof.write_bytes(previous_proof)
        with self.assertRaisesRegex(ValueError, 'downgrade'):
            self.sync()

    def test_conflicting_version_code_and_cross_branch(self):
        self.sync()
        self.build('beta', 74)
        self.rebind(versionCode=73)
        with self.assertRaisesRegex(ValueError, 'downgrade'):
            self.sync()
        self.rebind(appRef='app/com.jim608.jms/x86_64/stable')
        with self.assertRaisesRegex(ValueError, 'channel'):
            self.sync()

    def test_wrong_key_url_or_ref_rejected_even_with_new_hashes(self):
        ref = self.descriptor.read_text()
        for key, replacement in [('Branch=beta', 'Branch=stable'), ('jms-beta', 'jms'),
                                 ('beta/', 'repo/'), ('GPGKey=', 'GPGKey=AAAA')]:
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, 'flatpakref'):
                self.descriptor.write_text(ref.replace(key, replacement))
                self.rebind()
                self.sync()

    def test_unexpected_paths_cannot_be_published(self):
        for extra in [self.repo / 'tmp' / 'lock', self.candidate / 'flatpak/repo/config',
                      self.repo / 'refs/heads/app/com.jim608.jms/x86_64/stable']:
            extra.parent.mkdir(parents=True, exist_ok=True)
            extra.write_bytes(b'foreign')
            self.rebind()
            with self.subTest(extra=extra.name), self.assertRaises(ValueError):
                self.sync()
            extra.unlink()
        self.assertEqual(self.inventory(self.docs), self.stable_files)

    def test_signatures_summary_and_commit_required(self):
        for file in [self.repo / 'summary.sig', self.repo / 'summary', self.commit_file,
                     self.commit_file.with_suffix('.commitmeta')]:
            with self.subTest(file=file.name), self.assertRaises(ValueError):
                old = file.read_bytes()
                file.write_bytes(b'invalid')
                self.rebind()
                self.sync()
            file.write_bytes(old)

    def test_swapped_appstream_commits_fail_even_if_both_are_in_summary(self):
        first = self.repo / 'refs/heads/appstream/x86_64'
        second = self.repo / 'refs/heads/appstream2/x86_64'
        old = first.read_bytes()
        first.write_bytes(second.read_bytes())
        second.write_bytes(old)
        self.rebind()
        with self.assertRaisesRegex(ValueError, 'summary'):
            self.sync()

    def test_candidate_must_be_separate_from_the_pages_checkout(self):
        self.candidate = self.docs
        with self.assertRaisesRegex(ValueError, 'separate candidate'):
            self.sync()

    def test_changed_archive_or_published_bytes_rejected(self):
        payload = next(self.repo.rglob('*.filez'))
        payload.write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'inventory'):
            self.sync()
        self.rebind()
        self.sync()
        (self.docs / payload.relative_to(self.candidate)).write_bytes(b'tamper')
        with self.assertRaisesRegex(ValueError, 'drift'):
            self.sync('readback')

    def test_rejects_existing_object_replacement(self):
        self.sync()
        self.build('beta', 74)
        next(self.repo.rglob('*.filez')).write_bytes(b'conflict')
        self.rebind()
        with self.assertRaisesRegex(ValueError, 'existing OSTree'):
            self.sync()

    def test_interrupted_switch_restores_previous_metadata(self):
        self.sync()
        original = self.inventory(self.docs)
        self.build('beta', 74)
        replace = os.replace

        def interrupt(src, dst):
            if dst.name == 'summary':
                raise OSError('interrupted')
            replace(src, dst)

        with patch.object(pages.os, 'replace', interrupt), self.assertRaisesRegex(OSError, 'interrupted'):
            self.sync()
        self.assertEqual(original, self.inventory(self.docs))
        self.sync()
        self.sync('readback')


if __name__ == '__main__':
    unittest.main()
