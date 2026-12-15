"""Offline regression tests for reviewed JMS playback source inputs."""

import json
from pathlib import Path
import re
import shutil
import tempfile
import unittest

from check_jms_media_dependencies import FILES, POLICY, TREES, verify_media_dependencies


class MediaDependencyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temporary = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temporary.cleanup)
        cls.root = Path(temporary.name)
        source = Path(__file__).resolve().parents[1]
        for name in (*FILES, POLICY, 'pubspec.yaml'):
            path = cls.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source / name, path)
        for name in TREES:
            shutil.copytree(source / name, cls.root / name)

    def change(self, name, transform):
        path = self.root / name
        original = path.read_bytes()
        changed = transform(original)
        self.assertNotEqual(original, changed)
        self.addCleanup(path.write_bytes, original)
        path.write_bytes(changed)

    def test_version_change_and_crlf_are_portable(self):
        self.change('pubspec.yaml', lambda data: re.sub(rb'(?m)^version: .*$', b'version: 1.0.0', data))
        path = self.root / 'pubspec.lock'
        original = path.read_bytes()
        self.addCleanup(path.write_bytes, original)
        for newline in [b'\n', b'\r\n']:
            path.write_bytes(original.replace(b'\r\n', b'\n').replace(b'\n', newline))
            verify_media_dependencies(self.root)

    def test_git_package_cannot_return(self):
        self.change('pubspec.lock', lambda data: data.replace(b'source: path', b'source: git', 1))
        with self.assertRaisesRegex(ValueError, 'Git packages'):
            verify_media_dependencies(self.root)

    def test_redirected_media_package_in_lock_is_rejected(self):
        self.change('pubspec.lock', lambda data: data.replace(
            b'vendor/media_kit_libs_linux', b'outside/media_kit_libs_linux'))
        with self.assertRaisesRegex(ValueError, 'pubspec.lock.*vendor/media_kit_libs_linux'):
            verify_media_dependencies(self.root)

    def test_changed_provenance_is_rejected(self):
        self.change(POLICY, lambda data: re.sub(
            rb'"commit": "[a-f0-9]{40}"', b'"commit": "' + b'0' * 40 + b'"', data, count=1))
        with self.assertRaisesRegex(ValueError, 'jms_media_dependencies'):
            verify_media_dependencies(self.root)

    def test_runtime_assets_and_licences_are_reviewed(self):
        for path in ('vendor/media_kit/assets/web/hls1.4.10.js', 'vendor/pip/LICENSE',
                     'vendor/media_kit_libs_android_video/android/build.gradle'):
            with self.subTest(path=path):
                current = self.root / path
                original = current.read_bytes()
                try:
                    current.write_bytes(original + b'\n')
                    with self.assertRaisesRegex(ValueError, '/'.join(path.split('/')[:2])):
                        verify_media_dependencies(self.root)
                finally:
                    current.write_bytes(original)

    def test_redirected_override_is_rejected_without_echoing_it(self):
        self.change('pubspec.yaml', lambda data: data.replace(
            b'vendor/pip', b'unknown.invalid/pip'))
        with self.assertRaisesRegex(ValueError, 'dependency_overrides') as error:
            verify_media_dependencies(self.root)
        self.assertNotIn('unknown.invalid', str(error.exception))

    def test_local_override_cannot_shadow_reviewed_inputs(self):
        path = self.root / 'pubspec_overrides.yaml'
        path.write_text('dependency_overrides: {}\n', encoding='utf-8')
        self.addCleanup(path.unlink)
        with self.assertRaisesRegex(ValueError, 'Local pubspec'):
            verify_media_dependencies(self.root)

    def test_web_build_includes_local_dependencies(self):
        source = Path(__file__).resolve().parents[1]
        ignore = (source / 'Dockerfile.web.dockerignore').read_text(encoding='utf-8').splitlines()
        for directory in TREES:
            with self.subTest(directory=directory):
                self.assertIn(f'!{directory}/', ignore)
                self.assertIn(f'!{directory}/**', ignore)
        self.assertNotIn('!vendor/**', ignore)

    def test_flatpak_uses_the_reviewed_linux_plugin_in_the_app_source(self):
        source = Path(__file__).resolve().parents[1]
        review = json.loads((source / 'scripts/jms_flatpak_app_sources.json').read_bytes())
        policy = json.loads((source / POLICY).read_bytes())
        self.assertEqual(review['inputs']['pubspec.lock'], policy['sha256']['pubspec.lock'])
        self.assertEqual(review['binaries']['libmedia_kit_libs_linux_plugin.so'],
                         ['corresponding-application-source-zip:vendor/media_kit_libs_linux'])
        self.assertNotIn('media_kit_libs_linux', [entry['module'] for entry in review['archives']])

    def test_windows_build_helper_is_reviewed(self):
        self.change('scripts/jms_windows_mpv.cmake', lambda data: data + b'\n')
        with self.assertRaisesRegex(ValueError, 'jms_windows_mpv'):
            verify_media_dependencies(self.root)

    def test_native_materials_are_reviewed(self):
        self.change('config/jms_windows_native.json', lambda data: data + b'\n')
        with self.assertRaisesRegex(ValueError, 'jms_windows_native'):
            verify_media_dependencies(self.root)

    def test_vendored_code_is_reviewed(self):
        self.change('vendor/media_kit_video/lib/media_kit_video.dart', lambda data: data + b'\n')
        with self.assertRaisesRegex(ValueError, 'vendor/media_kit_video'):
            verify_media_dependencies(self.root)

    def test_extra_source_is_rejected(self):
        path = self.root / 'third_party/fvp/new.dart'
        path.touch()
        self.addCleanup(path.unlink)
        with self.assertRaisesRegex(ValueError, 'third_party/fvp'):
            verify_media_dependencies(self.root)

    def test_lock_cannot_change_even_with_same_vendor_paths(self):
        self.change('pubspec.lock', lambda data: data.replace(b'pub.dev', b'unknown.invalid', 1))
        with self.assertRaisesRegex(ValueError, 'pubspec.lock'):
            verify_media_dependencies(self.root)

    def test_invalid_policy_fails_closed(self):
        self.change(POLICY, lambda _: b'{}')
        with self.assertRaises(ValueError):
            verify_media_dependencies(self.root)


if __name__ == '__main__':
    unittest.main()
