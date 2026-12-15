"""Release Git operations preserve existing JMS commits and never update main."""
import re
import subprocess
import json
from pathlib import Path

from check_jms_media_dependencies import verify_media_dependencies
from check_jms_git_privacy import load_policy, outgoing_findings, tree_entries, blob_findings


class GitReleaseError(RuntimeError):
    pass


def git(*args):
    result = subprocess.run(['git', *args], capture_output=True)
    if result.returncode:
        raise GitReleaseError('Git release operation refused; inspect local repository state')
    return result.stdout.decode().strip()


def committed_source(expected=None, *, allow_ancestor=False):
    if git('branch', '--show-current') != 'jms':
        raise GitReleaseError('Release requires the jms branch')
    if git('status', '--porcelain', '--untracked-files=all'):
        raise GitReleaseError('Release requires a clean committed worktree and index')
    commit = git('rev-parse', 'HEAD')
    if expected and expected != commit:
        if not allow_ancestor:
            raise GitReleaseError('Release state belongs to another jms commit')
        if git('rev-parse', '--verify', expected + '^{commit}') != expected:
            raise GitReleaseError('Candidate requires a full source commit identity')
        git('merge-base', '--is-ancestor', expected, commit)
    return expected or commit


def refs(remote):
    return {line.split()[1]: line.split()[0] for line in git('ls-remote', remote).splitlines()}


# Each codebase has its own published baseline. Never infer the channel from
# a local remote name, a user-supplied URL, or the latest Fladder commit.
JMS_SOURCES = {
    'jim608/JMS-Android': ('f11b2b9b5006547c0dbf3bb45307f1e15c1856b2', 'config/jms_updates.json'),
    'jim608/JMS-Android-TV': ('fa2c74dc7a4c0d422b5019d5911087c860389b63', 'config/jms_android_tv_updates.json'),
}
JMS_BRANCH = 'refs/heads/jms'


def check_jms_lineage(repository=None, *, online=False, expected=None):
    """Validate the local release tree, optionally against JMS's public branch."""
    if git('rev-parse', '--is-shallow-repository') != 'false':
        raise GitReleaseError('Shallow history cannot establish JMS ancestry')
    head = committed_source(expected)
    source = 'jim608/JMS-Android-TV' if Path('config/jms_android_tv_updates.json').is_file() else 'jim608/JMS-Android'
    if repository is not None and repository != source:
        raise GitReleaseError('Wrong JMS source repository for this release channel')
    baseline, update_file = JMS_SOURCES[source]
    owner, repo = source.split('/')
    if json.loads(git('show', head + ':' + update_file)) != {'owner': owner, 'repo': repo}:
        raise GitReleaseError('JMS update feed does not match this source repository')

    def require_ancestor(parent, child):
        try:
            git('--no-replace-objects', 'merge-base', '--is-ancestor', parent, child)
        except GitReleaseError:
            raise GitReleaseError('Missing or divergent JMS history; fetch and review the jms branch first') from None

    require_ancestor(baseline, head)
    if git('rev-parse', head + ':LICENSE') != git('rev-parse', baseline + ':LICENSE'):
        raise GitReleaseError('The published JMS GPLv3 license changed; review required')
    verify_media_dependencies(Path.cwd())
    if online:
        url = 'https://github.com/' + source + '.git'
        if git('ls-remote', '--get-url', url) != url:
            raise GitReleaseError('Unexpected JMS repository URL rewrite')
        advertised = git('ls-remote', '--exit-code', '--refs', url, JMS_BRANCH).split()
        if len(advertised) != 2 or advertised[1] != JMS_BRANCH or not re.fullmatch(r'[0-9a-f]{40}', advertised[0]):
            raise GitReleaseError('Could not verify the published JMS branch')
        require_ancestor(baseline, advertised[0])
        require_ancestor(advertised[0], head)
    return source, head


def check_upstream():
    """Optional review for maintainers selecting an upstream patch or merge."""
    if git('rev-parse', '--is-shallow-repository') == 'true':
        raise GitReleaseError('Shallow history cannot establish upstream ancestry; complete the selected lineage first')
    official = 'https://github.com/DonutWare/Fladder.git'
    remotes = git('remote').splitlines()
    matches = [name for name in remotes if git('remote', 'get-url', name).rstrip('/') == official]
    if len(matches) != 1:
        raise GitReleaseError('Expected one verified official upstream remote')
    remote = matches[0]
    policy = json.loads(Path('config/jms_upstream.json').read_text(encoding='utf-8'))
    branch = policy.get('branch')
    if policy.get('repository') != official or branch not in ('refs/heads/main', 'refs/heads/develop'):
        raise GitReleaseError('Invalid reviewed upstream lineage policy')
    advertised = git('ls-remote', remote, branch)
    if not any(line.split()[1] == branch for line in advertised.splitlines()):
        raise GitReleaseError('Reviewed upstream branch is not advertised')
    git('fetch', '--no-tags', remote, branch)
    upstream = git('rev-parse', 'FETCH_HEAD')
    # Missing common ancestry and rewritten histories fail closed. Never auto-merge at publication.
    git('merge-base', 'HEAD', upstream)
    try:
        git('merge-base', '--is-ancestor', upstream, 'HEAD')
    except GitReleaseError:
        raise GitReleaseError('Reviewed upstream branch has unintegrated commits; review separately if desired') from None
    return remote, branch, upstream


def push_release(remote, commit, tag, *, git_options=(), environment=None, dry_run=False,
                 branch_commit=None):
    if 'DonutWare/Fladder' in remote:
        raise GitReleaseError('Official upstream is read-only')
    if not tag.startswith('v') or git('check-ref-format', 'refs/tags/' + tag):
        raise GitReleaseError('Invalid release tag')
    head = committed_source(branch_commit or commit)
    committed_source(commit, allow_ancestor=branch_commit is not None)
    current = refs(remote)
    branch = current.get('refs/heads/jms')
    tagged = current.get('refs/tags/' + tag)
    if tagged not in (None, commit):
        raise GitReleaseError('Immutable release tag points elsewhere')
    if branch:
        git('fetch', '--no-tags', remote, 'refs/heads/jms')
        git('merge-base', '--is-ancestor', branch, head)
    domains = load_policy()
    bases = [branch] if branch else []
    # For a new jms branch only an advertised, locally verified main ancestor is trusted.
    if not branch and current.get('refs/heads/main'):
        git('fetch', '--no-tags', remote, 'refs/heads/main')
        git('merge-base', '--is-ancestor', current['refs/heads/main'], head)
        bases = [current['refs/heads/main']]
    issues = outgoing_findings(head, bases, domains)
    issues.extend(blob_findings(tree_entries(commit), domains))
    if head != commit:
        issues.extend(blob_findings(tree_entries(head), domains))
    if any(problems for _, problems in issues):
        raise GitReleaseError('Privacy rejected outgoing commits or release tree; run the local checker')
    if dry_run or (branch == head and tagged == commit):
        return
    result = subprocess.run(['git', *git_options, 'push', '--atomic', remote,
                             head + ':refs/heads/jms', commit + ':refs/tags/' + tag],
                            env=environment, capture_output=True)
    if result.returncode:
        raise GitReleaseError('Atomic push rejected; no force-push or retag permitted')
    after = refs(remote)
    if after.get('refs/heads/jms') != head or after.get('refs/tags/' + tag) != commit:
        raise GitReleaseError('Remote branch/tag verification failed')


def verify_build_record(record, commit):
    if record.get('sourceCommit') != commit or record.get('workspaceCommit') != commit:
        raise GitReleaseError('Build record was not created at the selected jms commit')
    if record.get('gitSourceVerified') is not True:
        raise GitReleaseError('Build record lacks clean committed-source evidence; do not rebind old APKs')


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    options = parser.add_mutually_exclusive_group(required=True)
    options.add_argument('--verify-commit', help='Verify a committed JMS build source')
    options.add_argument('--check-lineage', action='store_true', help='Check local JMS history, license, feed and player pins')
    options.add_argument('--check-remote', action='store_true', help='Also check the public JMS branch without pushing')
    options.add_argument('--review-fladder', action='store_true', help='Optional source review only, never part of publication')
    arguments = parser.parse_args()
    try:
        if arguments.review_fladder:
            print(*check_upstream())
        else:
            print(*check_jms_lineage(expected=arguments.verify_commit, online=arguments.check_remote))
    except (GitReleaseError, OSError, ValueError) as error:
        parser.error(str(error))
