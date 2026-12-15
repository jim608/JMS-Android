"""Check JMS media source inputs offline, before pub get --enforce-lockfile.

The lock and native materials are release inputs, not evidence of the binaries
installed on a device. Keep the APK, desktop and source-archive checks enabled.
When intentionally updating these inputs, review the sources, licences and
patches first. Update the reviewed hashes in the same change.
"""

import hashlib
import json
from pathlib import Path
import re
import sys


POLICY = 'config/jms_media_dependencies.json'
FILES = ('pubspec.lock', 'config/jms_native_materials.json', 'config/jms_windows_native.json')
TREES = ('vendor/media_kit_video', 'third_party/fvp', 'third_party/background_downloader',
         'third_party/screen_brightness_windows')


def _read(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError('Missing or linked media dependency input')
    data = path.read_bytes()
    return data if b'\0' in data else data.replace(b'\r\n', b'\n')


def _tree_hash(directory):
    """Hash sorted UTF-8 paths plus file digests, independent of Git checkout EOL."""
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError('Missing or linked media dependency directory')
    digest = hashlib.sha256()
    for path in sorted(directory.rglob('*'), key=lambda p: p.relative_to(directory).as_posix()):
        if path.is_symlink():
            raise ValueError('Linked file in media dependency directory')
        if not path.is_dir():
            digest.update(path.relative_to(directory).as_posix().encode() + b'\0')
            digest.update(hashlib.sha256(_read(path)).digest())
    return digest.hexdigest()


def _verify(root):
    if (root / 'pubspec_overrides.yaml').exists():
        raise ValueError('Local pubspec overrides are not allowed in JMS release builds')

    # Pin the exact override block without constraining the JMS app version.
    manifest = _read(root / 'pubspec.yaml')
    blocks = re.findall(rb'^dependency_overrides:\n(.*?)(?=^dev_dependencies:)', manifest, re.M | re.S)
    if len(blocks) != 1 or manifest.count(b'dependency_overrides:') != 1:
        raise ValueError('Missing or ambiguous dependency overrides')
    hashes = {'dependency_overrides': hashlib.sha256(blocks[0]).hexdigest()}
    files = {name: _read(root / name) for name in FILES}
    hashes.update({name: hashlib.sha256(data).hexdigest() for name, data in files.items()})
    hashes.update({name: _tree_hash(root / name) for name in TREES})

    # Record resolved revisions, never the moving HEAD/main labels. The full
    # lock digest above covers paths, versions, hosted archives and SDK bounds.
    lock = files['pubspec.lock'].decode()
    pins = re.findall(r'^      resolved-ref: "?([0-9a-f]{40})"?\n      url: "([^"]+)"\n    source: git$', lock, re.M)
    revisions = {url: commit for commit, url in pins}
    if (not pins or len(pins) != lock.count('    source: git\n') or
            any(revisions[url] != commit for commit, url in pins)):
        raise ValueError('Unrecognized or inconsistent Git package revisions')

    policy = json.loads(_read(root / POLICY))
    if policy != {'resolvedGit': revisions, 'sha256': hashes}:
        changes = [name for name, digest in hashes.items()
                   if policy.get('sha256', {}).get(name) != digest]
        raise ValueError('JMS media inputs differ from review: ' + (', '.join(changes) or POLICY))


def verify_media_dependencies(root: Path) -> None:
    """Raise ValueError on drift. Do not expose local paths or manifest values."""
    try:
        _verify(root)
    except (OSError, UnicodeError, json.JSONDecodeError, AttributeError):
        raise ValueError('Cannot read JMS media dependency inputs') from None


if __name__ == '__main__':
    try:
        verify_media_dependencies(Path(__file__).resolve().parents[1])
    except ValueError as error:
        sys.exit(str(error))
    print('JMS media dependency inputs match review.')
