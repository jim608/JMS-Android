import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/sync/smart_download_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late SmartDownloads store;
  late Directory root;
  late File old;
  late File next;

  File video(String id) {
    final directory = Directory(path.join(root.path, 'show', 'season', id))
      ..createSync(recursive: true);
    return File(path.join(directory.path, 'episode.mkv'));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = SmartDownloads(prefs, 'server', 'user');
    root = await Directory.systemTemp.createTemp('jms-smart-fixture-');
    old = video('first')..writeAsBytesSync([1, 2, 3]);
    next = video('second');
  });

  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  test(
    'multi-episode releases, season transition, specials and unrelated series',
    () {
      BaseItemDto entry(
        String id,
        int season,
        int episode, {
        String series = 'show',
        int? end,
      }) => BaseItemDto(
        id: id,
        seriesId: series,
        seasonId: 's$season',
        parentIndexNumber: season,
        indexNumber: episode,
        indexNumberEnd: end,
      );
      final episodes = [
        entry('a', 1, 1, end: 2),
        entry('b', 1, 2),
        entry('c', 1, 3),
        entry('d', 2, 1),
        entry('extra', 0, 1),
        entry('other', 1, 2, series: 'other'),
      ];
      expect(
        nextRegularEpisode(episodes.reversed.toList(), 'show', 'a')?.id,
        'c',
      );
      expect(nextRegularEpisode(episodes, 'show', 'c')?.id, 'd');
      expect(nextRegularEpisode(episodes, 'show', 'd'), isNull);
      expect(nextRegularEpisode(episodes, 'show', 'extra'), isNull);
      expect(
        nextRegularEpisode(
          [...episodes, entry('duplicate', 1, 3)],
          'show',
          'a',
        ),
        isNull,
      );
    },
  );

  test(
    'deferred downloads require opt in and cannot cross account or server',
    () async {
      await store.queue('show', 'first');
      expect(store.waiting, isEmpty);
      await store.configure(enabled: true);
      await store.queue('show', 'first');
      await store.queue('show', 'second');
      await store.dequeue('show', 'first');
      expect(SmartDownloads(prefs, 'server', 'user').waiting, {
        'show': 'second',
      });
      expect(SmartDownloads(prefs, 'other', 'user').waiting, isEmpty);
      expect(SmartDownloads(prefs, 'server', 'other').waiting, isEmpty);
      await store.configure(enabled: false);
      await store.configure(enabled: true);
      expect(store.waiting, isEmpty);
    },
  );

  Future<void> recordFirst({bool cleanup = true}) async {
    await store.configure(enabled: true, cleanup: cleanup);
    expect(await store.begin('first', 'intro', 'attempt1'), isTrue);
    await store.completed(
      root: root,
      id: 'first',
      attempt: 'attempt1',
      video: old,
      previous: null,
      mayRemove: () => true,
    );
  }

  Future<bool> finish({String attempt = 'attempt2', bool playing = false}) =>
      store.completed(
        root: root,
        id: 'second',
        attempt: attempt,
        video: next,
        previous: old,
        mayRemove: () => !playing,
      );

  test(
    'only a successful exact attempt retires the previously managed media file',
    () async {
      await recordFirst();
      final sidecar = File(path.join(old.parent.path, 'data.json'))
        ..writeAsStringSync('{}');
      await store.begin('second', 'first', 'attempt2');
      expect(await finish(), isFalse);
      expect(old.existsSync(), isTrue);
      next.writeAsBytesSync([4, 5]);
      expect(await finish(attempt: 'stale'), isFalse);
      expect(old.existsSync(), isTrue);
      expect(await finish(), isTrue);
      expect(old.existsSync(), isFalse);
      expect(sidecar.existsSync(), isTrue);
      expect(next.existsSync(), isTrue);
    },
  );

  for (final reason in [
    'manual',
    'modified',
    'keep',
    'playing',
    'disabled',
    'unknown owner',
    'outside root',
  ]) {
    test('retain watched copy when $reason', () async {
      if (reason == 'unknown owner') {
        await store.configure(enabled: true, cleanup: true);
      } else {
        await recordFirst(cleanup: reason != 'keep');
      }
      await store.begin('second', 'first', 'attempt2');
      next.writeAsBytesSync([4, 5]);
      if (reason == 'manual') await store.protect('first');
      if (reason == 'modified') old.writeAsBytesSync([7, 8, 9, 10]);
      if (reason == 'disabled') await store.configure(enabled: false);
      if (reason == 'outside root') {
        old = File(path.join(root.path, 'another.mkv'))
          ..writeAsBytesSync([1, 2, 3]);
      }
      expect(await finish(playing: reason == 'playing'), isFalse);
      expect(old.existsSync(), isTrue);
    });
  }

  test(
    'buffers only 1–3 episodes and honors the rewatch season and cursor',
    () {
      final episodes = [
        for (int i = 1; i <= 5; i++)
          BaseItemDto(
            id: 'e$i',
            seriesId: 'show',
            seasonId: i <= 3 ? 'one' : 'two',
            parentIndexNumber: i <= 3 ? 1 : 2,
            indexNumber: i <= 3 ? i : i - 3,
            userData: const UserItemDataDto(played: true),
          ),
      ];
      List<String?> planned(int count, [String? cursor, int? season]) =>
          smartEpisodeWindow(
            episodes,
            'show',
            'e1',
            count: count,
            rewatchNext: cursor,
            rewatchSeason: season,
          ).map((e) => e.id).toList();
      expect(planned(3), isEmpty);
      expect(planned(3, 'e3'), isEmpty);
      expect(planned(0, 'e2'), ['e2']);
      expect(planned(3, 'e2', 1), ['e2', 'e3']);
      expect(planned(8, 'e2'), ['e2', 'e3', 'e4']);
    },
  );

  test(
    'storage ceiling includes manual files, outstanding bytes and unknown sizes',
    () async {
      expect(await canStoreSmartVideo(root, 3, 8, [2]), isTrue);
      expect(await canStoreSmartVideo(root, 3, 7, [2]), isFalse);
      expect(await canStoreSmartVideo(root, null, 8, []), isFalse);
      expect(await canStoreSmartVideo(root, 1, 8, [null]), isFalse);
      expect(await canStoreSmartVideo(root, null, 0, []), isTrue);
      expect(old.readAsBytesSync(), [1, 2, 3]);
      await store.configure(enabled: true, ahead: 5, capGiB: 5);
      await store.configure(enabled: false);
      final restored = SmartDownloads(prefs, 'server', 'user');
      addTearDown(restored.dispose);
      expect(restored.state.ahead, 3);
      expect(restored.state.capGiB, 5);
      final other = SmartDownloads(prefs, 'server', 'user2');
      addTearDown(other.dispose);
      expect(other.state.capGiB, 0);
      expect(other.state.ahead, 1);
    },
  );
}
