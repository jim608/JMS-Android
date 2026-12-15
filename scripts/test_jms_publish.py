import argparse
import copy
import hashlib
import io
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import jms_publication as policy
import publish_jms_release as publisher


class FakeGithub:
    def __init__(self, files):
        self.files = files
        self.uploads = []
        self.downloads = []
        self.publishes = 0
        self.patch_payloads = []
        self.fail_once = None
        self.release = {'id': 7, 'draft': True, 'tag_name': 'vfixture', 'name': 'JMS fixture', 'prerelease': True,
                        'body': 'fixture notes', 'assets': []}

    def api(self, endpoint, method='GET', payload=None):
        if method == 'PATCH':
            self.publishes += 1
            self.patch_payloads.append(payload)
            self.release['draft'] = False
        return copy.deepcopy(self.release)

    def call(self, *arguments, **kwargs):
        path = Path(arguments[3])
        name = path.name
        if self.fail_once == name:
            self.fail_once = None
            raise policy.ReleaseError('fixture interrupted upload')
        self.uploads.append(name)
        self.release['assets'].append({'id': len(self.uploads), 'name': name, 'state': 'uploaded',
            'size': path.stat().st_size, 'digest': 'sha256:' + policy.sha256(path)})

    def asset_bytes(self, asset, destination):
        self.downloads.append(asset['name'])
        shutil.copyfile(self.files[asset['name']]['path'], destination)


class PublisherTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.addCleanup(self.temporary.cleanup)

    def assets(self):
        result = {}
        for name in ['test.apk', 'update.json', 'JMS-test-source.zip']:
            path = self.root / name
            path.write_bytes(('fixture ' + name).encode())
            result[name] = {'path': str(path), 'size': path.stat().st_size, 'sha256': policy.sha256(path)}
        return result

    def state(self):
        return {'releaseId': 7, 'tag': 'vfixture', 'version': 'fixture', 'prerelease': True, 'notes': 'fixture notes'}

    def test_partial_draft_upload_resumes_without_duplicate_uploads(self):
        files = self.assets()
        github = FakeGithub(files)
        github.fail_once = 'update.json'
        state = self.state()
        target = self.root / 'verified'
        target.mkdir()
        saved = []
        with self.assertRaises(policy.ReleaseError):
            policy.upload_complete_release(github, state, files, lambda: saved.append(copy.deepcopy(state)), target)
        self.assertTrue(github.release['draft'])
        self.assertEqual(github.publishes, 0)
        policy.upload_complete_release(github, state, files, lambda: saved.append(copy.deepcopy(state)), target)
        self.assertEqual(github.uploads, list(files))
        self.assertEqual(github.publishes, 1)
        self.assertEqual(github.patch_payloads, [{'draft': False, 'make_latest': 'false'}])
        self.assertFalse(github.release['draft'])
        policy.upload_complete_release(github, state, files, lambda: None, target)
        self.assertEqual(github.uploads, list(files))
        self.assertEqual(github.publishes, 1)

    def test_stable_release_becomes_latest_after_complete_verified_upload(self):
        files = self.assets()
        github = FakeGithub(files)
        github.release['prerelease'] = False
        state = dict(self.state(), prerelease=False)
        target = self.root / 'stable-verified'
        target.mkdir()
        policy.upload_complete_release(github, state, files, lambda: None, target)
        self.assertEqual(github.uploads, list(files))
        self.assertEqual(github.downloads, list(files))
        self.assertEqual(github.patch_payloads, [{'draft': False, 'make_latest': 'true'}])

    def test_verified_download_cache_requires_current_digest_and_intact_bytes(self):
        files = self.assets()
        github = FakeGithub(files)
        state = self.state()
        target = self.root / 'verified-cache'
        target.mkdir()
        policy.upload_complete_release(github, state, files, lambda: None, target)
        github.downloads.clear()
        policy.upload_complete_release(github, state, files, lambda: None, target)
        self.assertEqual(github.downloads, [])
        (target / 'test.apk').write_bytes(b'partial')
        policy.upload_complete_release(github, state, files, lambda: None, target)
        self.assertEqual(github.downloads, ['test.apk'])
        github.downloads.clear()
        for asset in github.release['assets']:
            if asset['name'] == 'update.json':
                asset.pop('digest')
        policy.upload_complete_release(github, state, files, lambda: None, target)
        self.assertEqual(github.downloads, ['update.json'])
        self.assertEqual(github.publishes, 1)

    def test_existing_content_or_channel_mismatch_never_mutates(self):
        files = self.assets()
        for change in [{'body': 'different'}, {'name': 'JMS other'}, {'prerelease': False}, {'tag_name': 'elsewhere'}]:
            with self.subTest(change=change):
                github = FakeGithub(files)
                github.release.update(change)
                with self.assertRaises(policy.ReleaseError):
                    policy.upload_complete_release(github, self.state(), files, lambda: None, self.root)
                self.assertEqual(github.uploads, [])
                self.assertEqual(github.publishes, 0)

    def test_published_missing_asset_is_not_repaired_by_mutation(self):
        github = FakeGithub(self.assets())
        github.release['draft'] = False
        with self.assertRaises(policy.ReleaseError):
            policy.upload_complete_release(github, self.state(), github.files, lambda: None, self.root)
        self.assertEqual(github.uploads, [])

    def test_digest_size_duplicate_and_unexpected_asset_rejected(self):
        files = self.assets()
        asset = {'name': 'test.apk', 'state': 'uploaded', 'size': files['test.apk']['size'],
                 'digest': 'sha256:' + files['test.apk']['sha256']}
        for assets in [[dict(asset, size=1)], [dict(asset, digest='sha256:' + '0' * 64)],
                       [asset, asset], [dict(asset, name='extra')], [dict(asset, state='new')]]:
            with self.subTest(assets=assets), self.assertRaises(policy.ReleaseError):
                policy.match_assets({'assets': assets}, files)

    def test_corrupt_draft_download_blocks_publication(self):
        files = self.assets()
        github = FakeGithub(files)
        target = self.root / 'download'
        target.mkdir()
        def corrupt(asset, destination):
            Path(destination).write_bytes(b'wrong content')
        github.asset_bytes = corrupt
        with self.assertRaises(policy.ReleaseError):
            policy.upload_complete_release(github, self.state(), files, lambda: None, target)
        self.assertTrue(github.release['draft'])
        self.assertEqual(github.publishes, 0)

    def asset_download_runner(self, responses):
        pending = iter(responses)
        def run(command, **arguments):
            response = next(pending)
            if isinstance(response, Exception):
                raise response
            returncode, diagnostic, content = response
            arguments['stdout'].write(content)
            arguments['stdout'].flush()
            return policy.subprocess.CompletedProcess(command, returncode, stderr=diagnostic)
        return run

    def test_authenticated_download_retries_known_network_failure_once(self):
        content = b'complete synthetic asset'
        asset = {'id': 41, 'size': len(content), 'state': 'uploaded'}
        github = policy.Github()
        destination = self.root / 'network-download'
        for diagnostic in [b'i/o timeout', b'connection timed out', b'unexpected EOF',
                           b'connection reset by peer', b'net/http: TLS handshake timeout',
                           b'HTTP 502 Bad Gateway', b'HTTP/2.0 503 Service Unavailable',
                           b'status code: 504']:
            with self.subTest(diagnostic=diagnostic), patch.object(policy.subprocess, 'run',
                    side_effect=self.asset_download_runner([(1, diagnostic, b'partial'), (0, b'', content)])) as run:
                github.asset_bytes(asset, destination)
                self.assertEqual(run.call_count, 2)
                self.assertEqual(destination.read_bytes(), content)
                self.assertEqual(run.call_args_list[0].args, run.call_args_list[1].args)

    def test_authenticated_download_process_timeout_retries_once(self):
        content = b'complete synthetic asset'
        asset = {'id': 41, 'size': len(content), 'state': 'uploaded'}
        with patch.object(policy.subprocess, 'run', side_effect=self.asset_download_runner([
                policy.subprocess.TimeoutExpired('synthetic-gh', 600), (0, b'', content)])) as run:
            destination = self.root / 'timeout-download'
            policy.Github().asset_bytes(asset, destination)
            self.assertEqual(run.call_count, 2)
            self.assertEqual(destination.read_bytes(), content)

    def test_authenticated_download_second_network_failure_stops(self):
        asset = {'id': 41, 'size': 23, 'state': 'uploaded'}
        with patch.object(policy.subprocess, 'run', side_effect=self.asset_download_runner([
                (1, b'unexpected EOF', b'partial'), (1, b'connection reset upstream diagnostic hidden', b'')])) as run:
            with self.assertRaisesRegex(policy.ReleaseError, '^Authenticated asset download failed: transient network error$'):
                policy.Github().asset_bytes(asset, self.root / 'failed-download')
            self.assertEqual(run.call_count, 2)

    def test_authenticated_download_permission_unknown_or_size_error_never_retries(self):
        asset = {'id': 41, 'size': 23, 'state': 'uploaded'}
        for response, classification in [
                ((1, b'HTTP 401 unauthorized with unexpected EOF', b''), 'permission denied'),
                ((1, b'HTTP 403 forbidden with TLS handshake timeout', b''), 'permission denied'),
                ((1, b'unrecognized upstream diagnostic hidden', b''), 'unrecognized download error'),
                ((0, b'unexpected EOF', b'wrong size'), 'size mismatch')]:
            with self.subTest(response=response), patch.object(policy.subprocess, 'run',
                    side_effect=self.asset_download_runner([response])) as run:
                with self.assertRaises(policy.ReleaseError) as caught:
                    policy.Github().asset_bytes(asset, self.root / 'no-retry-download')
                self.assertIn(classification, str(caught.exception))
                self.assertNotIn('upstream diagnostic hidden', str(caught.exception))
                self.assertEqual(run.call_count, 1)

    def test_authenticated_download_retry_preserves_digest_gate(self):
        files = self.assets()
        github = FakeGithub(files)
        name = 'test.apk'
        expected = files[name]
        github.release['assets'] = [{'id': 41, 'name': name, 'size': expected['size'],
                                    'state': 'uploaded', 'digest': 'sha256:' + expected['sha256']}]
        github.asset_bytes = policy.Github().asset_bytes
        target = self.root / 'wrong-digest-download'
        target.mkdir()
        wrong_content = b'x' * expected['size']
        with patch.object(policy.subprocess, 'run', side_effect=self.asset_download_runner([
                (1, b'unexpected EOF', b''), (0, b'', wrong_content)])) as run:
            with self.assertRaisesRegex(policy.ReleaseError, 'Draft asset content differs'):
                policy.upload_complete_release(github, self.state(), files, lambda: None, target)
            self.assertEqual(run.call_count, 2)
        self.assertTrue(github.release['draft'])
        self.assertEqual(github.publishes, 0)
        self.assertEqual(github.uploads, [])

    def test_exclusive_lock_recovers_after_exception(self):
        lock = self.root / 'release.lock'
        with self.assertRaisesRegex(RuntimeError, 'fixture'):
            with policy.release_lock(lock):
                with self.assertRaises(policy.ReleaseError):
                    with policy.release_lock(lock):
                        self.fail('Concurrent publication entered')
                raise RuntimeError('fixture')
        with policy.release_lock(lock):
            self.assertTrue(lock.exists())

    def test_atomic_state_file_is_readable_and_has_no_pending_file(self):
        path = self.root / 'state.json'
        policy.save_json(path, {'phase': 'draft'})
        policy.save_json(path, {'phase': 'verified'})
        self.assertEqual(policy.read_json(path), {'phase': 'verified'})
        self.assertFalse(path.with_suffix('.json.pending').exists())

    def evidence(self, name, value):
        path = self.root / name
        policy.save_json(path, value)
        return {'path': name, 'sha256': policy.sha256(path)}

    def test_custody_and_native_gates_are_hash_bound_not_key_name_based(self):
        apk = self.root / 'baseline.apk'
        with zipfile.ZipFile(apk, 'w') as archive:
            archive.writestr('lib/arm64-v8a/libmdk.so', b'fixture native')
        audit = self.evidence('audit.json', {'fixture': True, 'status': 'PASS'})
        signing = {'status': 'APPROVED', 'signerSha256': policy.SIGNER, 'knownCompromise': False,
                   'ownerStatement': 'test fixture, not a real custody claim', 'reviewedAt': 'fixture',
                   'sharingHistory': 'fixture, no real custody assertion', 'backupCustody': 'fixture',
                   'localExposureAudit': 'PASS', 'auditEvidence': audit}
        native = {'status': 'APPROVED', 'missing': [], 'nativeHashes': policy.native_hashes(apk),
                  'reviewedBy': 'fixture', 'legalBasis': ['fixture'], 'materials': [audit]}
        config = {'schemaVersion': 1, 'repository': policy.REPOSITORY,
                  'signingEvidence': self.evidence('signing.json', signing),
                  'nativeEvidence': self.evidence('native.json', native)}
        with patch.object(policy, 'ROOT', self.root):
            self.assertEqual(policy.publication_gates(config, apk), [])
            signing.pop('sharingHistory')
            incomplete = dict(config, signingEvidence=self.evidence('partial.json', signing))
            self.assertTrue(any('sharing' in message for message in policy.publication_gates(incomplete, apk)))
            self.assertTrue(policy.publication_gates(config, apk, signer='different'))
            (self.root / 'audit.json').write_text('changed')
            self.assertEqual(len(policy.publication_gates(config, apk)), 2)
            self.assertEqual(len(policy.publication_gates(dict(config, signingEvidence=None, nativeEvidence=None), apk)), 2)

    def test_other_repository_and_unapproved_custody_are_rejected(self):
        self.assertTrue(policy.publication_gates({'schemaVersion': 1, 'repository': 'DonutWare/Fladder'}, None))
        github = policy.Github()
        with self.assertRaises(policy.ReleaseError):
            github.api('repos/jim608/JMS-Android-other/releases', 'POST', {})
        with self.assertRaises(policy.ReleaseError):
            github.api('repos/DonutWare/Fladder/releases', 'POST', {})

    def test_https_download_hosts_are_restricted(self):
        self.assertTrue(policy.allowed_url('https://github.com/jim608/JMS-Android/releases/download/v1/app.apk'))
        self.assertTrue(policy.allowed_url('https://release-assets.githubusercontent.com/x?signature=fixture', redirect=True))
        for url in ['http://github.com/jim608/JMS-Android/releases/download/v1/app.apk',
                    'https://github.com/DonutWare/Fladder/releases/download/v1/app.apk',
                    'https://example.com/app.apk', 'https://' + 'user:' + 'password@github.com/jim608/JMS-Android/releases/download/x/y']:
            self.assertFalse(policy.allowed_url(url, redirect=True))

    def test_anonymous_download_rejects_wrong_hash_and_cleans_temporary_file(self):
        target = self.root / 'download.apk'
        payload = b'fixture apk'
        opener = unittest.mock.Mock()
        opener.open.return_value = io.BytesIO(payload)
        with patch.object(policy.urllib.request, 'build_opener', return_value=opener):
            with self.assertRaises(policy.ReleaseError):
                policy.anonymous_download('https://github.com/jim608/JMS-Android/releases/download/v1/a.apk',
                                          target, len(payload), '0' * 64)
        self.assertFalse(target.exists())
        self.assertFalse(target.with_suffix('.apk.part').exists())
        request = opener.open.call_args.args[0]
        self.assertFalse(request.has_header('Authorization'))

    def test_local_candidate_binding_preserves_original_record_and_checks_inputs(self):
        original = self.root / 'build.json'
        original.write_text('original evidence')
        apk = self.root / 'candidate.apk'
        with zipfile.ZipFile(apk, 'w') as archive:
            archive.writestr('lib/arm64-v8a/libapp.so', b'JMS-build-fixture')
        record = {'mode': 'release', 'buildId': 'JMS-build-fixture', 'sourceCommit': 'reviewed', 'workspaceCommit': 'reviewed', 'gitSourceVerified': True,
                  'inputs': [{'path': 'lib/main.dart', 'sha256': 'fixture'}]}
        with patch.object(publisher, 'require_bound_sources') as bound, patch.object(publisher, 'verify_snapshot') as snapshot:
            result = publisher.bind_candidate_record(record, 'reviewed', apk, original)
            bound.assert_called_once_with(record)
            snapshot.assert_called_once_with('reviewed', record['inputs'])
            self.assertEqual(result['sourceCommit'], 'reviewed')
            self.assertEqual(record['sourceCommit'], 'reviewed')
            with self.assertRaises(RuntimeError):
                publisher.bind_candidate_record(dict(record, sourceCommit='old'), 'reviewed', apk, original)
            self.assertEqual(original.read_text(), 'original evidence')
            with self.assertRaisesRegex(policy.ReleaseError, 'build ID'):
                publisher.bind_candidate_record(dict(record, buildId='wrong'), 'reviewed', apk, original)
            bound.side_effect = ValueError('Build input drift')
            with self.assertRaisesRegex(ValueError, 'Build input drift'):
                publisher.bind_candidate_record(record, 'reviewed', apk, original)

    def test_quality_cache_reuses_unchanged_scopes_and_rejects_modified_logs(self):
        def run(command, log, timeout):
            log.write_text('PASS')
        with patch.object(publisher, 'ROOT', self.root), patch.object(publisher, 'PUBLICATION', self.root), \
             patch.object(publisher, 'execute', side_effect=run) as execute:
            files = {'lib/main.dart': 'app', 'scripts/tool.py': 'tool', 'docs/status.md': 'old',
                     'vendor/media_kit_video/lib/video.dart': 'vendored app'}
            publisher.quality_checks(files)
            self.assertEqual(execute.call_count, 3)
            publisher.quality_checks(dict(files, **{'docs/status.md': 'new'}))
            self.assertEqual(execute.call_count, 3)
            vendor_changed = dict(files, **{'vendor/media_kit_video/lib/video.dart': 'changed'})
            publisher.quality_checks(vendor_changed)
            self.assertEqual(execute.call_count, 5)
            self.assertEqual([call.kwargs['log'].name for call in execute.call_args_list[-2:]],
                             ['flutter-tests.log', 'flutter-analyze.log'])
            scripts_changed = dict(vendor_changed, **{'scripts/tool.py': 'changed'})
            publisher.quality_checks(scripts_changed)
            self.assertEqual(execute.call_count, 6)
            (self.root / 'flutter-tests.log').write_text('tampered')
            publisher.quality_checks(scripts_changed)
            self.assertEqual(execute.call_count, 7)

    def test_quality_cache_dart_script_rechecks_analysis_and_publication_only(self):
        def run(command, log, timeout):
            log.write_text('PASS')
        with patch.object(publisher, 'ROOT', self.root), patch.object(publisher, 'PUBLICATION', self.root), \
             patch.object(publisher, 'execute', side_effect=run) as execute:
            files = {'lib/main.dart': 'app', 'scripts/prepare_jms_web_bootstrap.dart': 'Dart helper',
                     'scripts/tool.py': 'Python helper', 'docs/status.md': 'documentation'}
            publisher.quality_checks(files)
            self.assertEqual(execute.call_count, 3)
            dart_changed = dict(files, **{'scripts/prepare_jms_web_bootstrap.dart': 'changed Dart helper'})
            result = publisher.quality_checks(dart_changed)
            self.assertEqual([call.kwargs['log'].name for call in execute.call_args_list[3:]],
                             ['flutter-analyze.log', 'publication-tests.log'])
            self.assertEqual([log['reused'] for log in result['logs']], [True, False, False])
            python_changed = dict(dart_changed, **{'scripts/tool.py': 'changed Python helper'})
            result = publisher.quality_checks(python_changed)
            self.assertEqual(execute.call_count, 6)
            self.assertEqual(execute.call_args.kwargs['log'].name, 'publication-tests.log')
            self.assertEqual([log['reused'] for log in result['logs']], [True, True, False])
            result = publisher.quality_checks(dict(python_changed, **{'docs/status.md': 'changed documentation'}))
            self.assertEqual(execute.call_count, 6)
            self.assertTrue(all(log['reused'] for log in result['logs']))

    def test_quality_cache_analyzer_covers_dart_outside_application_directories(self):
        def run(command, log, timeout):
            log.write_text('PASS')
        for index, path in enumerate(('analyzer_fixture.dart', 'tool/analyzer_fixture.dart', 'docs/example.dart')):
            with self.subTest(path=path):
                publication = self.root / f'analysis-case-{index}'
                publication.mkdir()
                with patch.object(publisher, 'ROOT', self.root), patch.object(publisher, 'PUBLICATION', publication), \
                     patch.object(publisher, 'execute', side_effect=run) as execute:
                    files = {'lib/main.dart': 'app', path: 'Dart source'}
                    publisher.quality_checks(files)
                    result = publisher.quality_checks(dict(files, **{path: 'changed Dart source'}))
                    self.assertEqual(execute.call_count, 4)
                    self.assertEqual(execute.call_args.kwargs['log'].name, 'flutter-analyze.log')
                    self.assertEqual([log['reused'] for log in result['logs']], [True, False, True])

    def test_source_scanner_refuses_secret_material(self):
        with patch.object(policy, 'ROOT', self.root):
            policy.execute(['git', 'init', '-q'])
            (self.root / 'lib').mkdir()
            (self.root / 'lib/private.dart').write_bytes(b'-----BEGIN ' + b'PRIVATE KEY-----')
            with self.assertRaises(policy.ReleaseError):
                policy.source_files()

    def test_failed_preflight_cannot_reach_build_or_remote_write(self):
        config = {'baselineApk': 'base.apk', 'baselineSha256': 'fixture'}
        github = unittest.mock.Mock()
        with patch.object(publisher, 'PUBLICATION', self.root / 'publication'), \
             patch.object(publisher, 'ROOT', self.root), \
             patch.object(publisher, 'read_json', return_value=config), \
             patch.object(publisher, 'sha256', return_value='fixture'), \
             patch.object(publisher, 'apk_info', return_value=({'versionCode': 2008}, policy.SIGNER, True, '', '')), \
             patch.object(publisher, 'verify_legacy_checker'), \
             patch.object(publisher, 'committed_source', return_value='fixture'), \
             patch.object(publisher, 'check_jms_lineage') as lineage, \
             patch.object(publisher, 'push_release'), \
             patch.object(publisher, 'Github', return_value=github), \
             patch.object(publisher, 'source_files', return_value={}), \
             patch.object(publisher, 'quality_checks', return_value={'status': 'PASS'}), \
             patch.object(publisher, 'publication_gates', return_value=['NATIVE: missing exact sources']), \
             patch.object(publisher, 'version_info', return_value=('0.11.1-jms.9', 2009)), \
             patch.object(publisher, 'execute') as run:
            with self.assertRaisesRegex(policy.ReleaseError, 'missing exact sources'):
                publisher.publish(argparse.Namespace(channel='prerelease', dry_run=False))
            lineage.assert_called_once_with(publisher.REPOSITORY, online=True, expected='fixture')
            run.assert_called_once_with([publisher.sys.executable, 'scripts/check_jms_git_privacy.py', '--tree', 'fixture'])
            github.call.assert_not_called()
            github.api.assert_not_called()
            github.releases.assert_not_called()


if __name__ == '__main__':
    unittest.main()
