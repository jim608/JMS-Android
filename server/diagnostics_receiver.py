"""Write-only receiver for consented, bounded JMS diagnostic events."""
import json
import math
import os
from pathlib import Path
import re
import sqlite3
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

API_PATH = '/api/jms/diagnostics/v1'
PLATFORMS = {'android', 'windows', 'linux', 'web', 'ios', 'macos'}
LEGACY = {'runtime_error': {'flutter_framework', 'unhandled_async'},
          'performance': {'slow_frames'}}
CATEGORIES = {**LEGACY, 'performance': {'slow_frames', 'frame_sample', 'transition'},
              'playback': {'buffering', 'dropped_frames', 'playback_error'},
              'syncplay': {'sync_drift', 'sync_reconnect', 'sync_error'}}
CONTEXT = {
    'device': {'phone', 'tablet', 'tv', 'desktop', 'handheld', 'web', 'unknown'},
    'page': {'home', 'library', 'search', 'details', 'player', 'settings', 'syncplay', 'remote', 'login', 'other'},
    'action': {'none', 'navigate', 'back', 'play', 'pause', 'seek', 'subtitle', 'audio',
               'join', 'leave', 'reconnect', 'correct', 'load', 'remote'},
}
ERROR_CODES = {'timeout', 'network', 'format', 'state', 'argument', 'range', 'type',
               'platform', 'assertion', 'other'}
PLAYBACK = {
    'method': {'direct', 'remux', 'transcode', 'unknown'},
    'decoder': {'hardware', 'software', 'unknown'},
    'subtitle': {'off', 'ass', 'srt', 'other', 'unknown'},
}
MAX_BODY = 4096


def _choice(value, options):
    if not isinstance(value, str) or value not in options:
        raise ValueError('category')


def _integer(value, minimum, maximum):
    if type(value) is not int or not minimum <= value <= maximum:
        raise ValueError('metrics')


def _validate_metrics(category, metrics, schema):
    if not isinstance(metrics, dict):
        raise ValueError('metrics')
    if category in {'slow_frames', 'frame_sample'}:
        fields = {'frameCount', 'slowFrameCount', 'worstFrameMs', 'totalDurationMs'}
        if category == 'frame_sample' or (schema == 2 and 'fps' in metrics):
            _integer(metrics.get('fps'), 1, 240)
            fields.add('fps')
        if fields != metrics.keys():
            raise ValueError('metrics')
        _integer(metrics['frameCount'], 1, 100000)
        _integer(metrics['slowFrameCount'], 0 if category == 'frame_sample' else 1, metrics['frameCount'])
        for name in ('worstFrameMs', 'totalDurationMs'):
            duration = metrics[name]
            if type(duration) not in (int, float) or not 0 <= duration <= 600000 or not math.isfinite(duration):
                raise ValueError('metrics')
    elif category in CATEGORIES['playback']:
        if not PLAYBACK.keys() <= metrics.keys() <= PLAYBACK.keys() | {'bufferMs', 'droppedFrames'}:
            raise ValueError('metrics')
        for name, options in PLAYBACK.items():
            _choice(metrics[name], options)
        if 'bufferMs' in metrics:
            _integer(metrics['bufferMs'], 0, 600000)
        if category == 'dropped_frames' or 'droppedFrames' in metrics:
            _integer(metrics.get('droppedFrames'), int(category == 'dropped_frames'), 1000000)
    elif category == 'transition' and metrics.keys() == {'durationMs'}:
        _integer(metrics['durationMs'], 0, 60000)
    elif category == 'sync_drift' and metrics.keys() == {'offsetMs'}:
        _integer(metrics['offsetMs'], -600000, 600000)
    elif category in {'sync_reconnect', 'sync_error'} and metrics.keys() == {'result'}:
        _choice(metrics['result'], {'attempt', 'success', 'failure'})
    else:
        raise ValueError('metrics')


def validate_event(value):
    if not isinstance(value, dict) or type(value.get('schemaVersion')) is not int:
        raise ValueError('schema')
    schema = value['schemaVersion']
    if schema not in (1, 2):
        raise ValueError('schema')
    required = {'schemaVersion', 'event', 'platform', 'version', 'buildId', 'category'}
    if schema == 2:
        required.update(CONTEXT)
        if value.get('event') == 'runtime_error':
            required.add('errorCode')
    if value.get('event') != 'runtime_error':
        required.add('metrics')
    if not required <= value.keys() <= required | {'sourceCommit'}:
        raise ValueError('schema')
    categories = LEGACY if schema == 1 else CATEGORIES
    _choice(value['event'], categories)
    _choice(value['platform'], PLATFORMS)
    _choice(value['category'], categories[value['event']])
    if schema == 2:
        for name, options in CONTEXT.items():
            _choice(value[name], options)
        if value['event'] == 'runtime_error':
            _choice(value['errorCode'], ERROR_CODES)
    if not isinstance(value['version'], str) or not re.fullmatch(r'\d+\.\d+\.\d+-jms\.\d+', value['version']):
        raise ValueError('version')
    suffix = r'(?:-(?:android|windows|linux|web))?-[a-f0-9]{12,64}'
    if value['platform'] == 'linux':
        suffix = rf'(?:{suffix}|-flatpak-[a-f0-9]{{12}})'
    if not isinstance(value['buildId'], str) or not re.fullmatch(
            r'JMS-' + re.escape(value['version']) + suffix, value['buildId']):
        raise ValueError('build')
    if 'sourceCommit' in value and (not isinstance(value['sourceCommit'], str) or
                                 not re.fullmatch('[a-f0-9]{40}', value['sourceCommit'])):
        raise ValueError('source')
    if 'metrics' in value:
        _validate_metrics(value['category'], value['metrics'], schema)
    # Copy only the validated object; headers, remote addresses and logs are not stored.
    # The only nested field is a flat map of validated scalar metrics.
    result = value.copy()
    if 'metrics' in result:
        result['metrics'] = result['metrics'].copy()
    return result


def _unique_fields(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError('duplicate field')
    return result


def parse_event(raw):
    return validate_event(json.loads(raw, object_pairs_hook=_unique_fields))


class EventStore:
    def __init__(self, path, clock=time.time, max_rows=20000):
        self.clock, self.max_rows = clock, max_rows
        self.lock = threading.Lock()
        self.connection = sqlite3.connect(path, check_same_thread=False)
        self.connection.execute('CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY, received INTEGER NOT NULL, payload TEXT NOT NULL)')
        self.connection.execute('CREATE INDEX IF NOT EXISTS expiry ON events(received)')
        self.connection.commit()

    def add(self, event):
        payload = json.dumps(event, separators=(',', ':'), allow_nan=False)
        with self.lock, self.connection:
            now = int(self.clock())
            self.connection.execute('DELETE FROM events WHERE received < ?', (now - 7 * 86400,))
            self.connection.execute('INSERT INTO events(received,payload) VALUES (?,?)', (now, payload))
            # SQLite can count on the small expiry index. Never walk the last
            # 20,000 payloads to find the oldest row on every insert.
            excess = self.connection.execute('SELECT count(*) FROM events').fetchone()[0] - self.max_rows
            if excess > 0:
                self.connection.execute('DELETE FROM events WHERE id IN (SELECT id FROM events ORDER BY id LIMIT ?)',
                                        (excess,))

    def healthy(self):
        # Check the actual table without exposing rows or generating test data.
        if not self.lock.acquire(timeout=1):
            return False
        try:
            self.connection.execute('SELECT 1 FROM events LIMIT 1').fetchone()
            return True
        except sqlite3.Error:
            return False
        finally:
            self.lock.release()

    def close(self):
        self.connection.close()


class Receiver(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, store, clock=time.monotonic, limit=120):
        self.store, self.clock, self.limit = store, clock, limit
        self.rate_lock = threading.Lock()
        self.window, self.count = clock(), 0
        self.slots = threading.BoundedSemaphore(16)
        super().__init__(address, Handler)

    def process_request(self, request, address):
        if not self.slots.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, address)
        except BaseException:
            self.slots.release()
            raise

    def process_request_thread(self, request, address):
        try:
            super().process_request_thread(request, address)
        finally:
            self.slots.release()

    def handle_error(self, request, address):
        # Do not print requests or arbitrary exception details.
        pass

    def accept_event(self):
        with self.rate_lock:
            now = self.clock()
            if now - self.window >= 60:
                self.window, self.count = now, 0
            self.count += 1
            return self.count <= self.limit


class Handler(BaseHTTPRequestHandler):
    server_version = 'JMS'
    sys_version = ''

    def setup(self):
        super().setup()
        self.connection.settimeout(3)

    def log_message(self, *_):
        pass

    def reply(self, status):
        self.send_response(status)
        self.send_header('Content-Length', '0')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Connection', 'close')
        self.end_headers()
        self.close_connection = True

    def do_GET(self):
        if self.path != '/healthz':
            self.reply(404)
            return
        self.reply(204 if self.server.store.healthy() else 503)

    def do_POST(self):
        if self.path != API_PATH:
            self.reply(404)
            return
        if not self.server.accept_event():
            self.reply(429)
            return
        length_headers = self.headers.get_all('Content-Length', [])
        if len(length_headers) != 1 or self.headers.get('Transfer-Encoding'):
            self.reply(400)
            return
        if self.headers.get('Content-Type', '').split(';')[0].strip().lower() != 'application/json':
            self.reply(415)
            return
        try:
            length = int(length_headers[0])
            if not 0 < length <= MAX_BODY:
                self.reply(413)
                return
            raw = self.rfile.read(length)
            if len(raw) != length:
                raise ValueError('incomplete')
            event = parse_event(raw)
        except (ValueError, TypeError, KeyError, UnicodeError, TimeoutError, RecursionError):
            self.reply(400)
            return
        try:
            self.server.store.add(event)
        except sqlite3.Error:
            self.reply(503)
            return
        self.reply(202)


def main():
    directory = Path(os.environ.get('JMS_DIAGNOSTICS_DATA', '/data'))
    directory.mkdir(parents=True, exist_ok=True)
    store = EventStore(directory / 'diagnostics.sqlite3')
    server = Receiver(('0.0.0.0', int(os.environ.get('PORT', '8080'))), store)
    try:
        server.serve_forever()
    finally:
        server.server_close()
        store.close()


if __name__ == '__main__':
    main()
