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
  bool fail = false, missingCount = false, ignoresOffset = false;
  int? cap;
  int countReads = 0;
  bool separateCount = false, echoOffset = false, overlap = false, playlist = false;
  int? defaultLimit;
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
      final offset = args[#startIndex] as int? ?? 0;
      final from = ignoresOffset ? 0 : (overlap && offset > 0 ? offset - 1 : offset);
      if (limit == 0) countReads++;
      final to = min(sizes[p], from + (limit == 0 ? (defaultLimit ?? 0) : min(limit, cap ?? limit)));
      final items = <ItemBaseModel>[];
      for (int j = from; j < to; j++) {
        final dto = BaseItemDto(
          id: playlist ? 'song' : '$p/$j',
          name: 'Item $p-$j',
          playlistItemId: playlist ? 'entry-$j' : null,
        );
        items.add(music ? AudioModel.fromBaseDto(dto, null) : PhotoModel.fromBaseDto(dto, null));
      }
      return Response(
        http.Response('', 200),
        ServerQueryResult(
          startIndex: echoOffset ? offset : from,
          totalRecordCount: missingCount || (separateCount && limit != 0) ? null : sizes[p],
          items: items,
        ),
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

class _PlaylistServer extends Fake implements JellyService {
  _PlaylistServer(this.content);
  final List<ItemBaseModel> content;
  final calls = <(int, int)>[];
  int? cap;
  bool fail = false, missingCount = false, ignoresOffset = false;
  T read<T>(Object _) => this as T;
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #playlistsPlaylistIdItemsGet) return super.noSuchMethod(call);
    final args = call.namedArguments;
    final start = args[#startIndex] as int? ?? 0;
    final limit = args[#limit] as int;
    calls.add((start, limit));
    if (calls.length > 10) throw StateError('runaway');
    final data = ServerQueryResult(
      items: content.skip(ignoresOffset ? 0 : start).take(min(limit, cap ?? limit)).toList(),
      totalRecordCount: missingCount ? null : content.length,
      startIndex: ignoresOffset ? 0 : start,
    );
    return Future.value(Response<ServerQueryResult>(http.Response('', fail ? 403 : 200), fail ? null : data));
  }
}

AudioModel _entry(int i) => AudioModel.fromBaseDto(BaseItemDto(id: 'song-${i % 2}', playlistItemId: 'entry-$i'), null);
PhotoModel _image(int i) => PhotoModel.fromBaseDto(BaseItemDto(id: 'photo-$i'), null);

void main() {
  test('mixed playlist pages count raw offsets, preserve distinct entries and skip leading pictures', () async {
    final fake = _PlaylistServer([
      for (int i = 0; i < 8; i++) _image(i),
      _entry(1),
      _entry(2),
      _image(8),
      _entry(3),
      _entry(4),
      _image(9),
      _entry(5),
    ]);
    final source = PlaylistAudioQueueSource(playlistId: 'p', limit: 4, shuffle: false);
    final result = <ItemBaseModel>[];
    for (int i = 0; i < 8; i++) {
      final entries = await source.fetchQueue(fake.read, startIndex: result.length);
      if (entries.isEmpty) break;
      expect(entries.length, lessThanOrEqualTo(4));
      result.addAll(entries);
    }
    expect(result.map((entry) => entry.playlistId), ['entry-1', 'entry-2', 'entry-3', 'entry-4', 'entry-5']);
    expect(fake.calls.length, lessThanOrEqualTo(6));
    expect(fake.calls.map((call) => call.$2), everyElement(inInclusiveRange(1, 100)));
    expect((await source.fetchQueue(fake.read, startIndex: 1, limit: 2)).map((v) => v.playlistId), [
      'entry-2',
      'entry-3',
    ]);
  });

  test('access denial during a playlist refill can retry from the same position', () async {
    final fake = _PlaylistServer([_entry(1), _image(1), _entry(2), _entry(3), _entry(4)]);
    final source = PlaylistAudioQueueSource(playlistId: 'p', limit: 2, shuffle: false);
    expect((await source.fetchQueue(fake.read, startIndex: 0)).map((e) => e.playlistId), ['entry-1', 'entry-2']);
    fake.fail = true;
    await expectLater(source.fetchQueue(fake.read, startIndex: 2), throwsStateError);
    fake.fail = false;
    expect((await source.fetchQueue(fake.read, startIndex: 2)).map((e) => e.playlistId), ['entry-3', 'entry-4']);
    expect((await source.fetchQueue(fake.read, startIndex: 2)).map((e) => e.playlistId), ['entry-3', 'entry-4']);
  });

  test('an audio-only playlist needs one request per page without a separate count', () async {
    final fake = _PlaylistServer(List.generate(9, _entry));
    final source = PlaylistAudioQueueSource(playlistId: 'p', limit: 5, shuffle: false);
    for (int i = 0; i < 2; i++) {
      final rows = await source.fetchQueue(fake.read, startIndex: i * 5);
      expect(rows.map((e) => e.playlistId), fake.content.skip(i * 5).take(5).map((e) => e.playlistId));
    }
    expect(fake.calls, [(0, 5), (5, 4)]);
  });

  test('a server ignoring offsets cannot cause an endless loop on a mixed list', () async {
    final fake = _PlaylistServer(List.generate(34, _image))
      ..missingCount = true
      ..ignoresOffset = true;
    final source = PlaylistAudioQueueSource(playlistId: 'p', limit: 4, shuffle: false);
    await expectLater(source.fetchQueue(fake.read), throwsStateError);
    expect(fake.calls.length, lessThanOrEqualTo(3));
  });
  test('a playlist can omit the count without requiring another preflight for every page', () async {
    final fake = _PlaylistServer(List.generate(12, _entry))..missingCount = true;
    final source = PlaylistAudioQueueSource(playlistId: 'p', limit: 4, shuffle: true);
    final songs = <String?>[];
    for (int i = 0; i < 3; i++) {
      final media = await source.fetchQueue(fake.read, startIndex: i * 4);
      songs.addAll(media.map((row) => row.playlistId));
    }
    expect(songs, unorderedEquals(fake.content.map((row) => row.playlistId)));
    expect(fake.calls.length, lessThanOrEqualTo(4));
  });

  for (final shuffle in [false, true]) {
    test('countless mixed playlists keep the tail of a partial page, shuffle $shuffle', () async {
      final fake = _PlaylistServer([_image(0), _entry(1), _entry(2), _entry(3)])..missingCount = true;
      final source = PlaylistAudioQueueSource(playlistId: 'p', limit: 2, shuffle: shuffle);
      final head = await source.fetchQueue(fake.read);
      final tail = await source.fetchQueue(fake.read, startIndex: 2);
      expect(head.map((e) => e.playlistId), unorderedEquals(['entry-1', 'entry-2']));
      expect(tail.map((e) => e.playlistId), ['entry-3']);
      expect(await source.fetchQueue(fake.read, startIndex: 3), isEmpty);
      expect(fake.calls.length, lessThanOrEqualTo(6));
    });
  }

  test('a short server page is not the end of a playlist without a count', () async {
    final fake = _PlaylistServer(List.generate(6, _entry))
      ..missingCount = true
      ..cap = 2;
    final source = PlaylistAudioQueueSource(playlistId: 'p', limit: 4, shuffle: false);
    final first = await source.fetchQueue(fake.read);
    final last = await source.fetchQueue(fake.read, startIndex: first.length);
    expect(first.map((e) => e.playlistId), ['entry-0', 'entry-1', 'entry-2', 'entry-3']);
    expect(last.map((e) => e.playlistId), ['entry-4', 'entry-5']);
    expect(fake.calls.map((e) => e.$1), [0, 2, 4, 6]);
  });

  test('playlist entries repeated across page boundaries are rejected if the offset was ignored', () async {
    final fake = _PlaylistServer(List.generate(7, _entry))
      ..missingCount = true
      ..ignoresOffset = true;
    final source = PlaylistAudioQueueSource(playlistId: 'p', limit: 2, shuffle: false);
    expect(await source.fetchQueue(fake.read), hasLength(2));
    await expectLater(source.fetchQueue(fake.read, startIndex: 2), throwsStateError);
    fake.ignoresOffset = false;
    expect((await source.fetchQueue(fake.read, startIndex: 2)).map((e) => e.playlistId), ['entry-2', 'entry-3']);
  });

  test('shuffled playlist pages retain every occurrence including the same track twice', () async {
    final fake = _PlaylistServer([
      for (int i = 0; i < 18; i++)
        if (i % 3 == 0) _image(i) else _entry(i),
    ]);
    final source = PlaylistAudioQueueSource(playlistId: 'p', limit: 5, shuffle: true);
    final result = <String?>[];
    for (int i = 0; i < 4; i++) {
      final page = await source.fetchQueue(fake.read, startIndex: result.length);
      if (page.isEmpty) break;
      expect(page.length, lessThanOrEqualTo(5));
      result.addAll(page.map((item) => item.playlistId));
    }
    expect(result, unorderedEquals(fake.content.whereType<AudioModel>().map((v) => v.playlistId)));
    expect(fake.calls.length, lessThanOrEqualTo(8));
  });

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
      for (final sources in [1, 2]) {
        test('fills a $sources-source range when the server caps the size per request', () async {
          final fake = _Server(List.filled(sources, 8), music: music)
            ..cap = 2
            ..missingCount = sources == 1;
          final photos = fake.photos(6);
          final tracks = fake.tracks(6);
          final expected = _rounds(fake.sizes);
          for (var offset = 0; offset < expected.length; offset += 6) {
            if (music) {
              final rows = await tracks.fetchQueue(fake.read, startIndex: offset);
              expect(rows.map((e) => e.id), expected.skip(offset).take(6));
            } else {
              final page = await photos.fetchPhotos(fake.read, startIndex: offset);
              expect(page.items.map((e) => e.id), expected.skip(offset).take(6));
              if (offset + 6 >= expected.length) expect(page.totalCount, expected.length);
            }
          }
          expect(fake.peak, lessThanOrEqualTo(6));
          expect(fake.calls.length, lessThanOrEqualTo(sources == 1 ? 5 : 12));
        });
      }

      test('an ignored continuation cannot fill a page with duplicate rows', () async {
        final fake = _Server([8], music: music)
          ..cap = 2
          ..ignoresOffset = true;
        final tracks = fake.tracks(6);
        final photos = fake.photos(6);
        Future<Object> fetch() async =>
            music ? await tracks.fetchQueue(fake.read) : await photos.fetchPhotos(fake.read);
        await expectLater(fetch(), throwsStateError);
        expect(fake.calls, hasLength(2));
        fake.ignoresOffset = false;
        await fetch();
      });
      test('one source uses one round trip and no metadata preflight', () async {
        final fake = _Server([20], music: music);
        final result = music
            ? await fake.tracks(3).fetchQueue(fake.read, startIndex: 4)
            : (await fake.photos(3).fetchPhotos(fake.read, startIndex: 4)).items;
        expect(result.map((v) => v.id), ['0/4', '0/5', '0/6']);
        expect(fake.calls, hasLength(1));
      });
      test('first page across 20 sources reads counts and content together, including the partial round', () async {
        final fake = _Server(List.filled(20, 45), music: music);
        final tracks = fake.tracks(103);
        final photos = fake.photos(103);
        Future<List<ItemBaseModel>> fetch(int start) async => music
            ? await tracks.fetchQueue(fake.read, startIndex: start)
            : (await photos.fetchPhotos(fake.read, startIndex: start)).items;
        expect((await fetch(0)).map((v) => v.id), _rounds(fake.sizes).take(103));
        expect(fake.calls, hasLength(20));
        expect(fake.calls.map((q) => q[#limit]), [for (var i = 0; i < 20; i++) i < 3 ? 6 : 5]);
        expect(fake.calls.every((q) => q[#enableTotalRecordCount] == true), isTrue);
        expect((await fetch(103)).map((v) => v.id), _rounds(fake.sizes).skip(103).take(103));
        expect(fake.calls, hasLength(40));
        expect(fake.calls.skip(20).every((q) => q[#enableTotalRecordCount] == false), isTrue);
        expect(fake.peak, lessThanOrEqualTo(6));
      });
      test('a small source and a capped server only request missing rows from the first page', () async {
        final fake = _Server([0, 2, 10, 17], music: music)..cap = 2;
        final page = music
            ? await fake.tracks(14).fetchQueue(fake.read)
            : (await fake.photos(14).fetchPhotos(fake.read)).items;
        expect(page.map((v) => v.id), _rounds(fake.sizes).take(14));
        expect(fake.calls, hasLength(8));
        for (final p in ['2', '3']) {
          expect(fake.calls.where((q) => q[#parentId] == p).map((q) => q[#startIndex]), [0, 2, 4]);
        }
      });
      test('older servers can return totals separately without repeating the content request', () async {
        final fake = _Server([18, 20], music: music)..separateCount = true;
        final page = music
            ? await fake.tracks(7).fetchQueue(fake.read)
            : (await fake.photos(7).fetchPhotos(fake.read)).items;
        expect(page.map((v) => v.id), _rounds(fake.sizes).take(7));
        expect(fake.calls, hasLength(4));
        expect(fake.countReads, 2);
      });
      test('an unreported multi-library total is never inferred from a partial first page', () async {
        final fake = _Server([100, 80], music: music)..missingCount = true;
        final photos = fake.photos(10);
        final tracks = fake.tracks(10);
        Future<Object> fetch() async =>
            music ? await tracks.fetchQueue(fake.read) : await photos.fetchPhotos(fake.read);
        await expectLater(fetch(), throwsStateError);
        fake.missingCount = false;
        await fetch();
      });
      test('an echoed offset cannot hide a repeated first slice after a small source runs dry', () async {
        final fake = _Server([0, 5], music: music)
          ..ignoresOffset = true
          ..echoOffset = true;
        final photos = fake.photos(5);
        final tracks = fake.tracks(5);
        Future<List<ItemBaseModel>> fetch() async =>
            music ? await tracks.fetchQueue(fake.read) : (await photos.fetchPhotos(fake.read)).items;
        await expectLater(fetch(), throwsStateError);
        fake.ignoresOffset = false;
        expect((await fetch()).map((e) => e.id), _rounds(fake.sizes));
      });
      test('an overlapping row at a page boundary is rejected even when the server echoes the new index', () async {
        final fake = _Server([9], music: music)
          ..cap = 3
          ..overlap = true
          ..echoOffset = true;
        final photos = fake.photos(8);
        final tracks = fake.tracks(8);
        Future<Object> fetch() async =>
            music ? await tracks.fetchQueue(fake.read) : await photos.fetchPhotos(fake.read);
        await expectLater(fetch(), throwsStateError);
      });
      test('a default-sized count response with more items cannot silently truncate two libraries', () async {
        final fake = _Server([8, 8], music: music)
          ..missingCount = true
          ..defaultLimit = 3;
        final photos = fake.photos(5);
        final tracks = fake.tracks(5);
        Future<List<ItemBaseModel>> fetch() async =>
            music ? await tracks.fetchQueue(fake.read) : (await photos.fetchPhotos(fake.read)).items;
        await expectLater(fetch(), throwsStateError);
        fake.defaultLimit = 10;
        expect((await fetch()).map((v) => v.id), _rounds(fake.sizes).take(5));
      });
      test('a capped continuation cannot reuse the first rows from the combined count query', () async {
        final fake = _Server([10, 10], music: music)
          ..cap = 2
          ..ignoresOffset = true;
        final photos = fake.photos(8);
        final tracks = fake.tracks(8);
        Future<Object> fetch() async =>
            music ? await tracks.fetchQueue(fake.read) : await photos.fetchPhotos(fake.read);
        await expectLater(fetch(), throwsStateError);
        fake.ignoresOffset = false;
        await fetch();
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
  test('valid occurrences of the same track are kept across server caps when their playlist keys differ', () async {
    final fake = _Server([7], music: true)
      ..cap = 2
      ..playlist = true;
    final rows = await fake.tracks(7).fetchQueue(fake.read);
    expect(rows.map((v) => v.playlistId), [for (int j = 0; j < 7; j++) 'entry-$j']);
  });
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

  test('a shortened album invalidates its old count instead of displaying empty slots', () async {
    final fake = _Server([7]);
    final source = fake.photos(3);
    expect((await source.fetchPhotos(fake.read)).totalCount, 7);
    fake.sizes[0] = 4;
    final last = await source.fetchPhotos(fake.read, startIndex: 3);
    expect(last.items.single.id, '0/3');
    expect(last.totalCount, 4);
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
