import json
from pathlib import Path
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import jms_desktop_publication as desktop
from jms_edition_publication import MARKER, require_standard_source, require_standard_worktree
from jms_publication import ReleaseError
import publish_jms_release as android


APP = 'a' * 40
TOOL = 'b' * 40
BLOB = 'c' * 40
ENTRY = f'100644 blob {BLOB}\t{MARKER}\n'
EARLY = 'const bool jmsEarlyEdition = true;\n'
STANDARD = 'const bool jmsEarlyEdition = false;\n'


class EditionPublicationTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.marker = self.root / MARKER
        self.marker.parent.mkdir(parents=True)

    def test_legacy_absence_and_explicit_original_remain_publishable(self):
        require_standard_worktree(self.root)
        git = Mock(return_value='')
        require_standard_source(APP, git)
        git.assert_called_once_with('--no-replace-objects', '--no-lazy-fetch', 'ls-tree',
                                    '--full-tree', APP, '--', MARKER)
        source = "\ufeffimport 'package:flutter/services.dart';\r\n" + STANDARD + 'enum Edition { stable, early }\n'
        self.marker.write_bytes(source.encode())
        require_standard_worktree(self.root)
        git = Mock(side_effect=[ENTRY, source])
        require_standard_source(APP, git)
        self.assertEqual(git.call_args.args[-3:], ('cat-file', 'blob', BLOB))

    def test_present_marker_requires_one_exact_live_declaration(self):
        for source in ('', 'const bool jmsEarlyEdition = unknown;', ' ' + STANDARD,
                       '// ' + STANDARD, '/*\n' + STANDARD + '*/', STANDARD + EARLY,
                       STANDARD + STANDARD, STANDARD + 'final jmsEarlyEdition=true;', EARLY):
            with self.subTest(source=source):
                self.marker.write_bytes(source.encode())
                with self.assertRaises(ReleaseError):
                    require_standard_worktree(self.root)
                with self.assertRaises(ReleaseError):
                    require_standard_source(APP, Mock(side_effect=[ENTRY, source]))

    def test_missing_or_invalid_commit_and_unreadable_blob_are_not_historical_absence(self):
        for commit in (None, 'HEAD', APP[:12]):
            with self.subTest(commit=commit), self.assertRaises(ReleaseError):
                require_standard_source(commit, Mock(return_value=''))
        failure = subprocess.CalledProcessError(128, 'git')
        for replies in ([failure], [ENTRY, failure], [ENTRY.replace('100644', '120000')], ['not a tree entry']):
            with self.subTest(replies=replies), self.assertRaises(ReleaseError):
                require_standard_source(APP, Mock(side_effect=replies))

    def test_early_checkout_stops_every_channel_before_online_checks(self):
        self.marker.write_text(EARLY, encoding='utf-8')
        for channel in ('prerelease', 'stable'):
            for platform in ('android', 'windows', 'linux', 'web'):
                with self.subTest(channel=channel, platform=platform), \
                        patch.object(android, 'ROOT', self.root), \
                        patch.object(android.sys, 'argv', ['publisher', '--platform', platform, '--channel', channel]), \
                        patch.object(android, 'check_jms_lineage') as online, patch('builtins.print') as output:
                    self.assertEqual(android.main(), 1)
                    self.assertIn('Early JMS', output.call_args.args[0])
                    online.assert_not_called()

    def test_android_rejects_early_ancestor_apk_from_standard_checkout(self):
        self.marker.write_text(STANDARD, encoding='utf-8')
        checks = self.root / 'artifacts/checks'
        checks.mkdir(parents=True)
        (checks.parent / 'JMS-Android-1-release-arm64-test-signed.apk').touch()
        (checks / 'build-1-inputs.json').write_text(json.dumps({'sourceCommit': APP}), encoding='utf-8')
        for channel in ('prerelease', 'stable'):
            with self.subTest(channel=channel), \
                    patch.object(android, 'ROOT', self.root), patch.object(android, 'PUBLICATION', self.root), \
                    patch.object(android, 'version_info', return_value=('1', 2100)), \
                    patch.object(android, 'committed_source', side_effect=[TOOL, APP]), \
                    patch.object(android, 'execute', side_effect=[ENTRY.encode(), EARLY.encode()]) as execute, \
                    patch.object(android, 'check_jms_lineage') as online, patch.object(android, 'push_release') as push:
                with self.assertRaisesRegex(ReleaseError, 'Early JMS'):
                    android.publish(SimpleNamespace(channel=channel, dry_run=False))
                self.assertEqual(execute.call_args_list[0].args[0][-3:], [APP, '--', MARKER])
                online.assert_not_called()
                push.assert_not_called()

    def test_android_new_build_and_resume_cannot_switch_source_after_preflight(self):
        publication = self.root / 'publication'
        state = publication / 'v1/state.json'
        state.parent.mkdir(parents=True)
        state.write_text(json.dumps({'sourceCommit': APP, 'prerelease': True,
                                     'sourceFingerprint': 'same'}), encoding='utf-8')
        settings = {'ROOT': self.root, 'PUBLICATION': publication, 'committed_source': Mock(return_value=TOOL),
                    'version_info': Mock(return_value=('1', 2100)), 'check_jms_lineage': Mock(),
                    'sha256': Mock(return_value='hash'), 'verify_legacy_checker': Mock(),
                    'apk_info': Mock(return_value=({'versionCode': android.BASELINE_CODE}, android.SIGNER, 0, 0, 0)),
                    'Github': Mock(), 'source_files': Mock(return_value={}), 'push_release': Mock(),
                    'quality_checks': Mock(return_value={}), 'publication_gates': Mock(return_value=[]),
                    'source_fingerprint': Mock(return_value='same')}
        (self.root / 'config').mkdir()
        (self.root / 'config/jms_publication.json').write_text(
            json.dumps({'baselineApk': 'base.apk', 'baselineSha256': 'hash'}), encoding='utf-8')
        # First an early committed HEAD with no local marker, then a valid
        # unmarked HEAD whose saved publication state points at another App.
        for outputs, reason in (([b'', ENTRY.encode(), EARLY.encode()], 'Early JMS'),
                                ([b'', b''], 'source/channel changed')):
            with self.subTest(reason=reason), patch.multiple(android, **settings), \
                    patch.object(android, 'execute', side_effect=outputs) as execute:
                with self.assertRaisesRegex(ReleaseError, reason):
                    android.publish(SimpleNamespace(channel='prerelease', dry_run=False))
                self.assertEqual(execute.call_args_list[1].args[0][-3:], [TOOL, '--', MARKER])
                self.assertTrue(all(call.kwargs.get('dry_run') for call in android.push_release.call_args_list))
                android.Github.return_value.api.assert_not_called()
                self.assertEqual(json.loads(state.read_text(encoding='utf-8'))['sourceCommit'], APP)

    def test_desktop_checks_app_tree_before_release_repository_or_upload(self):
        record = {'sourceCommit': APP, 'versionName': '1', 'versionCode': 1,
                  'distribution': 'installer-only', 'releaseTag': 'v1+1'}
        for platform in ('windows', 'linux', 'web'):
            validator = 'validate_web_inventory' if platform == 'web' else 'validate_inventory'
            for channel in ('stable', 'prerelease'):
                args = SimpleNamespace(artifact_directory=str(self.root), platform=platform,
                                       channel=channel, dry_run=False)
                with self.subTest(platform=platform, channel=channel), patch.object(desktop, 'ROOT', self.root), \
                        patch.object(desktop, validator, return_value=(record, {})), \
                        patch.object(desktop, 'git', side_effect=[ENTRY, EARLY]) as git, \
                        patch.object(desktop, 'Github') as github, patch.object(desktop.subprocess, 'run') as push:
                    with self.assertRaisesRegex(ReleaseError, 'Early JMS'):
                        desktop.publish_desktop(args)
                    self.assertEqual(git.call_args_list[0].args[-3:], (APP, '--', MARKER))
                    github.assert_not_called()
                    push.assert_not_called()


if __name__ == '__main__':
    unittest.main()
