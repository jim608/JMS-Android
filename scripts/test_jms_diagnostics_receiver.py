import http.client
import importlib.util
import json
from pathlib import Path
import tempfile
import threading
import unittest

spec = importlib.util.spec_from_file_location('diagnostics_receiver', Path(__file__).resolve().parents[1] / 'server/diagnostics_receiver.py')
receiver = importlib.util.module_from_spec(spec)
spec.loader.exec_module(receiver)


def event():
    return dict(schemaVersion=1, event='runtime_error', platform='android',
                version='0.11.1-jms.25', buildId='JMS-0.11.1-jms.25-0123456789ab',
                category='flutter_framework')


def detailed(kind='runtime_error', category='unhandled_async', **fields):
    data = dict(event(), schemaVersion=2, device='tv', page='player',
                action='seek', event=kind, category=category)
    if kind == 'runtime_error':
        data.update(errorCode='timeout')
    data.update(fields)
    return data


class DetailedEventTests(unittest.TestCase):
    def test_activity_sample_requires_fps_and_is_distinct_from_slow_frames(self):
        frames = dict(frameCount=60, slowFrameCount=0, worstFrameMs=17, totalDurationMs=1000)
        sample = detailed('performance', 'frame_sample', metrics=frames)
        with self.assertRaises(ValueError):
            receiver.validate_event(sample)
        frames['fps'] = 60
        self.assertEqual(receiver.validate_event(sample), sample)
        with self.assertRaises(ValueError):
            receiver.validate_event(dict(sample, category='slow_frames'))
        with self.assertRaises(ValueError):
            receiver.validate_event(dict(event(), event='performance', category='frame_sample', metrics=frames))

    def test_supported_categories(self):
        examples = [
            detailed(), detailed(category='flutter_framework', errorCode='assertion'),
            detailed('performance', 'slow_frames', metrics=dict(frameCount=600, slowFrameCount=25,
                     worstFrameMs=67.5, totalDurationMs=10000, fps=60)),
            detailed('performance', 'transition', metrics=dict(durationMs=60000)),
            detailed('syncplay', 'sync_drift', metrics=dict(offsetMs=-600000)),
            detailed('syncplay', 'sync_reconnect', metrics=dict(result='attempt')),
            detailed('syncplay', 'sync_error', metrics=dict(result='failure')),
            detailed('playback', 'dropped_frames', metrics=dict(
                method='transcode', decoder='hardware', subtitle='ass', droppedFrames=1000000)),
            detailed('playback', 'buffering', metrics=dict(
                method='direct', decoder='unknown', subtitle='off', bufferMs=0)),
            detailed('playback', 'playback_error', metrics=dict(
                method='remux', decoder='software', subtitle='other')),
        ]
        for value in examples:
            with self.subTest(value=value):
                self.assertEqual(receiver.validate_event(value), value)
                for key in ('device', 'page', 'action', 'metrics' if 'metrics' in value else 'errorCode'):
                    without = value.copy()
                    del without[key]
                    with self.assertRaises(ValueError):
                        receiver.validate_event(without)
                with self.assertRaises(ValueError):
                    receiver.validate_event(dict(value, schemaVersion=1))

    def test_rejects_unlisted_fields_and_wrong_types(self):
        for key in ('page', 'errorCode', 'action', 'device', 'account', 'event', 'platform',
                    'category', 'stack', 'url', 'metrics', 'room', 'exception', 'title'):
            for value in (None, 'synthetic-private.invalid', [], True):
                with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                    receiver.validate_event(detailed(**{key: value}))
        with self.assertRaises(ValueError):
            receiver.validate_event(dict(event(), schemaVersion=2))
        with self.assertRaises(ValueError):
            receiver.validate_event(dict(event(), page='player'))
        with self.assertRaises(ValueError):
            receiver.validate_event(dict(event(), category='playback_error'))
        with self.assertRaises(ValueError):
            receiver.validate_event(detailed('performance', 'transition', errorCode='type', metrics={'durationMs': 0}))
        with self.assertRaises(ValueError):
            receiver.validate_event(detailed('playback', 'sync_error', metrics={'result': 'success'}))

    def test_metrics_boundaries(self):
        playback = dict(method='direct', decoder='software', subtitle='srt')
        frames = dict(frameCount=10, slowFrameCount=2, worstFrameMs=60, totalDurationMs=120)
        self.assertTrue(receiver.validate_event(detailed('performance', 'slow_frames', metrics=frames)))
        for kind, category, metrics, invalid in [
            ('playback', 'buffering', playback, [
                ('method', 'raw'), ('decoder', 'synthetic name'), ('subtitle', 'English'),
                ('bufferMs', -1), ('bufferMs', 600001), ('bufferMs', None),
                ('droppedFrames', True), ('droppedFrames', 1000001), ('codec', 'unknown')]),
            ('playback', 'dropped_frames', playback, [('droppedFrames', 0), ('droppedFrames', 1.5)]),
            ('performance', 'slow_frames', frames, [
                ('fps', 0), ('fps', 241), ('fps', True), ('worstFrameMs', 10 ** 500),
                ('durationMs', 3), ('totalDurationMs', float('inf'))]),
            ('performance', 'transition', {}, [('durationMs', 60001), ('durationMs', False), ('durationMs', -1)]),
            ('syncplay', 'sync_drift', {}, [('offsetMs', -600001), ('offsetMs', 600001), ('offsetMs', 50.0)]),
            ('syncplay', 'sync_reconnect', {}, [('result', 'private'), ('result', ['attempt'])]),
            ('syncplay', 'sync_error', dict(result='failure'), [('room', '123456')]),
        ]:
            for key, value in invalid:
                with self.subTest(category=category, key=key), self.assertRaises(ValueError):
                    receiver.validate_event(detailed(kind, category, metrics=dict(metrics, **{key: value})))
        with self.assertRaises(ValueError):
            receiver.validate_event(detailed('playback', 'dropped_frames', metrics=playback))


class ReceiverTests(unittest.TestCase):
    def test_flatpak_identity_is_scoped_to_linux_and_a_short_revision(self):
        identity = 'JMS-0.11.1-jms.25-flatpak-1234567890ab'
        for base in (event(), detailed(device='desktop')):
            linux = dict(base, platform='linux', buildId=identity)
            self.assertEqual(receiver.validate_event(linux), linux)
            for invalid in (dict(linux, platform='android'), dict(linux, buildId=identity + '0'),
                            dict(linux, buildId=identity[:-1] + 'Z'), dict(linux, version='0.11.1-jms.24')):
                with self.assertRaises(ValueError):
                    receiver.validate_event(invalid)

    def test_only_bounded_known_fields(self):
        self.assertEqual(receiver.validate_event(event()), event())
        for name in ('message', 'stack', 'cookie', 'token', 'url', 'account'):
            with self.assertRaises(ValueError):
                receiver.validate_event(dict(event(), **{name: 'synthetic-private.invalid'}))
        for name, value in [('buildId', 'private'), ('platform', 'unknown'), ('sourceCommit', 'invalid'), ('schemaVersion', True)]:
            with self.assertRaises(ValueError):
                receiver.validate_event(dict(event(), **{name: value}))
        performance = dict(event(), event='performance', category='slow_frames', metrics=dict(
            frameCount=600, slowFrameCount=40, worstFrameMs=70.5, totalDurationMs=10000))
        receiver.validate_event(performance)
        for name, value in [('frameCount', True), ('worstFrameMs', float('nan')), ('slowFrameCount', 601), ('totalDurationMs', -1)]:
            with self.assertRaises(ValueError):
                receiver.validate_event(dict(performance, metrics=dict(performance['metrics'], **{name: value})))

    def test_http_receives_without_credentials_and_has_no_read_api(self):
        with tempfile.TemporaryDirectory() as directory:
            store = receiver.EventStore(Path(directory) / 'events.db')
            server = receiver.Receiver(('127.0.0.1', 0), store, limit=6)
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                def request(method, path, value=None, headers=None):
                    connection = http.client.HTTPConnection(*server.server_address, timeout=3)
                    body = value if isinstance(value, bytes) else json.dumps(value) if value is not None else None
                    connection.request(method, path, body, headers or {'Content-Type': 'application/json'})
                    response = connection.getresponse()
                    status = response.status
                    response.read()
                    connection.close()
                    return status
                self.assertEqual(request('GET', '/healthz'), 204)
                self.assertEqual(request('GET', '/dashboard'), 404)
                self.assertEqual(request('POST', receiver.API_PATH, event()), 202)
                self.assertEqual(request('POST', receiver.API_PATH, detailed()), 202)
                duplicate = b'{"page":"synthetic-secret",' + json.dumps(detailed()).encode()[1:]
                self.assertEqual(request('POST', receiver.API_PATH, duplicate), 400)
                self.assertEqual(request('POST', receiver.API_PATH, b'[' * 1200 + b']' * 1200), 400)
                self.assertEqual(request('POST', receiver.API_PATH, dict(event(), token='synthetic-secret')), 400)
                self.assertEqual(request('POST', receiver.API_PATH, event(), {'Content-Type': 'text/plain'}), 415)
                self.assertEqual(request('POST', receiver.API_PATH, event()), 429)
                self.assertEqual(request('GET', receiver.API_PATH), 404)
                rows = store.connection.execute('SELECT payload FROM events ORDER BY id').fetchall()
                self.assertEqual([json.loads(row[0]) for row in rows], [event(), detailed()])
                store.connection.execute('DROP TABLE events')
                self.assertEqual(request('GET', '/healthz'), 503)
                self.assertEqual(request('GET', '/dashboard'), 404)
            finally:
                server.shutdown()
                server.server_close()
                thread.join()
                store.close()

    def test_retention_across_restart_with_gaps(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'events.db'
            store = receiver.EventStore(path)
            try:
                for _ in range(5):
                    store.add(event())
                with store.connection:
                    store.connection.execute('DELETE FROM events WHERE id IN (1, 3)')
            finally:
                store.close()
            store = receiver.EventStore(path, max_rows=2)
            try:
                self.assertTrue(store.healthy())
                store.add(detailed())
                self.assertEqual(store.connection.execute('SELECT id FROM events ORDER BY id').fetchall(), [(5,), (6,)])
            finally:
                store.close()

    def test_storage_retention_and_row_limit(self):
        with tempfile.TemporaryDirectory() as directory:
            now = [1000000]
            store = receiver.EventStore(Path(directory) / 'events.db', clock=lambda: now[0], max_rows=2)
            try:
                for _ in range(4):
                    store.add(event())
                self.assertEqual(store.connection.execute('SELECT COUNT(*) FROM events').fetchone()[0], 2)
                now[0] += 8 * 86400
                store.add(event())
                self.assertEqual(store.connection.execute('SELECT COUNT(*) FROM events').fetchone()[0], 1)
            finally:
                store.close()
