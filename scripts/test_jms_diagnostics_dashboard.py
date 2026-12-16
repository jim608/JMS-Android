from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest

import jms_diagnostics_dashboard as dashboard

DAY = dashboard.DAY
NOW = 1700000000


def sample(event, category, **metrics):
    payload = dict(schemaVersion=2, version='0.12.1-jms.76',
                   buildId='JMS-0.12.1-jms.76-0123456789ab', sourceCommit='a' * 40,
                   platform='android', device='tv', page='player', action='play',
                   event=event, category=category, metrics=metrics)
    return json.dumps(payload)


class DashboardTests(unittest.TestCase):
    def test_buckets_and_privacy_projection(self):
        legacy = json.dumps(dict(schemaVersion=1, event='runtime_error', platform='web',
                                 version='0.12.1-jms.74', category='flutter_framework',
                                 buildId='JMS-0.12.1-jms.74-web-0123456789ab'))
        current = sample('playback', 'buffering', method='direct', decoder='unknown', subtitle='off')
        rows = [(NOW, current), (NOW - 12, current),
                (NOW - DAY, current), (NOW - 7 * DAY + 1, legacy),
                (NOW - 7 * DAY, current), (NOW + 1, current)]
        result = dashboard.aggregate(rows, NOW)
        self.assertEqual([(r['day'], r['count']) for r in result['groups']], [(0, 2), (1, 1), (6, 1)])
        self.assertNotIn('page', result['groups'][2])
        html = dashboard.render(result)
        for forbidden in ('sourceCommit', 'buildId', '0123456789ab', 'a' * 40, str(NOW), '/*JMS_AGGREGATES*/'):
            self.assertNotIn(forbidden, html)
        self.assertIn('"subtitle":"off"', html)
        self.assertIn("default-src 'none'", html)
        self.assertIn("script-src 'nonce-", html)
        self.assertNotIn("JMS_NONCE", html)
        self.assertNotIn("script-src 'unsafe-inline'", html)
        self.assertIn('"category":"flutter_framework"', html)

    def test_untrusted_database_rows_never_render(self):
        forged = sample('syncplay', 'sync_error', result='</script><script>private_marker</script>')
        malformed = [
            None, b'bad', '[', '[]', '{"account":"private_marker"}', '[' * 1500, forged,
            sample('performance', 'transition', title='private_marker', durationMs=30),
            sample('playback', 'buffering', method='unknown', decoder='software', subtitle='off', token='private_marker'),
            sample('syncplay', 'sync_error', result='failure').replace('"page":', '"page":"private_marker","page":'),
        ]
        data = dashboard.aggregate([(NOW, payload) for payload in malformed], NOW)
        self.assertEqual(data['ignored'], len(malformed))
        self.assertEqual(data['groups'], [])
        self.assertNotIn('private_marker', dashboard.render(data))
        # Escaping at the HTML boundary is independent of the schema validator.
        embedded = dashboard.render(dict(data, example='</script>'))
        self.assertIn(r'\u003c/script>', embedded)

    def test_distinct_signals_and_correct_units(self):
        signals = [
            sample('syncplay', 'sync_reconnect', result='attempt'),
            sample('syncplay', 'sync_reconnect', result='failure'),
            sample('syncplay', 'sync_reconnect', result='success'),
            sample('syncplay', 'sync_drift', offsetMs=-410),
            sample('syncplay', 'sync_drift', offsetMs=159),
            sample('performance', 'transition', durationMs=150),
            sample('performance', 'transition', durationMs=300),
            sample('performance', 'frame_sample', fps=60, frameCount=10, slowFrameCount=0,
                   worstFrameMs=16, totalDurationMs=167),
            sample('performance', 'slow_frames', frameCount=10, slowFrameCount=2,
                   worstFrameMs=90.25, totalDurationMs=310),
            sample('playback', 'dropped_frames', method='remux', decoder='hardware', subtitle='ass',
                   bufferMs=220, droppedFrames=7),
            sample('playback', 'dropped_frames', method='remux', decoder='hardware', subtitle='ass',
                   bufferMs=0, droppedFrames=5),
            sample('playback', 'dropped_frames', method='remux', decoder='hardware', subtitle='srt',
                   droppedFrames=19),
        ]
        data = dashboard.aggregate([(NOW, signal) for signal in signals], NOW)
        self.assertEqual(data['ignored'], 0)
        self.assertEqual(len(data['groups']), 9)
        attempt, failure, success, drift, transition, baseline, slow, ass, srt = data['groups']
        self.assertEqual((attempt['result'], failure['result'], success['result']), ('attempt', 'failure', 'success'))
        self.assertEqual(drift['max_offsetMs'], 410)
        self.assertEqual(transition['durationMs'] / transition['count'], 225)
        self.assertEqual(transition['max_durationMs'], 300)
        self.assertEqual(baseline['fpsSamples'], 1)
        self.assertNotIn('fpsSamples', slow)
        self.assertEqual(ass['max_droppedFrames'], 7)
        self.assertEqual(ass['minBufferMs'], 0)
        self.assertEqual(srt['max_droppedFrames'], 19)
        self.assertNotIn('minBufferMs', srt)

    def test_read_only_database_exclusive_output_and_no_created_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            database = Path(tmp) / 'diagnostics #1.sqlite3'
            report = Path(tmp) / 'report.html'
            with self.assertRaises(FileNotFoundError):
                dashboard.export(database, report, NOW)
            self.assertFalse(database.exists())
            self.assertFalse(report.exists())
            with closing(sqlite3.connect(database)) as db:
                db.execute('CREATE TABLE events(received INTEGER, payload TEXT)')
                db.execute('INSERT INTO events VALUES (?,?)',
                           (NOW, sample('syncplay', 'sync_drift', offsetMs=42)))
                db.commit()
            digest = hashlib.sha256(database.read_bytes()).digest()
            self.assertEqual(dashboard.export(database, report, NOW), 1)
            self.assertIn('"max_offsetMs":42', report.read_text(encoding='utf-8'))
            with self.assertRaises(FileExistsError):
                dashboard.export(database, report, NOW)
            with self.assertRaises(ValueError):
                dashboard.export(database, database, NOW)
            self.assertEqual(hashlib.sha256(database.read_bytes()).digest(), digest)
            self.assertEqual(sorted(Path(tmp).iterdir()), [database, report])
