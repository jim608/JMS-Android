import 'dart:async';
import 'dart:math';

import 'package:chopper/chopper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/photo_queue_source.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/library_filter_model.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/models/playback/playback_queue_source.dart';
import 'package:jms/providers/service_provider.dart';

const _library = LibrarySearchModel(
  filters: LibraryFilterModel(tags: {'only': true}, searchQuery: 'ocean'),
);

class _Server extends Fake implements JellyService {
  _Server(this.sizes, {this.music = false});
  final List<int> sizes;
  final bool music;
  final calls = <Map<Symbol, dynamic>>[];
  int pending = 0, peak = 0;
  bool fail = false, missingCount = false;
  int countReads = 0;
  Completer<void>? gate;
  List<String> get ids => [for (int i = 0; i < sizes.length; i++) '$i'];
  T read<T>(Object _) => this as T;

  PhotoQueueSource photos(int limit, {bool shuffle = false, LibrarySearchModel library = _library}) =>
      PhotoQueueSource(libraryState: library, parentIds: ids, recursive: true, shuffle: shuffle, limit: limit);
  LibraryMusicQueueSource tracks(int limit, {bool shuffle = false}) =>
      LibraryMusicQueueSource(libraryState: _library, parentId: ids, recursive: true, shuffle: shuffle, limit: limit);
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #itemsGet) return super.noSuchMethod(call);
    calls.add(call.namedArguments);
    return _respond(call.namedArguments);
  }

  Future<Response<ServerQueryResult>> _respond(Map<Symbol, dynamic> args) async {
    peak = max(peak, ++pending);
    try {
      await (gate?.future ?? Future<void>.value());
      if (fail) return Response(http.Response('', 403), null);
      final p = int.parse(args[#parentId] as String? ?? '0');
      final limit = args[#limit] as int;
      final from = args[#startIndex] as int? ?? 0;
      if (limit == 0) countReads++;
      final to = min(sizes[p], from + limit);
      final items = <ItemBaseModel>[];
      for (int j = from; j < to; j++) {
        final dto = BaseItemDto(id: '$p/$j', name: 'Item $p-$j');
        items.add(music ? AudioModel.fromBaseDto(dto, null) : PhotoModel.fromBaseDto(dto, null));
      }
      return Response(
        http.Response('', 200),
        ServerQueryResult(startIndex: from, totalRecordCount: missingCount ? null : sizes[p], items: items),
      );
    } finally {
      pending--;
    }
  }
}

List<String> _rounds(List<int> sizes) => [
  for (int i = 0; i < sizes.reduce(max); i++)
    for (int p = 0; p < sizes.length; p++)
      if (i < sizes[p]) '$p/$i',
];

void main() {
  for (final music in [false, true]) {
    group(music ? 'music' : 'photos', () {
      test('unequal libraries use a global page size and resume in the middle of a round', () async {
        final fake = _Server([1, 7, 0, 15, 4], music: music);
        final photos = fake.photos(4);
        final tracks = fake.tracks(4);
        final expected = _rounds(fake.sizes);
        final result = <String>[];
        for (int i = 0; i <= expected.length + 4; i += 4) {
          final page = music
              ? await tracks.fetchQueue(fake.read, startIndex: i)
              : (await photos.fetchPhotos(fake.read, startIndex: i)).items;
          expect(page.map((v) => v.id), expected.skip(i).take(4), reason: 'at $i');
          result.addAll(page.map((v) => v.id));
        }
        expect(result, expected);
        expect(fake.countReads, 5);
        for (final args in fake.calls) {
          expect(args[#searchTerm], 'ocean');
          expect(args[#tags], ['only']);
          expect(args[#recursive], isTrue);
          expect(args[#includeItemTypes], [music ? BaseItemKind.audio : BaseItemKind.photo]);
          expect(args[#limit], lessThanOrEqualTo(4));
        }
      });
      test('shuffle is stable across requests without needing a random server sort', () async {
        final fake = _Server([37, 5, 12], music: music);
        final photos = fake.photos(11, shuffle: true);
        final tracks = fake.tracks(11, shuffle: true);
        final expected = _rounds(fake.sizes);
        final results = <String>[];
        Future<List<String>> page(int i) async {
          final items = music
              ? await tracks.fetchQueue(fake.read, startIndex: i)
              : (await photos.fetchPhotos(fake.read, startIndex: i)).items;
          return items.map((item) => item.id).toList();
        }

        for (int i = 0; i < expected.length; i += 11) {
          final first = await page(i);
          expect(await page(i), first);
          results.addAll(first);
        }
        expect(results, unorderedEquals(expected));
        expect(fake.calls.where((a) => (a[#sortBy] as List?)?.contains(ItemSortBy.random) == true), isEmpty);
      });
      test('one source uses one round trip and no metadata preflight', () async {
        final fake = _Server([20], music: music);
        final result = music
            ? await fake.tracks(3).fetchQueue(fake.read, startIndex: 4)
            : (await fake.photos(3).fetchPhotos(fake.read, startIndex: 4)).items;
        expect(result.map((v) => v.id), ['0/4', '0/5', '0/6']);
        expect(fake.calls, hasLength(1));
      });
      test('many libraries have bounded parallelism with no blind fetch after failure', () async {
        final fake = _Server(List.filled(19, 5), music: music);
        final tracks = fake.tracks(19);
        final photos = fake.photos(19);
        fake.gate = Completer<void>();
        Future<List<ItemBaseModel>> fetch() async =>
            music ? await tracks.fetchQueue(fake.read) : (await photos.fetchPhotos(fake.read)).items;
        final pending = fetch();
        await Future<void>.delayed(Duration.zero);
        expect(fake.peak, inInclusiveRange(2, 6));
        fake.gate!.complete();
        final page = await pending;
        expect(page, hasLength(19));
        expect(fake.peak, lessThanOrEqualTo(6));
        expect(fake.pending, 0);
      });
      test('denied counts stay retryable and do not turn into a cached empty library', () async {
        final fake = _Server([21, 3], music: music)..fail = true;
        final tracks = fake.tracks(3);
        final photos = fake.photos(3);
        Future<List<ItemBaseModel>> fetch() async =>
            music ? await tracks.fetchQueue(fake.read) : (await photos.fetchPhotos(fake.read)).items;
        await expectLater(fetch(), throwsStateError);
        fake.fail = false;
        expect(await fetch(), hasLength(3));
      });
    });
  }
  test('deep sparse offsets preserve exact totals and adjust to a different page size', () async {
    final fake = _Server([8, 0, 1100000, 1, 2], music: true);
    final tracks = fake.tracks(100);
    final result = await tracks.fetchQueue(fake.read, startIndex: 980001, limit: 4);
    expect(result.map((v) => v.id), ['2/979990', '2/979991', '2/979992', '2/979993']);
    expect(fake.calls.where((q) => q[#limit] != 0), hasLength(1));
    expect((await tracks.fetchQueue(fake.read, startIndex: 980005, limit: 1)).single.id, '2/979994');
  });

  test('a photo search only counts photos even when the visible library is mixed', () async {
    final fake = _Server([13]);
    final page = await fake
        .photos(
          4,
          library: const LibrarySearchModel(filters: LibraryFilterModel(sortingOption: SortingOptions.random)),
        )
        .fetchPhotos(fake.read);
    expect(page.totalCount, 13);
    for (final args in fake.calls) {
      expect(args[#includeItemTypes], [BaseItemKind.photo]);
      expect(args[#sortBy], isNot(contains(ItemSortBy.random)));
    }
  });

  test('a known photo count is requested once per album and late deletion can retry', () async {
    final fake = _Server([8]);
    final album = fake.photos(3);
    await album.fetchPhotos(fake.read);
    final page = await album.fetchPhotos(fake.read, startIndex: 3);
    expect(page.totalCount, 8);
    expect(fake.calls.map((call) => call[#enableTotalRecordCount]), [true, false]);

    final mixed = _Server([9, 10]);
    final queue = mixed.photos(5);
    await queue.fetchPhotos(mixed.read);
    mixed.sizes[1] = 1;
    await expectLater(queue.fetchPhotos(mixed.read, startIndex: 5), throwsStateError);
    final refreshed = await queue.fetchPhotos(mixed.read, startIndex: 5);
    expect(refreshed.totalCount, 10);
    expect(refreshed.items.map((v) => v.id), ['0/4', '0/5', '0/6', '0/7', '0/8']);
  });

  test('denied requests do not start the remaining library lookups or cache a partial count', () async {
    final fake = _Server(List.filled(18, 3))..fail = true;
    final queue = fake.photos(6);
    await expectLater(queue.fetchPhotos(fake.read), throwsStateError);
    expect(fake.calls, hasLength(6));
    fake.fail = false;
    expect((await queue.fetchPhotos(fake.read)).totalCount, 54);
  });

  test('a direct album without a reported total still fetches the last page', () async {
    final fake = _Server([5])..missingCount = true;
    final queue = fake.photos(3);
    final first = await queue.fetchPhotos(fake.read);
    expect(first.items, hasLength(3));
    expect(first.totalCount, greaterThan(3));
    final next = await queue.fetchPhotos(fake.read, startIndex: 3);
    expect(next.items.map((v) => v.id), ['0/3', '0/4']);
    expect(next.totalCount, 5);
  });

  test('many small uneven albums agree with interleaving one entry at a time', () async {
    final random = Random(12);
    for (int run = 0; run < 27; run++) {
      final sizes = List.generate(2 + random.nextInt(7), (_) => random.nextInt(9));
      final fake = _Server(sizes);
      final size = 1 + random.nextInt(8);
      final album = fake.photos(size);
      final expected = _rounds(sizes);
      for (int start = 0; start < expected.length + size; start += size) {
        final page = await album.fetchPhotos(fake.read, startIndex: start);
        expect(page.items.map((item) => item.id), expected.skip(start).take(size), reason: '$sizes, $start, $size');
        expect(page.totalCount, expected.length);
      }
    }
  });
}
