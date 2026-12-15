"""Run the Windows MPV configure step with offline, synthetic UCRT64 packages."""
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest

import zstandard

ROOT = Path(__file__).resolve().parents[1]
CMAKE = shutil.which('cmake')
if not CMAKE and os.name == 'nt':
    base = Path(os.environ.get('ProgramFiles(x86)', 'C:/Program Files (x86)')) / 'Microsoft Visual Studio'
    CMAKE = next(base.glob('*/*/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe'), None)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def package(directory, name, entries):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode='w') as archive:
        for path, data in entries.items():
            entry = tarfile.TarInfo(path)
            entry.size = len(data)
            archive.addfile(entry, io.BytesIO(data))
    target = directory / f'mingw-w64-ucrt-x86_64-{name}-1.0-1-any.pkg.tar.zst'
    target.write_bytes(zstandard.ZstdCompressor().compress(raw.getvalue()))
    return target


@unittest.skipUnless(CMAKE, 'CMake is required to run the MPV configure step')
class WindowsMpvTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='jms mpv sdk ')
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.sdk = self.root / 'sdk'
        self.materials = self.root / 'pinned materials'
        (self.materials / 'bin').mkdir(parents=True)
        (self.root / 'config').mkdir()
        (self.root / 'scripts').mkdir()
        code = (ROOT / 'scripts/jms_windows_mpv.cmake').read_text(encoding='utf8')
        # Trap network access even if a cache entry is absent in a negative test.
        self.assertEqual(code.count('file(DOWNLOAD'), 1)
        code = code.replace('file(DOWNLOAD', 'message(FATAL_ERROR "Unexpected download")\nfile(DOWNLOAD')
        (self.root / 'scripts/jms_windows_mpv.cmake').write_text(code, encoding='utf8')
        self.driver = self.root / 'configure.cmake'
        self.driver.write_text(
            'cmake_minimum_required(VERSION 3.19)\n'
            'include("scripts/jms_windows_mpv.cmake")\n'
            'jms_prepare_windows_mpv("${CMAKE_BINARY_DIR}/sdk" libraries)\n'
            'file(WRITE "libraries.txt" "${libraries}")\n', encoding='utf8')
        self.headers = ('client.h', 'render.h', 'render_gl.h', 'stream_cb.h')
        self.mpv = package(self.materials, 'mpv', {
            **{f'ucrt64/include/mpv/{h}': h.encode() for h in self.headers},
            'ucrt64/lib/libmpv.dll.a': b'import',
            'ucrt64/bin/libmpv-2.dll': b'mpv',
        })
        self.loader = package(self.materials, 'loader', {'ucrt64/bin/Vulkan-1.dll': b'loader'})
        (self.materials / 'bin/vulkan-1.dll').write_bytes(b'loader')
        self.libraries = [
            {'dll': 'libmpv-2.dll', 'sha256': sha(b'mpv'), 'package': self.mpv.name,
             'packageSha256': sha(self.mpv.read_bytes())},
            {'dll': 'vulkan-1.dll', 'sha256': sha(b'loader'), 'package': self.loader.name,
             'packageSha256': sha(self.loader.read_bytes()), 'packageMember': 'ucrt64/bin/Vulkan-1.dll'},
            {'dll': 'libEGL.dll'},
        ]

    def configure(self, *, dev=False, succeeds=True):
        config = self.root / 'config/jms_windows_native.json'
        config.write_text(json.dumps({'libraries': self.libraries}), encoding='utf8')
        env = os.environ.copy()
        if dev:
            env.pop('JMS_WINDOWS_NATIVE_MATERIALS', None)
        else:
            env['JMS_WINDOWS_NATIVE_MATERIALS'] = str(self.materials)
        result = subprocess.run([CMAKE, '-P', self.driver], cwd=self.root, env=env,
                                capture_output=True, text=True, timeout=45)
        log = result.stdout + result.stderr
        self.assertNotIn('Unexpected download', log)
        self.assertEqual(result.returncode == 0, succeeds, log)
        if succeeds:
            paths = (self.root / 'libraries.txt').read_text(encoding='utf8').split(';')
            self.assertEqual([Path(p).read_bytes() for p in paths], [b'mpv', b'loader'])
            self.assertEqual((self.sdk / 'libmpv.dll.a').read_bytes(), b'import')
            for name in self.headers:
                self.assertEqual((self.sdk / 'include' / name).read_bytes(), name.encode())
        return log

    def test_replaces_old_sdk_and_never_downloads_for_release(self):
        (self.sdk / 'include').mkdir(parents=True)
        (self.sdk / 'include/client.h').write_bytes(b'old')
        (self.sdk / 'libmpv.dll.a').write_bytes(b'old')
        self.configure()
        self.mpv.unlink()
        self.configure(succeeds=False)

    def test_rejects_changed_package_even_if_extracted_sdk_exists(self):
        self.configure()
        self.mpv.write_bytes(b'modified')
        self.assertIn('SHA256 mismatch', self.configure(succeeds=False))

    def test_rejects_changed_runtime_and_missing_mpv_entry(self):
        (self.materials / 'bin/vulkan-1.dll').write_bytes(b'modified')
        self.assertIn('SHA256 mismatch', self.configure(succeeds=False))
        self.libraries = [self.libraries[-1]]
        self.assertIn('Missing libmpv-2.dll', self.configure(succeeds=False))

    def test_development_cache_binds_package_member_and_dll_hash(self):
        cache = self.sdk / 'packages'
        cache.mkdir(parents=True)
        for path in (self.mpv, self.loader):
            shutil.copyfile(path, cache / path.name)
        self.configure(dev=True)
        self.libraries[1]['sha256'] = sha(b'changed')
        self.assertIn('SHA256 mismatch', self.configure(dev=True, succeeds=False))


if __name__ == '__main__':
    unittest.main()
