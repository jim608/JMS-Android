import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/services/scene_store.dart';
import 'package:jms/services/continuity_store.dart';

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  test(
    'bookmarks isolate accounts, servers and items and use media time',
    () async {
      final store = SceneStore(prefs, 's', 'u', 'x');
      expect(await store.save(3000, 'two'), isTrue);
      expect(await store.save(10, ' one '), isTrue);
      expect(await store.save(3000, 'updated'), isTrue);
      expect(store.list(), [
        {'ms': 10, 'note': 'one'},
        {'ms': 3000, 'note': 'updated'},
      ]);
      expect(SceneStore(prefs, 's', 'v', 'x').list(), isEmpty);
      expect(SceneStore(prefs, 's', 'u', 'y').list(), isEmpty);
      expect(SceneStore(prefs, 'z', 'u', 'x').list(), isEmpty);
      expect(await store.save(3000, null), isTrue);
      expect(store.list().single['note'], 'one');
      expect(await store.save(-1, 'invalid'), isFalse);
      expect(await store.save(1, 'A' * 121), isFalse);
      for (int i = 1; i <= 100; i++) {
        await store.save(i, '');
      }
      expect(await store.save(101, ''), isFalse);
      expect(await store.save(100, 'new'), isTrue);
    },
  );
  test(
    'resume is opt-in, never negative and skips recent or unknown history',
    () {
      final now = DateTime.utc(2026, 3, 2);
      Duration? at(int sec, int? gap, int pos) => smartRewind(
        position: Duration(seconds: pos),
        seconds: sec,
        lastPlayed: gap == null ? null : now.subtract(Duration(hours: gap)),
        now: now,
      );
      expect(at(0, 12, 60), isNull);
      expect(at(5, 5, 90), isNull);
      expect(at(5, null, 90), isNull);
      expect(at(10, 6, 8), Duration.zero);
      expect(at(20, 30, 100), const Duration(seconds: 80));
    },
  );
  test(
    'three way merge preserves independent edits, deletions and server conflicts',
    () {
      final next = ContinuityStore.merge(
        {'f:a': '1', 'f:x': '1', 'r:x': '[1,"a",0]'},
        {'f:a': '1', 'f:b': '1', 'r:x': '[1,"b",0]'},
        {'f:x': '1', 'f:c': '1', 'r:x': '[1,"c",0]'},
        tracks: true,
      );
      expect(next, {'f:b': '1', 'f:c': '1', 'r:x': '[1,"c",0]'});
    },
  );
  test(
    'only follows, cursors and enabled track digests can cross devices',
    () async {
      final store = ContinuityStore(prefs, jsonEncode(['srv', 'uid']));
      final id = 'a' * 64;
      final track = jsonEncode({
        'primary': {'language': id, 'ms': 350, 'external': true},
      });
      await prefs.setBool('jms.ambientTopBottom', false);
      await SceneStore(prefs, 'srv', 'uid', 'item').save(123, 'private');
      await prefs.setString('${store.tracks}.$id', track);
      expect(store.read(), isEmpty);
      await prefs.setBool(store.tracks, true);
      expect(store.read(), {'t:$id': track});
      final next = {
        'f:series': '1',
        'r:series': '[1,"ep",300]',
        't:$id': track,
      };
      await store.apply(store.read(), next);
      expect(store.read(), next);
      expect(
        ContinuityStore(prefs, jsonEncode(['srv', 'another'])).read(),
        isEmpty,
      );
      await prefs.setBool(store.tracks, false);
      final combined = ContinuityStore.merge(
        next,
        store.read(),
        next,
        tracks: false,
      );
      expect(combined, next);
      await store.apply(store.read(), {});
      expect(store.read(), isEmpty);
      expect(prefs.getString('${store.tracks}.$id'), track);
    },
  );
  test('invalid preferences fail closed', () {
    for (final raw in [
      'bad',
      '{"f:../key":"1"}',
      '{"r:ep":"[]"}',
      '{"token":"anything"}',
      jsonEncode({
        't:${'b' * 64}': jsonEncode({
          'audio': {'name': 'plain'},
        }),
      }),
    ]) {
      expect(() => ContinuityStore.decode(raw), throwsFormatException);
    }
  });
}
