"""Release gates with synthetic offline metadata and no git pushes."""
import json
import unittest
from unittest.mock import patch

import jms_flatpak_channel as pages
import sync_jms_flatpak_release as sync
import test_jms_flatpak_channel as fixtures


class CompletionTests(unittest.TestCase):
    def setUp(self):
        case = fixtures.ChannelTests()
        self.addCleanup(case.doCleanups)
        case.setUp()
        self.case = case
        self.plan = plan = case.sync('check')
        self.files = pages.read_json(case.proof)['files']
        self.receipt = 'SIGNATURE_VERIFICATION73.json'
        self.signature = {k: plan[k] for k in ('sourceCommit', 'targetOstreeCommit', 'appRef', 'originUrl', 'ciRunId')}
        self.signature.update(publicKeySummaryCommitAndStandaloneBundleVerification=True,
                              verifiedInstall=True, verifiedReinstall=True, ciArtifactSha256='a' * 64,
                              verificationCommit=plan['sourceCommit'], signedBundleSha256='b' * 64,
                              publicKeySha256=plan['publicKey']['sha256'],
                              publicKeyFingerprint=plan['publicKey']['fingerprint'],
                              summarySha256=self.files['flatpak/beta/summary']['sha256'],
                              summarySignatureSha256=self.files['flatpak/beta/summary.sig']['sha256'])
        self.raw = json.dumps(self.signature).encode()
        bundle = 'JMS-Linux-0.12.1-jms.73-x86_64-signed.flatpak'
        self.assets = {n: (1, 'c' * 64) for n in (
            'JMS-0.12.1-jms.73-source.zip', 'JMS-Linux-0.12.1-jms.73-flatpak-native-materials.tar.gz',
            'JMS-Linux-0.12.1-jms.73-flatpak-payload.tar.gz', 'flatpak-native-sources.json')}
        self.assets.update({bundle: (2, 'b' * 64), self.receipt: (len(self.raw), pages.sha(self.raw)),
                            'jms-release.gpg': (len(case.public), pages.sha(case.public))})
        self.record = dict(plan, repository=sync.REPO, sourceRepository='jim608/JMS-Android',
                           branch='beta', prerelease=True, signedBundle=bundle,
                           signatureReceiptSha256=pages.sha(self.raw), ciArtifactSha256='a' * 64,
                           verificationCommit=plan['sourceCommit'],
                           assets=[dict(name=n, size=s, sha256=h) for n, (s, h) in self.assets.items()])
        self.release = dict(draft=False, prerelease=True, tag_name=plan['releaseTag'],
                            html_url=plan['sourceReleaseUrl'], target_commitish='a' * 40,
                            assets=[dict(name=n, size=s, digest='sha256:' + h, state='uploaded')
                                    for n, (s, h) in self.assets.items()])

    def test_release_and_signature_match(self):
        receipt, assets = sync.validate_release(self.plan, self.record, self.release)
        sync.validate_signature(self.plan, self.record, self.files, receipt, assets, self.raw)

    def test_unpublished_or_wrong_branch(self):
        for field, value in [('draft', True), ('prerelease', False), ('tag_name', 'v0.12.1-jms.74'),
                             ('target_commitish', 'jms')]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                sync.validate_release(self.plan, self.record, {**self.release, field: value})
        for key in ('branch', 'originUrl', 'sourceCommit', 'targetOstreeCommit', 'appRef'):
            with self.subTest(key=key), self.assertRaises(ValueError):
                sync.validate_release(self.plan, {**self.record, key: 'different'}, self.release)

    def test_missing_source_and_tampered_download(self):
        self.release['assets'][0]['digest'] = 'sha256:' + '0' * 64
        with self.assertRaises(ValueError):
            sync.validate_release(self.plan, self.record, self.release)
        self.record['assets'].pop(0)
        self.release['assets'].pop(0)
        with self.assertRaises(ValueError):
            sync.validate_release(self.plan, self.record, self.release)
        with self.assertRaises(ValueError):
            sync.validate_signature(self.plan, self.record, self.files, self.receipt, self.assets, self.raw + b' ')

    def test_signed_gate_must_cover_candidate(self):
        for key in self.signature:
            raw = json.dumps({**self.signature, key: False}).encode()
            assets = {**self.assets, self.receipt: (len(raw), pages.sha(raw))}
            with self.subTest(key=key), self.assertRaises(ValueError):
                sync.validate_signature(self.plan, self.record, self.files, self.receipt, assets, raw)

    def test_upgrade_must_cover_matching_inventory_and_preserve_stable(self):
        proof = self.case.proof
        docs = self.case.docs
        upgrade = dict(mode='release', branch='beta', version=self.plan['versionName'],
                       sourceCommit=self.plan['sourceCommit'], toCommit=self.plan['targetOstreeCommit'],
                       productionPublicKeyFingerprint=self.plan['publicKey']['fingerprint'],
                       betaProofSha256=pages.digest(proof)['sha256'], productionSignatureVerified=True,
                       actualFlatpakUpdate=True, fixtureHashesUnchanged=True, settingsFixtureCount=3,
                       branchCoexistence=True, makeCurrentBothBranches=True,
                       stableCommitUntouched=pages.read_json(docs / 'publication.json')['targetOstreeCommit'])
        path = proof.parent / 'upgrade-proof.json'
        path.write_text(json.dumps(upgrade))
        sync.validate_upgrade(self.plan, docs, proof)
        for key in ('actualFlatpakUpdate', 'stableCommitUntouched', 'productionSignatureVerified',
                    'fixtureHashesUnchanged', 'settingsFixtureCount', 'betaProofSha256', 'toCommit'):
            with self.subTest(key=key), self.assertRaises(ValueError):
                path.write_text(json.dumps({**upgrade, key: False}))
                sync.validate_upgrade(self.plan, docs, proof)

    def test_deployment_verifies_current_files_and_other_branch(self):
        self.case.sync()
        docs = self.case.docs
        (docs / 'index.html').write_bytes(b'JMS')
        def load(url, size):
            path = url.removeprefix(sync.BASE).split('?')[0]
            return (docs / path).read_bytes()
        with patch.object(sync, 'fetch', side_effect=load):
            result = sync.verify_live(docs, self.plan, self.files)
            self.assertEqual(result['verifiedFiles'], len(self.files) + 7)
        with patch.object(sync, 'fetch', side_effect=lambda u, s: b'old' if '/repo/summary?' in u else load(u, s)):
            with self.assertRaisesRegex(ValueError, 'repo/summary'):
                sync.verify_live(docs, self.plan, self.files)

    def test_wait_until_publication_record_matches(self):
        self.case.sync()
        docs = self.case.docs
        new = (docs / 'publication-beta.json').read_bytes()
        with patch.object(sync, 'fetch', side_effect=[b'old', new]), patch.object(sync.time, 'sleep') as sleep:
            sync.wait_for_pages(docs, self.plan)
            sleep.assert_called_once()
        with patch.object(sync, 'fetch', return_value=b'old'), patch.object(sync.time, 'sleep'), \
                self.assertRaisesRegex(ValueError, 'Retry verify'):
            sync.wait_for_pages(docs, self.plan)

    def test_tag_must_point_to_release_commit(self):
        with patch.object(sync, 'git', side_effect=['jms', sync.ORIGIN, sync.ORIGIN, '.githooks', '',
                                                     'other refs/tags/v0.12.1-jms.73']), \
                patch.object(sync.Path, 'is_file', return_value=True), self.assertRaisesRegex(ValueError, 'tag'):
            sync.check_checkout(self.case.root, self.release, 'record')

    def test_refuses_unrelated_index_or_branch_drift(self):
        with patch.object(sync, 'git', side_effect=['', 'docs/other.txt']), \
                patch.object(sync.subprocess, 'run') as command, self.assertRaises(ValueError):
            sync.publish(self.case.root, 'head', self.plan, {'docs/a'})
        command.assert_not_called()
        with patch.object(sync, 'git', side_effect=['', 'docs/a', 'concurrent']), self.assertRaises(ValueError):
            sync.publish(self.case.root, 'head', self.plan, {'docs/a'})


if __name__ == '__main__':
    unittest.main()
