import 'dart:math';

import 'package:flutter_riverpod/misc.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/library_search/library_media_pages.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/service_provider.dart';

typedef ProviderReader = T Function<T>(ProviderListenable<T> provider);

abstract class PlaybackQueueSource {
  final int limit;

  const PlaybackQueueSource({required this.limit});

  bool get supportsRefill => false;

  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex});
}

class ArtistLatestTracksQueueSource extends PlaybackQueueSource {
  final String artistId;

  const ArtistLatestTracksQueueSource({
    required this.artistId,
    required super.limit,
  });

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).itemsGet(
      parentId: artistId,
      includeItemTypes: [BaseItemKind.audio],
      enableUserData: true,
      enableImages: true,
      recursive: true,
      imageTypeLimit: 1,
      startIndex: startIndex,
      fields: [ItemFields.primaryimageaspectratio],
      sortBy: [
        ItemSortBy.playcount,
        ItemSortBy.productionyear,
        ItemSortBy.premieredate,
        ItemSortBy.datecreated,
        ItemSortBy.sortname,
      ],
      sortOrder: [SortOrder.descending],
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class ArtistFavoriteQueueSource extends PlaybackQueueSource {
  final String artistId;

  const ArtistFavoriteQueueSource({
    required this.artistId,
    required super.limit,
  });

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).itemsGet(
      artistIds: [artistId],
      includeItemTypes: [BaseItemKind.audio],
      recursive: true,
      sortBy: [
        ItemSortBy.album,
        ItemSortBy.parentindexnumber,
        ItemSortBy.indexnumber,
        ItemSortBy.sortname,
      ],
      isFavorite: true,
      sortOrder: [SortOrder.ascending],
      enableTotalRecordCount: false,
      collapseBoxSetItems: false,
      startIndex: startIndex,
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class ArtistCatalogQueueSource extends PlaybackQueueSource {
  final String artistId;

  const ArtistCatalogQueueSource({
    required this.artistId,
    required super.limit,
  });

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).itemsGet(
      artistIds: [artistId],
      includeItemTypes: [BaseItemKind.audio],
      recursive: true,
      sortBy: [
        ItemSortBy.album,
        ItemSortBy.parentindexnumber,
        ItemSortBy.indexnumber,
        ItemSortBy.sortname,
      ],
      sortOrder: [SortOrder.ascending],
      enableTotalRecordCount: false,
      collapseBoxSetItems: false,
      startIndex: startIndex,
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class PlaylistAudioQueueSource extends PlaybackQueueSource {
  PlaylistAudioQueueSource({required this.playlistId, required super.limit, required this.shuffle});

  final String playlistId;
  final bool shuffle;
  late final _seed = Random().nextInt(0x7fffffff);
  int? _total, _rotation;
  // The playlist endpoint counts photos and videos as rows. The audio player
  // asks for the next track number. Remember the last successful translation.
  var _cursor = (row: 0, track: 0);
  String? _lastPageEntry;

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final start = startIndex ?? 0;
    final length = limit ?? this.limit;
    if (start < 0 || length <= 0) return [];

    Future<ServerQueryResult> page(int offset, int size) async {
      final response = await read(jellyApiProvider).playlistsPlaylistIdItemsGet(
        playlistId: playlistId,
        startIndex: offset,
        limit: size,
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: const [
          ItemFields.primaryimageaspectratio,
          ItemFields.mediasources,
          ItemFields.mediastreams,
          ItemFields.parentid,
          ItemFields.overview,
        ],
      );
      final result = response.body;
      if (!response.isSuccessful ||
          result == null ||
          ((result.startIndex ?? 0) > 0 && result.startIndex != offset && result.items.isNotEmpty)) {
        throw StateError('Playlist page unavailable');
      }
      return result;
    }

    var (row: row, track: track) = start >= _cursor.track ? _cursor : (row: 0, track: 0);
    var total = _total;
    if (shuffle && _rotation == null) {
      final count = await page(0, 1);
      if (count.items.isEmpty) return [];
      if ((count.totalRecordCount ?? 0) > 0) total = count.totalRecordCount;
      _total = total;
      _rotation = total != null && total > 0 ? _seed % total : 0;
    }
    final rotation = _rotation ?? 0;
    var lastEntry = start >= _cursor.track ? _lastPageEntry : null;
    (String?, String, int, String?, String)? previous;
    final tracks = <AudioModel>[];
    while (tracks.length < length && (total == null || row < total)) {
      final offset = total == null ? row : (rotation + row) % total;
      // After encountering non-audio rows, avoid one network trip per picture.
      var size = min(100, max(row > track ? 32 : 1, start + length - track));
      if (total != null) size = min(size, min(total - row, total - offset));
      final result = await page(offset, size);
      if ((result.totalRecordCount ?? 0) > 0) total ??= result.totalRecordCount;
      // A response may be capped even when more songs exist. Only an empty
      // response ends an uncounted list, never a short, partly consumed page.
      if (result.items.isEmpty) {
        if (row > 0) total ??= row;
        break;
      }
      final entry = result.items.first.playlistId;
      if (entry != null && entry.isNotEmpty && entry == lastEntry && result.startIndex != offset) {
        throw StateError('Playlist did not advance');
      }
      lastEntry = entry;
      if (total == null) {
        // A non-paging response with no declared size must not loop forever.
        final first = result.items.first, last = result.items.last;
        final edges = (first.playlistId, first.id, result.items.length, last.playlistId, last.id);
        if (edges == previous && result.startIndex != offset) throw StateError('Playlist did not advance');
        previous = edges;
      }
      for (final item in result.items.take(size)) {
        row++;
        if (item is! AudioModel) continue;
        if (track >= start) tracks.add(item);
        track++;
        if (tracks.length == length) break;
      }
    }
    if (track >= _cursor.track) {
      _cursor = (row: row, track: track);
      _lastPageEntry = lastEntry;
      _total = total;
    }
    if (shuffle) tracks.shuffle(Random(_seed + start));
    return tracks;
  }
}

class AlbumInstantMixQueueSource extends PlaybackQueueSource {
  final String albumId;

  const AlbumInstantMixQueueSource({
    required this.albumId,
    required super.limit,
  });

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).albumInstantMixGet(
      itemId: albumId,
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class ArtistInstantMixQueueSource extends PlaybackQueueSource {
  final String artistId;

  const ArtistInstantMixQueueSource({
    required this.artistId,
    required super.limit,
  });

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).artistInstantMixGet(
      itemId: artistId,
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class AudioInstantMixQueueSource extends PlaybackQueueSource {
  final String audioId;

  const AudioInstantMixQueueSource({
    required this.audioId,
    required super.limit,
  });

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).audioInstantMixGet(
      itemId: audioId,
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class LibraryMusicQueueSource extends PlaybackQueueSource {
  final LibrarySearchModel libraryState;
  final List<String?> parentId;
  final bool? recursive;
  final bool shuffle;

  LibraryMusicQueueSource({
    required this.libraryState,
    required this.parentId,
    required this.recursive,
    required this.shuffle,
    required super.limit,
  });

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final result = await _pages.fetch(() => read(jellyApiProvider), startIndex ?? 0, limit ?? this.limit);
    return result.items;
  }

  late final _pages = LibraryMediaPages<AudioModel>(
    libraryState.filters, parentId, recursive, BaseItemKind.audio, shuffle,
  );
}
