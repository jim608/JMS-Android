import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/library_search/library_media_pages.dart';
import 'package:jms/models/library_search/library_search_model.dart';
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
