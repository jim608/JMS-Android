"""Guard JMS CI boundaries without contacting GitHub or creating releases."""

import json
from pathlib import Path
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[1]
GITHUB = ROOT / '.github'
TV = (ROOT / 'config/jms_android_tv_updates.json').is_file()
UPDATES = ROOT / 'config' / ('jms_android_tv_updates.json' if TV else 'jms_updates.json')


def load(path):
    # BaseLoader keeps the Actions event key "on" as a string.
    return yaml.load(path.read_text(encoding='utf-8'), Loader=yaml.BaseLoader)


def workflow(name):
    return load(GITHUB / 'workflows' / name)


def commands(job):
    return '\n'.join(step.get('run', '') for step in job['steps'])


class JmsCiTest(unittest.TestCase):
    def test_ci_never_publishes_or_selects_an_upstream_branch(self):
        for file in (GITHUB / 'workflows').glob('*.y*ml'):
            with self.subTest(file=file.name):
                flow = load(file)
                self.assertLessEqual(set(flow['on']), {'push', 'pull_request', 'workflow_dispatch'})
                for event in ('push', 'pull_request'):
                    if event in flow['on']:
                        self.assertEqual(flow['on'][event]['branches'], ['jms'])
                        self.assertNotIn('tags', flow['on'][event])
                for job in flow['jobs'].values():
                    permissions = job.get('permissions', flow.get('permissions'))
                    self.assertIsInstance(permissions, dict)
                    self.assertEqual(set(permissions.values()), {'read'})
                    self.assertNotRegex(commands(job), r'\bgit (?:push|tag)\b|\bgh release (?:create|upload|edit|delete)\b')
                self.assertNotRegex(file.read_text(encoding='utf-8'), r'(?i)donutware|fladder_bot|JMS_RELEASES_ENABLED')

    def test_checks_guard_pins_and_user_flows(self):
        flow = workflow('checks.yaml')
        self.assertIn('push', flow['on'])
        self.assertIn('pull_request', flow['on'])
        script = commands(flow['jobs']['linting'])
        pins = 'python3 scripts/check_jms_media_dependencies.py'
        locked = 'flutter pub get --enforce-lockfile'
        self.assertLess(script.index(pins), script.index(locked))
        self.assertGreater(script.rindex(pins), script.index(locked))
        for name in ('jms_entry_login', 'jms_seerr_ui', 'rewatch', 'jms_guide', 'jms_project_links',
                     'tv_seerr_restore' if TV else 'jms_seerr_restore'):
            test = f'test/{name}_test.dart'
            self.assertTrue((ROOT / test).is_file())
            self.assertIn(test, script)

    def test_preflight_verifies_the_current_repository_without_writes(self):
        flow = workflow('prepare-release.yml')
        self.assertEqual(set(flow['on']), {'workflow_dispatch'})
        job = flow['jobs']['verify']
        source = json.loads(UPDATES.read_text(encoding='utf-8'))
        self.assertIn("github.ref == 'refs/heads/jms'", job['if'])
        self.assertIn("github.repository == '{owner}/{repo}'".format(**source), job['if'])
        checkout = job['steps'][0]['with']
        self.assertEqual(checkout['fetch-depth'], '0')
        self.assertEqual(checkout['persist-credentials'], 'false')
        self.assertNotIn('ref', checkout)
        script = commands(job)
        for expected in ('git rev-parse HEAD', '$GITHUB_SHA', 'jms_git_release.py --check-lineage',
                         'check_jms_brand.py', 'pubspec.yaml', 'jms_release_notes.py --version', '--require-english'):
            self.assertIn(expected, script)

    def test_compile_is_unsigned_and_candidates_are_explicit(self):
        flow = workflow('build.yml')
        self.assertEqual(set(flow['on']), {'pull_request', 'workflow_dispatch'})
        job = flow['jobs']['jms-compile']
        script = commands(job)
        self.assertIn('.fvmrc', script)
        self.assertIn('flutter pub get --enforce-lockfile', script)
        self.assertIn('--no-pub', script)
        self.assertTrue(any(step.get('env', {}).get('JMS_UNSIGNED_CANDIDATE') == 'true'
                            for step in job['steps'] if 'flutter build apk' in step.get('run', '')))
        self.assertNotIn('secrets.', str(flow))
        if TV:
            self.assertIn('--flavor television', script)
            self.assertIn('JMS_ANDROID_TV=true', script)
            self.assertIn('android-arm,android-arm64', script)
            self.assertEqual(set(flow['jobs']), {'jms-compile'})
        else:
            self.assertIn('--flavor production', script)
            dispatch = flow['on']['workflow_dispatch']['inputs']['build_type']
            self.assertEqual(dispatch['default'], 'jms-compile')
            for name in ('jms-candidates', 'jms-validate-linux'):
                self.assertIn(name, dispatch['options'])
                guard = flow['jobs'][name]['if']
                self.assertIn("github.repository == 'jim608/JMS-Android'", guard)
                self.assertIn("github.ref == 'refs/heads/jms'", guard)
                self.assertIn("github.event_name == 'workflow_dispatch'", guard)
                self.assertIn(f"inputs.build_type == '{name}'", guard)
            self.assertIn('git merge-base --is-ancestor', commands(flow['jobs']['jms-candidates']))

    def test_issue_forms_remain_in_the_current_repository(self):
        forms = GITHUB / 'ISSUE_TEMPLATE'
        self.assertNotIn('contact_links', load(forms / 'config.yml'))
        for name in ('bug-report.yml', 'feature-request.yml'):
            form = load(forms / name)
            self.assertIn('JMS', form['name'])
            self.assertTrue(any(item.get('validations', {}).get('required') == 'true' for item in form['body']))


if __name__ == '__main__':
    unittest.main()
