"""Check or stage one archived, independently verified Flatpak origin in a local Pages checkout.

No network, signing, GPG verification, installation, git operations or deployment. Supply
the trusted inventory from the separate signing/installation gate, outside the candidate.
Commit the complete resulting tree together, only after readback and privacy checks.
"""
import argparse
import base64
import configparser
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import sys
import tempfile


DEFAULT_CONFIG = Path(__file__).resolve().parents[1] / 'flatpak' / 'jms-origin.json'
CHANNELS = {'stable': ('repo', 'JMS.flatpakref', 'publication.json', 'jms'),
            'beta': ('beta', 'JMS-beta.flatpakref', 'publication-beta.json', 'jms-beta')}
OBJECT = re.compile(r'objects/([a-f0-9]{2})/([a-f0-9]{62})\.(filez|commit|commitmeta|dirtree|dirmeta)')
VERSION = re.compile(r'(\d+)\.(\d+)\.(\d+)-jms\.(\d+)')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_json(path):
    def unique(items):
        obj = dict(items)
        require(len(items) == len(obj), 'Duplicate JSON property')
        return obj

    return json.loads(path.read_text(encoding='utf-8-sig'), object_pairs_hook=unique)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def inventory_hash(files):
    return sha(json.dumps(files, sort_keys=True, separators=(',', ':')).encode())


def digest(path):
    with path.open('rb') as stream:
        h = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
        return {'size': stream.tell(), 'sha256': h.hexdigest()}


def safe(path):
    info = path.lstat()
    require(not stat.S_ISLNK(info.st_mode)
            and not getattr(info, 'st_file_attributes', 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
            and (stat.S_ISDIR(info.st_mode) or stat.S_ISREG(info.st_mode)), 'Unsafe file or directory')
    return path


def walk(root):
    for child in safe(root).iterdir():
        if safe(child).is_dir():
            yield from walk(child)
        else:
            yield child


def layout(config, channel):
    directory, descriptor, publication, remote = CHANNELS[channel]
    prefix = 'flatpak/' + directory + '/'
    url = 'https://jim608.github.io/JMS-Linux/' + prefix
    entry = config['channels'][channel]
    require(entry['branch'] == channel and entry['repositoryUrl'] == url
            and entry['originName'] == remote and entry['flatpakref'] == descriptor,
            'Mismatched channel configuration')
    return prefix, descriptor, publication, url


def identity(config, channel):
    _, _, _, url = layout(config, channel)
    return {'schemaVersion': 1, 'originUrl': url,
            'appRef': f"app/{config['appId']}/{config['arch']}/{channel}",
            'publicKey': {'fingerprint': config['publicKeyFingerprint'], 'sha256': config['publicKeySha256']}}


def verify_descriptor(path, config, channel):
    parser = configparser.ConfigParser(interpolation=None, delimiters=('=',))
    parser.optionxform = str
    parser.read_string(path.read_text(encoding='utf-8'))
    require(parser.sections() == ['Flatpak Ref'] and not parser.defaults(), 'Unexpected flatpakref sections')
    fields = dict(parser['Flatpak Ref'])
    key = base64.b64decode(fields.pop('GPGKey', ''), validate=True)
    require(key and sha(key) == config['publicKeySha256'], 'Unexpected flatpakref public key')
    entry = config['channels'][channel]
    require(fields == {'Name': config['appId'], 'Branch': channel, 'IsRuntime': 'false',
                       'Title': 'JMS Beta' if channel == 'beta' else 'JMS',
                       'SuggestRemoteName': entry['originName'], 'Url': entry['repositoryUrl'],
                       'RuntimeRepo': config['runtimeRepositoryUrl']}, 'Unexpected flatpakref properties')


def verify_metadata(record, config, channel):
    require(all(record.get(k) == v for k, v in identity(config, channel).items()), 'Wrong channel or signing key')
    require(re.fullmatch('[a-f0-9]{40}', record['sourceCommit'])
            and re.fullmatch('[a-f0-9]{64}', record['targetOstreeCommit'])
            and type(record['versionCode']) is int and record['versionCode'] > 0
            and VERSION.fullmatch(record['versionName']), 'Invalid version or commit')


def inspect(root, config, channel, record, candidate=False):
    prefix, descriptor, _, _ = layout(config, channel)
    verify_metadata(record, config, channel)
    repo = safe(safe(root / 'flatpak') / CHANNELS[channel][0])
    refs = [record['appRef'], 'appstream/x86_64', 'appstream2/x86_64']
    required = {'config', 'summary', 'summary.sig'} | {'refs/heads/' + ref for ref in refs}
    files = {}
    paths = walk(root) if candidate else [safe(root / descriptor), *walk(repo)]
    types = set()
    for path in paths:
        name = path.relative_to(root).as_posix()
        obj = None
        if name != descriptor:
            sub = name.removeprefix(prefix)
            require(name.startswith(prefix), 'Foreign candidate path')
            obj = OBJECT.fullmatch(sub)
            legacy = (not candidate and channel == 'stable' and
                      (sub.startswith('ci-fixtures/') or sub == 'jms-release.gpg'
                       or re.fullmatch(r'JMS-Linux-0\.11\.1-jms\.5[01]-x86_64-signed\.flatpak', sub)))
            require(obj or sub in required or legacy, 'Unexpected origin file')
        files[name] = digest(path)
        if obj:
            types.add(obj[3])
            if obj[3] in ('commit', 'dirmeta', 'dirtree'):
                require(files[name]['sha256'] == obj[1] + obj[2], 'OSTree object digest mismatch')
    require(descriptor in files and all(prefix + k in files for k in required)
            and {'filez', 'dirtree', 'dirmeta'} <= types, 'Incomplete origin')
    verify_descriptor(root / descriptor, config, channel)
    require((repo / 'config').read_text(encoding='utf-8').strip().splitlines()
            == ['[core]', 'repo_version=1', 'mode=archive-z2'], 'Unexpected OSTree config')
    summary = (repo / 'summary').read_bytes()
    app = record['appRef'].encode()
    require(set(re.findall(rb'(?:app|runtime)/[a-zA-Z0-9._-]+/[\w-]+/[\w.-]+', summary)) == {app},
            'Wrong app branch in summary')
    require(b'ostree.gpgsigs\0' in (repo / 'summary.sig').read_bytes(), 'Missing summary signature marker')
    for ref in refs:
        commit = (repo / 'refs/heads' / ref).read_text(encoding='ascii').strip()
        # The summary's a(s(taya{sv})) entries pair a NUL-terminated ref with an
        # 8-byte-aligned size, then the SHA-256 bytes. Reject swapped ref targets.
        name = ref.encode() + b'\0'
        index = summary.find(name)
        offset = ((index + len(name) + 7) & ~7) + 8
        require(re.fullmatch('[0-9a-f]{64}', commit) and index >= 0
                and summary[offset:offset + 32] == bytes.fromhex(commit), 'Ref differs from summary')
        obj = repo / 'objects' / commit[:2] / commit[2:]
        require(obj.with_suffix('.commit').is_file() and
                b'ostree.gpgsigs\0' in obj.with_suffix('.commitmeta').read_bytes(), 'Missing signed commit marker')
        if ref == record['appRef']:
            data = obj.with_suffix('.commit').read_bytes()
            require(record['targetOstreeCommit'] == commit
                    and re.search(rb'ostree\.ref-binding\0{1,8}' + re.escape(app) + rb'\0', data),
                    'Target commit or branch mismatch')
    return files


def published(docs, config, channel):
    prefix, descriptor, publication, _ = layout(config, channel)
    if not any(os.path.lexists(docs / name) for name in (prefix, descriptor, publication)):
        return None, {}
    record = read_json(safe(docs / publication))
    files = inspect(docs, config, channel, record)
    if 'repositorySha256' in record or channel != 'stable':
        require(record.get('repositorySha256') == inventory_hash(files), 'Published repository drift')
    return record, files


def stage(docs, candidate, files, publication, metadata):
    # Copy and verify all new bytes outside /docs first. Keep historical objects for
    # clients with cached summaries. Replace complete files, then switch public pointers.
    with tempfile.TemporaryDirectory(dir=docs.parent, prefix='.jms-pages-') as tmp:
        temp = Path(tmp)
        for name, expected in files.items():
            target = temp / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(candidate / name, target)
            require(digest(target) == expected, 'Candidate changed during staging')
        (temp / publication).write_bytes((json.dumps(metadata, indent=2) + '\n').encode())
        order = sorted(files, key=lambda n: (n.endswith('.flatpakref'), n.endswith('/summary'),
                                             n.endswith('/summary.sig'), '/refs/' in n, '/objects/' not in n))
        replaced = []
        try:
            for name in order + [publication]:
                dest = docs / name
                dest.parent.mkdir(parents=True, exist_ok=True)
                previous = None
                if dest.exists():
                    previous = temp / 'previous' / name
                    previous.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(dest, previous)
                os.replace(temp / name, dest)
                replaced.append((dest, previous))
        except BaseException:
            for dest, previous in reversed(replaced):
                if previous is None:
                    dest.unlink()
                else:
                    os.replace(previous, dest)
            raise


def run(action, channel, candidate, docs, proof=None, config=DEFAULT_CONFIG):
    require(action in ('check', 'stage', 'readback'), 'Unknown action')
    docs, candidate = safe(docs).resolve(), safe(candidate).resolve()
    require(not docs.is_relative_to(candidate) and not candidate.is_relative_to(docs)
            and safe(docs / '.nojekyll').is_file(), 'Expected separate candidate and Pages docs')
    if os.path.lexists(docs / 'flatpak'):
        safe(docs / 'flatpak')
    config = read_json(config)
    require((config['appId'], config['arch']) == ('com.jim608.jms', 'x86_64'), 'Unexpected product')
    proof = read_json(safe(proof or candidate.parent / f'{channel}-origin-proof.json'))
    require(proof['channel'] == channel and type(proof['ciRunId']) is int and proof['ciRunId'] > 0,
            'Invalid channel proof')
    files = inspect(candidate, config, channel, proof, candidate=True)
    require(files == proof['files'], 'Archived inventory mismatch')
    prefix, _, publication, _ = layout(config, channel)
    other = 'stable' if channel == 'beta' else 'beta'
    protected = published(docs, config, other)
    require(channel != 'beta' or protected[0] is not None, 'Missing stable baseline')
    current, existing = published(docs, config, channel)
    tag = 'v' + proof['versionName']
    metadata = {**identity(config, channel), 'channel': channel,
                **{k: proof[k] for k in ('versionCode', 'versionName', 'sourceCommit', 'targetOstreeCommit', 'ciRunId')},
                'releaseTag': tag, 'sourceReleaseUrl': 'https://github.com/jim608/JMS-Linux/releases/tag/' + tag,
                'candidateSha256': inventory_hash(files), 'repositorySha256': inventory_hash({**existing, **files})}
    changed = {k: v for k, v in files.items() if existing.get(k) != v}
    require(not any(k.startswith(prefix + 'objects/') and k in existing for k in changed),
            'Refusing to replace an existing OSTree object')
    if current and current != metadata:
        require(current['versionCode'] < proof['versionCode']
                and tuple(map(int, VERSION.fullmatch(current['versionName']).groups()))
                < tuple(map(int, VERSION.fullmatch(proof['versionName']).groups()))
                and current['targetOstreeCommit'] != proof['targetOstreeCommit'],
                'Refusing downgrade or conflicting release')
    if action == 'stage' and current != metadata:
        stage(docs, candidate, changed, publication, metadata)
        require(protected == published(docs, config, other), 'Other channel changed')
    if action != 'check':
        require(published(docs, config, channel) == (metadata, {**existing, **files}), 'Pages readback differs')
    return {'action': action, 'scope': 'local files only; GPG and installation require independent validation',
            'candidateFiles': len(files), 'changedFiles': len(changed) + int(metadata != current), **metadata}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('check', 'stage', 'readback'), nargs='?', default='check')
    parser.add_argument('--channel', choices=CHANNELS, required=True)
    parser.add_argument('--candidate', type=Path, required=True)
    parser.add_argument('--docs', type=Path, required=True)
    parser.add_argument('--proof', type=Path)
    parser.add_argument('--config', type=Path, default=DEFAULT_CONFIG)
    try:
        print(json.dumps(run(**vars(parser.parse_args())), indent=2))
    except (OSError, TypeError, KeyError, ValueError, configparser.Error) as error:
        print(f'Flatpak Pages check failed: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
