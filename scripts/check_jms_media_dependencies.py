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
FILES = ('pubspec.lock', 'config/jms_native_materials.json', 'config/jms_windows_native.json',
         'scripts/jms_windows_mpv.cmake')
MEDIA_KIT = 'https://github.com/DonutWare/media-kit.git'
PIP = 'https://github.com/DonutWare/pip.git'
# Paths are relative to each upstream commit. The app uses only the vendored
# copies. No Git repository or pub cache is needed to verify the snapshots.
SOURCES = {
    MEDIA_KIT: {
        'commit': 'cb56b5a6149f1e51086eba473c7e48041c54ab12',
        'packages': {
            'media_kit': 'media_kit',
            'media_kit_libs_video': 'libs/universal/media_kit_libs_video',
            'media_kit_libs_android_video': 'libs/android/media_kit_libs_android_video',
            'media_kit_libs_ios_video': 'libs/ios/media_kit_libs_ios_video',
            'media_kit_libs_macos_video': 'libs/macos/media_kit_libs_macos_video',
            'media_kit_libs_windows_video': 'libs/windows/media_kit_libs_windows_video',
            'media_kit_libs_linux': 'libs/linux/media_kit_libs_linux',
        },
    },
    PIP: {
        'commit': '3eaa141d09dbd7fca995bf6c535c055aa173dba8',
        'packages': {'pip': '.'},
    },
}
VENDORED = tuple(name for source in SOURCES.values() for name in source['packages'])
TREES = ('vendor/media_kit_video', 'third_party/fvp', 'third_party/background_downloader',
         'third_party/screen_brightness_windows', *(f'vendor/{name}' for name in VENDORED))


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

    # The reviewed overrides and lock must both select these relative paths.
    # Pub emits quoted or plain YAML scalars depending on the installed SDK.
    lock = files['pubspec.lock'].decode()
    if re.search(r'''^\s*source:\s*["']?git\b|^\s*resolved-ref:''', lock, re.M):
        raise ValueError('Git packages are not allowed in the JMS lockfile')
    for name in (*VENDORED, 'media_kit_video'):
        path = f'vendor/{name}'
        expected = f'  {name}:\n    path: {path}\n'.encode()
        if blocks[0].count(expected) != 1:
            raise ValueError(f'Expected dependency_overrides to select {path}')
        entries = re.findall(rf'^  {name}:\n(.*?)(?=^  \S|^\S|\Z)', lock, re.M | re.S)
        if (len(entries) != 1 or not re.search(
                rf'^      path: ("?){path}\1\n      relative: true\n    source: path$', entries[0], re.M)):
            raise ValueError(f'Expected pubspec.lock to select {path}')
        if not _read(root / path / 'LICENSE').strip():
            raise ValueError(f'Expected a licence for {path}')

    policy = json.loads(_read(root / POLICY))
    if policy != {'vendoredGit': SOURCES, 'sha256': hashes}:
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
