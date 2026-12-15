"""Finish a signed JMS-Linux release after its public assets have passed download checks.

check validates the public release against the independently verified candidate.
sync also stages, scans, commits, fast-forwards and reads back the selected Pages channel.
verify reads the deployed bytes anonymously. No signing, tag creation or device access.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import configparser
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import urlopen

import jms_flatpak_channel as pages
from jms_flatpak_channel import require


REPO = 'jim608/JMS-Linux'
ORIGIN = f'https://github.com/{REPO}.git'
BASE = 'https://jim608.github.io/JMS-Linux/'
SITE = ('README.md', 'README.en.md', 'docs/index.html')


def fetch(url, limit=1024 * 1024):
    for attempt in range(3):
        try:
            with urlopen(url, timeout=45) as response:
                data = response.read(limit + 1)
                require(response.status == 200 and len(data) <= limit, 'Unexpected response status or size')
                return data
        except (URLError, TimeoutError, ConnectionError) as error:
            if attempt == 2 or isinstance(error, HTTPError) and error.code not in (502, 503, 504):
                raise
            time.sleep(2 ** attempt)


def validate_release(plan, record, release):
    version = plan['versionName']
    tag = plan['releaseTag']
    beta = plan['channel'] == 'beta'
    require(record['repository'] == REPO and record['sourceRepository'] == 'jim608/JMS-Android'
            and record['branch'] == plan['channel'] and int(record['versionCode']) == plan['versionCode']
            and int(record['ciRunId']) == plan['ciRunId'] and record['prerelease'] is beta
            and all(record[k] == plan[k] for k in ('appRef', 'originUrl', 'versionName', 'releaseTag',
                                                    'sourceCommit', 'targetOstreeCommit')),
            'Release record does not identify this channel and source')
    require(release['draft'] is False and release['prerelease'] is beta
            and release['tag_name'] == tag and release['html_url'] == plan['sourceReleaseUrl']
            and re.fullmatch('[0-9a-f]{40}', release['target_commitish']), 'Unexpected public release')
    assets = {a['name']: (a['size'], a['sha256']) for a in record['assets']}
    public = {a['name']: (a['size'], a['digest']) for a in release['assets'] if a['state'] == 'uploaded'}
    require(len(assets) == len(record['assets']) == len(release['assets'])
            and public == {k: (size, 'sha256:' + sha) for k, (size, sha) in assets.items()},
            'Missing or changed public assets')
    receipt = 'SIGNATURE_VERIFICATION' + version.split('.')[-1] + '.json'
    require(record['signedBundle'] == f'JMS-Linux-{version}-x86_64-signed.flatpak'
            and {f'JMS-{version}-source.zip', f'JMS-Linux-{version}-flatpak-native-materials.tar.gz',
             f'JMS-Linux-{version}-flatpak-payload.tar.gz', 'flatpak-native-sources.json',
             record['signedBundle'], 'jms-release.gpg', receipt} <= assets.keys()
            and assets['jms-release.gpg'][1] == plan['publicKey']['sha256']
            and assets[receipt][1] == record['signatureReceiptSha256'], 'Incomplete source or signature assets')
    return receipt, assets


def validate_signature(plan, record, files, receipt, assets, raw):
    require((len(raw), pages.sha(raw)) == assets[receipt], 'Signature receipt digest differs')
    verified = json.loads(raw)
    prefix = 'flatpak/' + pages.CHANNELS[plan['channel']][0] + '/'
    require(all(verified[k] is True for k in ('publicKeySummaryCommitAndStandaloneBundleVerification',
                                               'verifiedInstall', 'verifiedReinstall'))
            and all(verified[k] == plan[k] for k in ('sourceCommit', 'targetOstreeCommit',
                                                     'appRef', 'originUrl', 'ciRunId'))
            and verified['ciArtifactSha256'] == record['ciArtifactSha256']
            and verified['verificationCommit'] == record['verificationCommit']
            and verified['signedBundleSha256'] == assets[record['signedBundle']][1]
            and verified['publicKeySha256'] == plan['publicKey']['sha256']
            and verified['publicKeyFingerprint'] == plan['publicKey']['fingerprint']
            and verified['summarySha256'] == files[prefix + 'summary']['sha256']
            and verified['summarySignatureSha256'] == files[prefix + 'summary.sig']['sha256'],
            'Signature or installation receipt does not cover the candidate')


def validate_upgrade(plan, docs, proof_path):
    channel = plan['channel']
    upgrade = pages.read_json(pages.safe(proof_path.parent / 'upgrade-proof.json'))
    require(upgrade['mode'] == 'release' and upgrade['branch'] == channel
            and upgrade['version'] == plan['versionName'] and upgrade['sourceCommit'] == plan['sourceCommit']
            and upgrade['productionPublicKeyFingerprint'] == plan['publicKey']['fingerprint']
            and upgrade['toCommit'] == plan['targetOstreeCommit']
            and upgrade[channel + 'ProofSha256'] == pages.digest(proof_path)['sha256']
            and all(upgrade[k] is True for k in ('productionSignatureVerified', 'actualFlatpakUpdate',
                                                  'fixtureHashesUnchanged'))
            and upgrade['settingsFixtureCount'] > 0, 'Missing verified upgrade of this inventory')
    other = 'stable' if channel == 'beta' else 'beta'
    protected = docs / pages.CHANNELS[other][2]
    if protected.exists():
        require(upgrade['branchCoexistence'] is True and upgrade['makeCurrentBothBranches'] is True
                and upgrade[other + 'CommitUntouched'] == pages.read_json(protected)['targetOstreeCommit'],
                'Upgrade did not preserve the other channel')


def git(root, *args, data=None):
    return subprocess.run(['git', *args], input=data, cwd=root, check=True,
                          stdout=subprocess.PIPE).stdout.decode('utf-8').strip()


def remote_head(root):
    return git(root, 'ls-remote', 'origin', 'refs/heads/jms').split()[0]


def check_checkout(root, release, name):
    require(git(root, 'branch', '--show-current') == 'jms'
            and git(root, 'remote', 'get-url', 'origin') == ORIGIN
            and git(root, 'remote', 'get-url', '--push', '--all', 'origin') == ORIGIN
            and git(root, 'config', '--get', 'core.hooksPath') == '.githooks'
            and all((root / '.githooks' / h).is_file() for h in ('pre-commit', 'pre-push'))
            and not git(root, 'status', '--porcelain', '--untracked-files=all'), 'Expected clean Linux checkout')
    target = release['target_commitish']
    tag = 'refs/tags/' + release['tag_name']
    require(git(root, 'ls-remote', '--refs', 'origin', tag).split() == [target, tag],
            'Public release tag differs from release commit')
    git(root, 'merge-base', '--is-ancestor', target, 'HEAD')
    require(git(root, 'rev-parse', target + ':' + name) == git(root, 'rev-parse', 'HEAD:' + name),
            'Release record changed after publication')
    head = git(root, 'rev-parse', 'HEAD')
    require(remote_head(root) == head, 'Fast-forward the Linux checkout before syncing')
    return head


def publish(root, head, plan, paths):
    git(root, 'add', '--pathspec-from-file=-', '--pathspec-file-nul', data=b'\0'.join(
        p.encode('utf-8') for p in sorted(paths)))
    staged = set(git(root, 'diff', '--cached', '--name-only').splitlines())
    require(staged <= paths and git(root, 'rev-parse', 'HEAD') == head, 'Unrelated staged changes')
    if not staged:
        require(plan['changedFiles'] == 0, 'No files staged for changed channel')
        return head
    git(root, 'diff', '--cached', '--check', '--', *SITE)
    git(root, 'diff', '--quiet')
    require(not git(root, 'ls-files', '--others', '--exclude-standard'), 'Unexpected untracked files')
    # Raw OSTree files must survive git clean filters unchanged.
    names = sorted(p for p in staged if p.startswith('docs/'))
    if names:
        raw = git(root, 'hash-object', '--no-filters', '--stdin-paths',
                  data='\n'.join(names).encode()).splitlines()
        index = {line.split('\t')[1]: line.split()[1] for line in git(root, 'ls-files', '-s', 'docs').splitlines()}
        require(raw == [index[name] for name in names], 'Git filters changed published bytes')
    python = root / '.jms-tools/python/Scripts/python.exe'
    scanner = [str(python) if python.is_file() else sys.executable, 'scripts/check_jms_git_privacy.py']
    subprocess.run(scanner, cwd=root, check=True)
    tree = git(root, 'write-tree')
    git(root, 'commit', '-m', f"Sync signed JMS {plan['versionName']} Flatpak {plan['channel']} channel")
    commit = git(root, 'rev-parse', 'HEAD')
    require(git(root, 'rev-parse', 'HEAD^') == head and git(root, 'rev-parse', 'HEAD^{tree}') == tree
            and not git(root, 'status', '--porcelain'), 'Committed tree differs from reviewed changes')
    subprocess.run([*scanner, '--tree', commit], cwd=root, check=True)
    require(remote_head(root) == head, 'Remote changed before push')
    git(root, 'push', 'origin', commit + ':refs/heads/jms')
    require(remote_head(root) == commit, 'Published branch readback differs')
    return commit


def verify_live(docs, plan, files):
    checks = dict(files)
    checks['index.html'] = pages.digest(docs / 'index.html')
    for channel, (folder, descriptor, publication, _) in pages.CHANNELS.items():
        if not (docs / publication).exists():
            continue
        prefix = 'flatpak/' + folder + '/'
        for path in (descriptor, publication, prefix + 'summary', prefix + 'summary.sig',
                     prefix + 'refs/heads/app/com.jim608.jms/x86_64/' + channel):
            checks[path] = pages.digest(docs / path)

    def check(item):
        name, expected = item
        data = fetch(BASE + quote(name) + '?jms=' + plan['targetOstreeCommit'][:16], expected['size'])
        require(len(data) == expected['size'] and pages.sha(data) == expected['sha256'],
                'Live Pages digest mismatch for ' + name)
        return len(data)

    with ThreadPoolExecutor(max_workers=5) as pool:
        return {'verifiedFiles': len(checks), 'verifiedBytes': sum(pool.map(check, checks.items()))}


def wait_for_pages(docs, plan):
    marker = pages.CHANNELS[plan['channel']][2]
    expected = (docs / marker).read_bytes()
    for attempt in range(30):
        try:
            if fetch(BASE + marker + '?sync=' + str(time.time_ns())) == expected:
                return
        except HTTPError as error:
            if error.code != 404:
                raise
        time.sleep(10)
    raise ValueError('Pages is not serving the new channel yet. Retry verify without another push.')


def run(action, channel, candidate, checkout, site=None):
    root = pages.safe(checkout).resolve()
    docs = root / 'docs'
    proof_path = pages.safe(candidate.parent / f'{channel}-origin-proof.json')
    proof = pages.read_json(proof_path)
    plan = pages.run('readback' if action == 'verify' else 'check', channel, candidate, docs)
    files = proof['files']
    require(pages.inventory_hash(files) == plan['candidateSha256'], 'Inventory changed')
    validate_upgrade(plan, docs, proof_path)
    name = f"releases/{plan['versionName']}.json"
    record = pages.read_json(pages.safe(root / name))
    release = json.loads(fetch(f"https://api.github.com/repos/{REPO}/releases/tags/{plan['releaseTag']}"))
    receipt, assets = validate_release(plan, record, release)
    raw = fetch(f"https://github.com/{REPO}/releases/download/{plan['releaseTag']}/{receipt}")
    validate_signature(plan, record, files, receipt, assets, raw)
    head = check_checkout(root, release, name)
    require(git(root, 'hash-object', '--', name) == git(root, 'rev-parse', 'HEAD:' + name),
            'Release checkout does not contain the published record')
    result = {k: plan[k] for k in ('channel', 'versionName', 'sourceCommit', 'targetOstreeCommit',
                                   'candidateSha256', 'candidateFiles', 'changedFiles')}
    if action == 'sync':
        paths = {'docs/' + f for f in (*files, pages.CHANNELS[channel][2])}
        require(pages.run('stage', channel, candidate, docs) == {**plan, 'action': 'stage'},
                'Staged inventory differs')
        if site:
            for path in SITE:
                shutil.copyfile(pages.safe(site / path), pages.safe(root / path))
            paths.update(SITE)
        pages.run('readback', channel, candidate, docs)
        head = publish(root, head, plan, paths)
        print('Published branch ' + head + '. Waiting for Pages.', file=sys.stderr, flush=True)
        wait_for_pages(docs, plan)
    if action in ('sync', 'verify'):
        result.update(verify_live(docs, plan, files))
    return dict(result, action=action, pagesCommit=head)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('check', 'sync', 'verify'))
    parser.add_argument('--channel', choices=pages.CHANNELS, required=True)
    parser.add_argument('--candidate', type=Path, required=True)
    parser.add_argument('--checkout', type=Path, required=True)
    parser.add_argument('--site', type=Path, help='Also include the three reviewed landing page and README files')
    try:
        print(json.dumps(run(**vars(parser.parse_args())), indent=2))
    except (OSError, TypeError, KeyError, ValueError, configparser.Error, subprocess.CalledProcessError) as error:
        sys.exit(f'Flatpak release sync failed: {error}')
