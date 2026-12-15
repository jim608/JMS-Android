"""Offline regression tests for reviewed JMS playback source inputs."""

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

    def test_inconsistent_platform_revision_is_rejected(self):
        self.change('pubspec.lock', lambda data: re.sub(
            rb'resolved-ref: [a-f0-9]{40}', b'resolved-ref: ' + b'0' * 40, data, count=1))
        with self.assertRaisesRegex(ValueError, 'Git package revisions'):
            verify_media_dependencies(self.root)

    def test_redirected_override_is_rejected_without_echoing_it(self):
        self.change('pubspec.yaml', lambda data: data.replace(
            b'github.com/DonutWare/pip.git', b'unknown.invalid/pip.git'))
        with self.assertRaisesRegex(ValueError, 'dependency_overrides') as error:
            verify_media_dependencies(self.root)
        self.assertNotIn('unknown.invalid', str(error.exception))

    def test_local_override_cannot_shadow_reviewed_inputs(self):
        path = self.root / 'pubspec_overrides.yaml'
        path.write_text('dependency_overrides: {}\n', encoding='utf-8')
        self.addCleanup(path.unlink)
        with self.assertRaisesRegex(ValueError, 'Local pubspec'):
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

    def test_lock_cannot_change_even_with_same_git_revisions(self):
        self.change('pubspec.lock', lambda data: data.replace(b'pub.dev', b'unknown.invalid', 1))
        with self.assertRaisesRegex(ValueError, 'pubspec.lock'):
            verify_media_dependencies(self.root)

    def test_invalid_policy_fails_closed(self):
        self.change(POLICY, lambda _: b'{}')
        with self.assertRaises(ValueError):
            verify_media_dependencies(self.root)


if __name__ == '__main__':
    unittest.main()
