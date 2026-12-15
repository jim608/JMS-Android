"""Android namespace and upgrade checks that run without a device."""
from pathlib import Path
import re
import unittest
from xml.etree import ElementTree


ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'android/app'
MAIN = APP / 'src/main'
KOTLIN = MAIN / 'kotlin/com/jim608/jms'
OLD = 'nl.jknaapen.fladder'
ANDROID = '{http://schemas.android.com/apk/res/android}'


class AndroidNamespaceTest(unittest.TestCase):
    def setUp(self):
        self.manifest = ElementTree.parse(MAIN / 'AndroidManifest.xml').getroot()
        self.app = self.manifest.find('application')

    def test_application_and_update_identities_survive_the_move(self):
        gradle = (APP / 'build.gradle').read_text(encoding='utf-8')
        for setting in ('namespace', 'applicationId'):
            self.assertRegex(gradle, rf'(?m)^\s*{setting}\s*=\s*"com\.jim608\.jms"')
        self.assertIn('applicationIdSuffix ".dev"', gradle)
        self.assertEqual(self.manifest.get('package'), 'com.jim608.jms')
        providers = {p.get(ANDROID + 'authorities') for p in self.app.findall('provider')}
        for name in ('update_provider', 'wallpaper_provider'):
            self.assertIn('${applicationId}.' + name, providers)
        worker = (KOTLIN / 'updates/AndroidUpdateWorker.kt').read_text(encoding='utf-8')
        self.assertIn('UNIQUE_WORK = "jms-verified-apk-update"', worker)
        self.assertIn('TAG_PREFIX = "jms-transfer:"', worker)
        self.assertIn('CHANNEL = "jms-apk-download"', worker)
        self.assertRegex(worker, r'@(?:androidx\.annotation\.)?Keep\s+open class AndroidUpdateWorker')
        shim = MAIN / 'kotlin/nl/jknaapen/fladder/updates/LegacyUpdateWorker.kt'
        self.assertRegex(shim.read_text(encoding='utf-8'), r'@Keep\s+class AndroidUpdateWorker')

    def test_explicit_intents_without_duplicate_launchers(self):
        children = list(self.app)
        for name in ('MainActivity', 'VideoPlayerActivity'):
            activity = self.app.find(f"activity[@{ANDROID}name='.{name}']")
            alias = self.app.find(f"activity-alias[@{ANDROID}name='{OLD}.{name}']")
            self.assertIsNotNone(activity)
            self.assertIsNotNone(alias)
            self.assertLess(children.index(activity), children.index(alias))
            self.assertEqual(alias.get(ANDROID + 'targetActivity'), '.' + name)
            self.assertEqual(alias.get(ANDROID + 'exported'), 'true')
            self.assertFalse(alias.findall('intent-filter'))
            self.assertTrue((KOTLIN / f'{name}.kt').is_file())
        for category in ('LAUNCHER', 'LEANBACK_LAUNCHER'):
            launches = [c.get(ANDROID + 'name') for c in children
                        for a in c.findall('intent-filter/category')
                        if a.get(ANDROID + 'name') == 'android.intent.category.' + category]
            self.assertEqual(launches, ['.MainActivity'])
        schemes = [d.get(ANDROID + 'scheme') for d in self.app.findall('activity/intent-filter/data')]
        self.assertIn('jms', schemes)

    def test_pigeon_outputs_match_configuration_and_existing_wire_names(self):
        targets = set()
        for source in (ROOT / 'pigeons').glob('*.dart'):
            config = source.read_text(encoding='utf-8')
            kotlin = re.search(r"kotlinOut:\s*'([^']+)'", config)
            if not kotlin:
                continue
            with self.subTest(source=source.name):
                path = ROOT / kotlin[1]
                self.assertTrue(path.is_relative_to(KOTLIN))
                targets.add(path)
                dart = ROOT / re.search(r"dartOut:\s*'([^']+)'", config)[1]
                wire = re.search(r"dartPackageName:\s*'([^']+)'", config)[1]
                self.assertTrue(wire.startswith('nl_jknaapen_fladder.'))
                names = []
                for file in (path, dart):
                    text = file.read_text(encoding='utf-8')
                    names.append(set(re.findall(r'dev\.flutter\.pigeon\.' + re.escape(wire) + r'\.[\w.]+', text)))
                self.assertTrue(names[0])
                self.assertEqual(*names)
        self.assertEqual(targets, set(KOTLIN.rglob('*.g.kt')))
        self.assertIn(KOTLIN / 'api/LocalNetworkPermissionPigeon.g.kt', targets)


if __name__ == '__main__':
    unittest.main()
