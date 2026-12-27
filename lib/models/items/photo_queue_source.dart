import 'dart:math' show min;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/library_search/library_media_pages.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/models/playback/playback_queue_source.dart';
import 'package:jms/providers/api_provider.dart';

class PhotoQueueSource {
  final LibrarySearchModel libraryState;
  final List<String>? parentIds;
  final bool? recursive;
  final bool shuffle;
  final int limit;

  PhotoQueueSource({
    required this.libraryState,
    required this.parentIds,
    required this.recursive,
    required this.shuffle,
    required this.limit,
  });

  // The grid reads mixed pages per folder. The viewer interleaves only photos,
  // so a grid of N images does not necessarily cover its first N positions.
  int initialOffset(int gridLength) {
    if (shuffle || gridLength == 0) return gridLength; // Our own first page.
    if (libraryState.filters.sortingOption == SortingOptions.random) return 0;
    final parents = parentIds;
    if (parents == null || parents.length < 2) return gridLength;
    if (libraryState.posters.length != gridLength) return 0;

    // Photo-only grids can skip complete rounds, including exhausted folders.
    final offsets = libraryState.lastIndices;
    var rounds = gridLength, total = 0;
    for (final id in parents) {
      final seen = offsets[id];
      if (seen == null) return 0;
      total += seen;
      if (seen != libraryState.libraryItemCounts[id]) rounds = min(rounds, seen);
    }
    if (total != gridLength) return 0; // Local edits invalidated the offsets.
    return parents.fold(0, (sum, id) => sum + min(rounds, offsets[id]!));
  }

  late final _pages = LibraryMediaPages<PhotoModel>(
    libraryState.filters,
    parentIds ?? const [null],
    recursive,
    BaseItemKind.photo,
    shuffle,
  );

  Future<({List<PhotoModel> items, int totalCount})> fetchPhotos(ProviderReader read, {int startIndex = 0}) =>
      _pages.fetch(() => read(jellyApiProvider), startIndex, limit);
}
