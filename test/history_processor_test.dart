import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/services/viewing_history.dart';

const _library = String.fromEnvironment('JMS_HISTORY_RUST_LIBRARY');

Uint8List _page(List<Object> items, {int start = 0, int? total}) =>
    utf8.encode(jsonEncode({'Items': items, 'StartIndex': start, 'TotalRecordCount': total ?? start + items.length}));

Map<String, Object> _movie(String id, {String date = '2024-02-29T12:00:00.1234567Z'}) => {
  'Id': id,
  'Type': 'Movie',
  'Name': ' 雪 🎬 ',
  'Genres': [' 日常', '日常', ''],
  'RunTimeTicks': 300000000,
  'UserData': {'Played': true, 'LastPlayedDate': date, 'PlayCount': 3},
};

void main() {
  for (final background in [false, if (!kIsWeb) true]) {
    group(background ? 'worker' : 'inline', () {
      late HistoryProcessor processor;
      setUp(() => processor = HistoryProcessor(background: background, libraryPath: _library));
      tearDown(() => processor.close());

      test('local calendar, Unicode ties, replay deduplication and optional parent metadata', () async {
        const date = '2024-01-01T00:05:00+09:00';
        final local = DateTime.parse(date).toLocal();
        final page = await processor.addPage(
          _page([
            _movie('a', date: date),
            _movie('b', date: date),
            {
              'Id': 'c',
              'Type': 'Episode',
              'SeriesId': 's',
              'UserData': {'Played': true},
            },
            {'Id': 'd', 'Type': 'Audio'},
          ]),
          offset: 0,
          resumable: false,
        );
        expect(page, (length: 4, total: 4));
        expect(processor.usedRust, background && _library.isNotEmpty);
        await processor.addPage(
          _page([
            _movie('a', date: date),
            {
              'Id': 'c',
              'Type': 'Episode',
              'SeriesId': 's',
              'RunTimeTicks': 400000000,
              'UserData': {'Played': false, 'PlaybackPositionTicks': 900000000, 'LastPlayedDate': date},
            },
          ]),
          offset: 0,
          resumable: true,
        );
        expect(await processor.missingParents(), ['s']);
        await processor.addParents(
          _page([
            {
              'Id': 's',
              'Name': '動畫',
              'Type': 'Series',
              'Genres': ['劇情'],
            },
          ]),
          ['s'],
          0,
        );
        final result = await processor.finish();
        expect(result.undated, 0);
        expect(result.estimatedReplays, 4);
        expect(result.items, 3);
        final summary = result.years[local.year]!;
        expect(summary.titles.keys, ['動畫', '雪 🎬', '雪 🎬 (2)']);
        expect(summary.genres, {'日常': 60, '劇情': 40});
        expect(summary.hours[local.hour], 3);
        expect(summary.days[DateTime.utc(local.year, local.month, local.day)], (seconds: 100, items: 3));
      });

      test('fractional JSON numbers retry in Dart and local dates keep their meaning', () async {
        await processor.addPage(
          _page([
            {..._movie('x', date: '2024-02-29T23:59:59'), 'RunTimeTicks': 123456789.5},
          ]),
          offset: 0,
          resumable: false,
        );
        expect(processor.usedRust, isFalse);
        final result = await processor.finish();
        expect(result.total, 12);
        expect(result.years[2024]!.hours[23], 1);
      });

      test('malformed dates on skipped rows, nested fields and duplicate IDs fail privately', () async {
        for (final items in [
          [
            {..._movie('sensitive', date: 'secret'), 'Type': 'Audio'},
          ],
          [
            {
              ..._movie('a'),
              'Genres': [7],
            },
          ],
          [
            {
              'Id': 'a',
              'UserData': {'IsFavorite': 5},
            },
          ],
          [_movie('a'), _movie('a')],
        ]) {
          final session = HistoryProcessor(background: background, libraryPath: _library);
          addTearDown(session.close);
          await expectLater(
            session.addPage(_page(items), offset: 0, resumable: false),
            throwsA(isA<StateError>().having((e) => e.toString(), 'message', isNot(contains('secret')))),
          );
        }
      });

      test('a failed optional response does not terminate the session', () async {
        await processor.addPage(_page([_movie('a')]), offset: 0, resumable: false);
        await expectLater(processor.addParents(utf8.encode('invalid'), ['s'], 0), throwsStateError);
        expect((await processor.finish()).total, 30);
      });
    });
  }

  test('a small snapshot stays local, then the same account can grow into a worker', () async {
    final processor = HistoryProcessor(libraryPath: _library);
    addTearDown(processor.close);
    await processor.addPage(_page([_movie('a')], total: 201), offset: 0, resumable: false);
    expect(processor.inBackground, isFalse);
    final batch = _page([for (var i = 0; i < 200; i++) _movie('m$i')], start: 1);
    await processor.addPage(batch, offset: 1, resumable: false, expectedTotal: 201);
    expect(processor.inBackground, !kIsWeb);
    expect((await processor.finish()).items, 201);
  });

  test('worker cancellation during startup completes pending requests and rejects reuse', () async {
    final processor = HistoryProcessor(background: true, libraryPath: _library);
    final pending = processor.addPage(_page([_movie('a')]), offset: 0, resumable: false);
    processor.close();
    processor.close();
    await expectLater(pending.timeout(const Duration(seconds: 5)), throwsStateError);
    await expectLater(processor.finish(), throwsStateError);
  }, skip: kIsWeb);

  test('closing an active worker drops replies and releases the session', () async {
    final processor = HistoryProcessor(background: true, libraryPath: _library);
    addTearDown(processor.close);
    await processor.addPage(_page([_movie('a')], total: 201), offset: 0, resumable: false);
    final batch = _page([for (var i = 0; i < 200; i++) _movie('m$i')], start: 1);
    final pending = processor.addPage(batch, offset: 1, resumable: false);
    processor.close();
    await expectLater(pending.timeout(const Duration(seconds: 5)), throwsStateError);
    expect(processor.inBackground, isFalse);
    await expectLater(processor.finish(), throwsStateError);
  }, skip: kIsWeb);

  test('no library search by filename, absent libraries fall back to Dart', () async {
    for (final path in ['jms_history.dll', 'C:/nonexistent/history/jms_history.dll']) {
      final processor = HistoryProcessor(background: true, libraryPath: path);
      addTearDown(processor.close);
      await processor.addPage(_page([_movie('a')]), offset: 0, resumable: false);
      expect((await processor.finish()).total, 30);
      expect(processor.usedRust, isFalse);
    }
  });
}
