import os
from pathlib import Path
import subprocess
import tempfile
import hashlib
import json
import unittest
from unittest.mock import patch

from jms_git_release import (
    GitReleaseError, check_jms_lineage, check_upstream, committed_source, git, push_release, verify_build_record,
)


class GitReleaseTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.previous = Path.cwd()
        self.addCleanup(os.chdir, self.previous)
        self.root = Path(self.temp.name)
        self.remote = str(self.root / 'remote.git')
        self.run_git('init', '--bare', '-q', self.remote)
        self.work = self.root / 'work'
        self.work.mkdir()
        os.chdir(self.work)
        self.run_git('init', '-q', '-b', 'main')
        self.run_git('config', 'user.name', 'fixture')
        self.run_git('config', 'user.email', 'fixture@users.noreply.github.com')
        self.run_git('config', 'core.autocrlf', 'false')
        Path('.git/jms-private-domains').write_text('private.example\n')
        self.base = self.commit('chore: baseline', 'base')
        self.run_git('push', '-q', self.remote, 'main')
        self.run_git('checkout', '-qb', 'jms')
        self.first = self.commit('fix: first change', 'first')
        self.second = self.commit('test: second change', 'second')

    def run_git(self, *args):
        return subprocess.check_output(['git', *args], stderr=subprocess.PIPE).decode().strip()

    def commit(self, message, content):
        Path('source.txt').write_text(content)
        self.run_git('add', 'source.txt')
        self.run_git('commit', '-qm', message)
        return self.run_git('rev-parse', 'HEAD')

    def test_order_main_tag_and_idempotent_resume(self):
        push_release(self.remote, self.second, 'vfixture', dry_run=True)
        self.assertNotIn('refs/heads/jms', self.run_git('ls-remote', self.remote))
        push_release(self.remote, self.second, 'vfixture')
        # Simulate interruption after atomic push, before local state was saved.
        push_release(self.remote, self.second, 'vfixture')
        self.assertEqual(self.base, self.run_git('--git-dir=' + self.remote, 'rev-parse', 'main'))
        self.assertEqual(self.second, self.run_git('--git-dir=' + self.remote, 'rev-parse', 'refs/tags/vfixture'))
        self.assertEqual([self.first, self.second], self.run_git('--git-dir=' + self.remote, 'rev-list', '--reverse', self.base + '..jms').splitlines())

    def test_build_inputs_bind_to_real_commit_bytes(self):
        from verify_jms_snapshot import verify_snapshot
        import jms_publication
        inputs = [{'path': 'source.txt', 'sha256': hashlib.sha256(b'second').hexdigest()}]
        with patch.object(jms_publication, 'ROOT', self.work):
            verify_snapshot(self.second, inputs)
            with self.assertRaises(jms_publication.ReleaseError):
                verify_snapshot(self.first, inputs)

    def test_ancestor_candidate_keeps_newer_branch_and_original_tag(self):
        with self.assertRaises(GitReleaseError):
            committed_source(self.first)
        self.assertEqual(self.first, committed_source(self.first, allow_ancestor=True))
        push_release(self.remote, self.first, 'vfixture', branch_commit=self.second)
        push_release(self.remote, self.first, 'vfixture', branch_commit=self.second)
        self.assertEqual(self.second, self.run_git('--git-dir=' + self.remote, 'rev-parse', 'jms'))
        self.assertEqual(self.first, self.run_git('--git-dir=' + self.remote, 'rev-parse', 'refs/tags/vfixture'))
        self.assertEqual(self.base, self.run_git('--git-dir=' + self.remote, 'rev-parse', 'main'))
        with self.assertRaises(GitReleaseError):
            push_release(self.remote, self.first, 'vother', branch_commit=self.first)

    def test_ancestor_candidate_cannot_hide_newer_private_commit(self):
        head = self.commit('fix: later change', 'https://service.private.example')
        with self.assertRaises(GitReleaseError):
            push_release(self.remote, self.first, 'vfixture', branch_commit=head)
        self.assertNotIn('refs/heads/jms', self.run_git('ls-remote', self.remote))

    def test_ancestor_candidate_rejects_dirty_and_unrelated_source(self):
        Path('source.txt').write_text('dirty')
        with self.assertRaises(GitReleaseError):
            committed_source(self.first, allow_ancestor=True)
        self.run_git('restore', 'source.txt')
        self.run_git('checkout', '--detach', self.base)
        other = self.commit('fix: different lineage', 'other')
        self.run_git('checkout', 'jms')
        with self.assertRaises(GitReleaseError):
            committed_source(other, allow_ancestor=True)

    def test_gitlink_is_a_pointer_and_does_not_hide_blob_findings(self):
        from check_jms_git_privacy import blob_findings, tree_entries
        self.run_git('update-index', '--add', '--cacheinfo', '160000,' + self.base + ',external-source')
        self.run_git('commit', '-qm', 'chore: pin external source')
        entries = tree_entries('HEAD')
        self.assertEqual('commit', entries['external-source'][0])
        self.assertEqual([('source.txt', [])], blob_findings(entries, ['private.example']))

    def test_non_fast_forward_and_existing_tag_refused(self):
        push_release(self.remote, self.second, 'vfixture')
        self.run_git('checkout', '--detach', self.base)
        other = self.commit('fix: divergent change', 'other')
        self.run_git('push', '-q', self.remote, other + ':refs/heads/fixture-divergence')
        self.run_git('checkout', 'jms')
        self.run_git('--git-dir=' + self.remote, 'update-ref', 'refs/heads/jms', other)
        with self.assertRaises(GitReleaseError):
            push_release(self.remote, self.second, 'vnext')
        self.assertEqual(other, self.run_git('--git-dir=' + self.remote, 'rev-parse', 'jms'))
        self.run_git('--git-dir=' + self.remote, 'update-ref', 'refs/heads/jms', self.second)
        self.run_git('--git-dir=' + self.remote, 'update-ref', 'refs/tags/vnext', self.base)
        with self.assertRaises(GitReleaseError):
            push_release(self.remote, self.second, 'vnext')

    def test_interruption_before_push_can_resume(self):
        real_run = subprocess.run
        def interrupted(command, **kwargs):
            if 'push' in command:
                raise OSError('fixture interruption')
            return real_run(command, **kwargs)
        with patch('jms_git_release.subprocess.run', side_effect=interrupted), self.assertRaises(OSError):
            push_release(self.remote, self.second, 'vfixture')
        push_release(self.remote, self.second, 'vfixture')
        self.assertEqual(self.second, self.run_git('--git-dir=' + self.remote, 'rev-parse', 'jms'))

    def test_dirty_wrong_branch_and_old_build_refused(self):
        Path('source.txt').write_text('dirty')
        with self.assertRaises(GitReleaseError):
            committed_source()
        self.run_git('restore', 'source.txt')
        self.run_git('checkout', 'main')
        with self.assertRaises(GitReleaseError):
            committed_source()
        with self.assertRaises(GitReleaseError):
            verify_build_record({'sourceCommit': self.second, 'workspaceCommit': self.second}, self.second)

    def test_shallow_history_is_not_treated_as_unrelated(self):
        with patch('jms_git_release.git', return_value='true') as command:
            with self.assertRaisesRegex(GitReleaseError, 'Shallow history'):
                check_upstream()
            command.assert_called_once_with('rev-parse', '--is-shallow-repository')

    def test_removed_secret_blocks_push(self):
        self.commit('fix: intermediate', 'https://service.private.example')
        head = self.commit('fix: clean final', 'clean')
        with self.assertRaises(GitReleaseError):
            push_release(self.remote, head, 'vfixture')
        self.assertNotIn('refs/heads/jms', self.run_git('ls-remote', self.remote))

    def prepare_source(self, *, tv=False):
        repository = 'jim608/JMS-Android-TV' if tv else 'jim608/JMS-Android'
        path = 'config/jms_android_tv_updates.json' if tv else 'config/jms_updates.json'
        Path('config').mkdir()
        Path(path).write_text(json.dumps({'owner': 'jim608', 'repo': repository.split('/')[1]}))
        Path('LICENSE').write_text('GPLv3 fixture')
        self.run_git('add', path, 'LICENSE')
        anchor = self.commit('chore: source anchor', 'app')
        self.enterContext(patch.dict('jms_git_release.JMS_SOURCES', {repository: (anchor, path)}))
        check = self.enterContext(patch('jms_git_release.verify_media_dependencies'))
        return repository, anchor, check

    def test_independent_local_build_without_network_or_fladder_remote(self):
        repo, anchor, check = self.prepare_source()
        with patch('jms_git_release.git', wraps=git) as calls:
            self.assertEqual((repo, anchor), check_jms_lineage(expected=anchor))
        check.assert_called_once_with(Path.cwd())
        self.assertFalse(any(call.args[0] in ('fetch', 'ls-remote', 'remote') for call in calls.call_args_list))
        check.side_effect = ValueError('player drift')
        with self.assertRaisesRegex(ValueError, 'player drift'):
            check_jms_lineage()

    def test_wrong_channel_and_changed_update_feed_fail_closed(self):
        self.prepare_source(tv=True)
        with self.assertRaisesRegex(GitReleaseError, 'Wrong JMS source'):
            check_jms_lineage('jim608/JMS-Android')
        Path('config/jms_android_tv_updates.json').write_text('{"owner":"jim608","repo":"JMS-Android"}')
        self.run_git('add', 'config/jms_android_tv_updates.json')
        self.commit('chore: wrong feed', 'app')
        with self.assertRaisesRegex(GitReleaseError, 'update feed'):
            check_jms_lineage()

    def test_license_and_shallow_history_are_guarded(self):
        self.prepare_source()
        with patch('jms_git_release.git', return_value='true'):
            with self.assertRaisesRegex(GitReleaseError, 'Shallow history'):
                check_jms_lineage()
        Path('LICENSE').write_text('changed')
        self.run_git('add', 'LICENSE')
        self.commit('chore: replaced license', 'app')
        with self.assertRaisesRegex(GitReleaseError, 'GPLv3'):
            check_jms_lineage()

    def test_online_gate_only_reads_verified_jms_and_rejects_unmerged_or_rewound_history(self):
        repo, anchor, _ = self.prepare_source(tv=True)
        url = 'https://github.com/' + repo + '.git'
        head = self.commit('feat: new version', 'updated')
        self.run_git('checkout', '-qb', 'elsewhere', anchor)
        other = self.commit('feat: divergent history', 'elsewhere')
        self.run_git('checkout', 'jms')
        def local(*args):
            if args[0] == 'ls-remote':
                if args[1] == '--get-url':
                    self.assertEqual(args[2], url)
                    return url
                self.assertEqual(args[1:], ('--exit-code', '--refs', url, 'refs/heads/jms'))
                return remote
            self.assertNotIn(args[0], ['fetch', 'push'])
            return git(*args)
        with patch('jms_git_release.git', side_effect=local):
            remote = anchor + '\trefs/heads/jms'
            self.assertEqual((repo, head), check_jms_lineage(repo, online=True))
            for remote in ('', head + '\trefs/heads/main', other + '\trefs/heads/jms', self.first + '\trefs/heads/jms'):
                with self.subTest(advertised=remote), self.assertRaises(GitReleaseError):
                    check_jms_lineage(repo, online=True)

    def test_selected_lineage_does_not_follow_remote_default(self):
        Path('config').mkdir()
        Path('config/jms_upstream.json').write_text(
            '{"repository":"https://github.com/DonutWare/Fladder.git","branch":"refs/heads/main"}')
        calls = []
        def selected(*args):
            calls.append(args)
            return {('rev-parse', '--is-shallow-repository'): 'false',
                    ('remote',): 'origin',
                    ('remote', 'get-url', 'origin'): 'https://github.com/DonutWare/Fladder.git',
                    ('ls-remote', 'origin', 'refs/heads/main'): self.base + '\trefs/heads/main',
                    ('rev-parse', 'FETCH_HEAD'): self.base}.get(args, '')
        with patch('jms_git_release.git', side_effect=selected):
            self.assertEqual(('origin', 'refs/heads/main', self.base), check_upstream())
        self.assertIn(('merge-base', '--is-ancestor', self.base, 'HEAD'), calls)
        self.assertFalse(any('refs/heads/develop' in command for command in calls))

    def test_selected_lineage_still_rejects_unmerged_updates(self):
        Path('config').mkdir()
        Path('config/jms_upstream.json').write_text(
            '{"repository":"https://github.com/DonutWare/Fladder.git","branch":"refs/heads/main"}')
        def divergent(*args):
            if '--is-ancestor' in args:
                raise GitReleaseError('not integrated')
            return {('rev-parse', '--is-shallow-repository'): 'false',
                    ('remote',): 'origin',
                    ('remote', 'get-url', 'origin'): 'https://github.com/DonutWare/Fladder.git',
                    ('ls-remote', 'origin', 'refs/heads/main'): self.base + '\trefs/heads/main',
                    ('rev-parse', 'FETCH_HEAD'): self.base}.get(args, '')
        with patch('jms_git_release.git', side_effect=divergent):
            with self.assertRaisesRegex(GitReleaseError, 'unintegrated'):
                check_upstream()


if __name__ == '__main__':
    unittest.main()
