"""Export a private, offline JMS diagnostics snapshot. No network or write access to the database."""
import argparse
from contextlib import closing
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import secrets
import sqlite3
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'server'))
from diagnostics_receiver import MAX_BODY, parse_event
sys.path.pop(0)

DAY = 86400


def aggregate(rows, now):
    """Only closed categories, bounded measurements and 24-hour buckets leave this function."""
    groups = {}
    ignored = 0
    for received, payload in rows:
        if type(received) is not int or not now - 7 * DAY < received <= now:
            continue
        try:
            if not isinstance(payload, str) or len(payload) > MAX_BODY:
                raise ValueError('size')
            event = parse_event(payload)
            if not re.fullmatch(r'[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}-jms\.[0-9]{1,9}', event['version']):
                raise ValueError('version')
        except (ValueError, TypeError, RecursionError):
            ignored += 1
            continue
        metrics = event.get('metrics', {})
        labels = {
            'day': (now - received) // DAY,
            'version': event['version'], 'platform': event['platform'],
            'device': event.get('device'), 'page': event.get('page'), 'action': event.get('action'),
            'category': event['category'], 'code': event.get('errorCode'),
            'method': metrics.get('method'), 'decoder': metrics.get('decoder'),
            'subtitle': metrics.get('subtitle'), 'result': metrics.get('result'),
        }
        # Keep no exact event timestamps, build fingerprints, source hashes or raw JSON.
        key = tuple(labels.values())
        if key not in groups:
            groups[key] = {k: v for k, v in labels.items() if v is not None}
        row = groups[key]
        row['count'] = row.get('count', 0) + 1
        for field in ('frameCount', 'slowFrameCount', 'durationMs', 'fps'):
            if field in metrics:
                row[field] = row.get(field, 0) + metrics[field]
        if 'fps' in metrics:
            row['fpsSamples'] = row.get('fpsSamples', 0) + 1
        for field in ('worstFrameMs', 'durationMs', 'droppedFrames', 'offsetMs'):
            if field in metrics:
                row['max_' + field] = max(row.get('max_' + field, 0), abs(metrics[field]))
        if 'bufferMs' in metrics:
            row['minBufferMs'] = min(row.get('minBufferMs', 600000), metrics['bufferMs'])
    return {
        'asOf': datetime.fromtimestamp(now, timezone.utc).isoformat(timespec='minutes'),
        'ignored': ignored,
        'groups': list(groups.values()),
    }


def read_snapshot(database, now):
    # A missing input must not create a fresh SQLite database. Keep the read lock short.
    uri = database.resolve(strict=True).as_uri() + '?mode=ro'
    with closing(sqlite3.connect(uri, uri=True, timeout=2)) as connection:
        connection.execute('PRAGMA query_only=ON')
        rows = connection.execute(
            'SELECT received, CASE WHEN length(payload)<=? THEN payload END FROM events '
            'WHERE received>? AND received<=? ORDER BY received DESC LIMIT 20000',
            (MAX_BODY, now - 7 * DAY, now),
        ).fetchall()
    return aggregate(rows, now)


def render(snapshot):
    template = Path(__file__).with_suffix('.html').read_text(encoding='utf-8')
    data = json.dumps(snapshot, allow_nan=False, separators=(',', ':')).replace('<', r'\u003c')
    return template.replace('JMS_NONCE', secrets.token_hex(16)).replace('/*JMS_AGGREGATES*/', data)


def export(database, output, now):
    if output.suffix.lower() != '.html':
        raise ValueError('Expected an HTML output path')
    snapshot = read_snapshot(database, now)
    body = render(snapshot)
    # No in-place replacements, even when a destination is accidentally the database.
    with open(output, 'x', encoding='utf-8', opener=lambda path, flags: os.open(path, flags, 0o600)) as stream:
        stream.write(body)
    return sum(row['count'] for row in snapshot['groups'])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--database', type=Path, required=True, help='Local JMS diagnostics.sqlite3')
    parser.add_argument('--output', type=Path, required=True, help='New private .html file')
    try:
        args = parser.parse_args()
        count = export(args.database, args.output, int(time.time()))
    except FileExistsError:
        parser.error('Output already exists. Choose a new filename.')
    except (sqlite3.Error, OSError, ValueError):
        parser.error('Could not read diagnostics or write the new .html file. Check local paths and permissions.')
    print(f'JMS diagnostics snapshot exported ({count} reports in the last 7 days).')


if __name__ == '__main__':
    main()
