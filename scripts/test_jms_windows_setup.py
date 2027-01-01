import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SETUP = ROOT / 'windows/windows_setup.iss'


class WindowsSetupTests(unittest.TestCase):
    def test_setup_recognises_the_runner_main_profile(self):
        runner = (ROOT / 'windows/runner/main.cpp').read_text(encoding='utf-8')
        script = SETUP.read_text(encoding='utf-8')
        for constant in ('kMainWindowClassName', 'kJmsMainProfileWindow'):
            value = re.search(rf'{constant}\[\] = L"([^"]+)"', runner)
            self.assertIsNotNone(value)
            self.assertIn(f"'{value[1]}'", script)

    @unittest.skipUnless(sys.platform == 'win32', 'Inno Setup requires Windows')
    def test_compile_setup_with_fixture_without_installing(self):
        compiler = shutil.which('ISCC.exe')
        if not compiler:
            for variable in ('LOCALAPPDATA', 'ProgramFiles(x86)', 'ProgramFiles'):
                base = os.environ.get(variable)
                if not base:
                    continue
                directory = Path(base) / 'Programs' if variable == 'LOCALAPPDATA' else Path(base)
                candidate = directory / 'Inno Setup 6/ISCC.exe'
                if candidate.is_file():
                    compiler = str(candidate)
                    break
        if not compiler:
            self.skipTest('Inno Setup compiler unavailable')
        with tempfile.TemporaryDirectory() as tmp:
            bundle = Path(tmp) / 'fixture'
            bundle.mkdir()
            # ISPP reads a PE version resource. No app or installer is run.
            shutil.copyfile(sys.executable, bundle / 'jms.exe')
            subprocess.run([compiler, '/Q', '/DJMS_VERSION=0.0.0-test',
                            '/DJMS_VERSION_CODE=999', f'/DJMS_BUNDLE={bundle}',
                            f'/O{tmp}', '/Ftest-setup', str(SETUP)], check=True, timeout=90)
            self.assertTrue((Path(tmp) / 'test-setup.exe').is_file())


if __name__ == '__main__':
    unittest.main()
