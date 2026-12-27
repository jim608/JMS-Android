import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/artist_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/syncing/download_stream.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';

part 'sync_provider_helpers.g.dart';

@riverpod
Stream<SyncedItem?> syncedItem(Ref ref, ItemBaseModel? item) {
  final id = item?.id;
  if (id == null || id.isEmpty) {
    return Stream.value(null);
  }

  ref.watch(userProvider.select((user) => (user?.id, user?.credentials.serverId)));
  return ref.watch(syncProvider.notifier).watchItem(id);
}

@riverpod
class SyncedChildren extends _$SyncedChildren {
  @override
  FutureOr<List<SyncedItem>> build(SyncedItem item) async {
    if (item.itemModel is PlaylistModel) return ref.watch(syncedNestedChildrenProvider(item).future);
    final isOnline = ref.watch(connectivityStatusProvider.select((value) => value != ConnectionState.offline));
    final localChildren = await ref.watch(syncProvider.notifier).getChildrenForItem(item);
    if (!ref.mounted || !isOnline) return localChildren;

    try {
      final api = ref.read(jellyApiProvider);
      return switch (item.itemModel) {
        AlbumModel _ => await _mergeAlbumChildren(item: item, localChildren: localChildren, api: api),
        ArtistModel _ => await _mergeArtistChildren(item: item, localChildren: localChildren, api: api, ref: ref),
        _ => localChildren,
      };
    } catch (_) {
      return localChildren;
    }
  }
}

Future<List<SyncedItem>> _mergeAlbumChildren({
  required SyncedItem item,
  required List<SyncedItem> localChildren,
  required JellyService api,
}) async {
  final localTracks = localChildren.where((child) => child.itemModel is AudioModel).toList();
  final localById = {for (final child in localTracks) child.id: child};

  final response = await api.itemsGet(
    parentId: item.id,
    includeItemTypes: [BaseItemKind.audio],
    recursive: false,
    enableUserData: true,
    enableImages: true,
    imageTypeLimit: 1,
    fields: [ItemFields.primaryimageaspectratio],
    sortBy: [
      ItemSortBy.parentindexnumber,
      ItemSortBy.indexnumber,
      ItemSortBy.album,
    ],
    sortOrder: [SortOrder.ascending],
  );

  final serverTracks = response.body?.items.whereType<AudioModel>().toList() ?? [];

  final merged = serverTracks
      .map((track) => localById[track.id] ?? _createUnsyncedRemoteItem(parent: item, model: track))
      .toList();

  final mergedIds = merged.map((e) => e.id).toSet();
  merged.addAll(localTracks.where((child) => !mergedIds.contains(child.id)));

  return merged;
}

Future<List<SyncedItem>> _mergeArtistChildren({
  required SyncedItem item,
  required List<SyncedItem> localChildren,
  required JellyService api,
  required Ref ref,
}) async {
  final localNested = await ref.read(syncedNestedChildrenProvider(item).future);
  if (!ref.mounted) return [];
  final localById = {
    for (final child in localChildren.followedBy(localNested)) child.id: child,
  };

  final albumsResponse = await api.itemsGet(
    parentId: item.id,
    includeItemTypes: [BaseItemKind.musicalbum],
    recursive: false,
    enableUserData: true,
    enableImages: true,
    imageTypeLimit: 1,
    fields: [ItemFields.primaryimageaspectratio],
    sortBy: [
      ItemSortBy.album,
      ItemSortBy.parentindexnumber,
      ItemSortBy.indexnumber,
      ItemSortBy.album,
    ],
    sortOrder: [SortOrder.ascending],
  );

  final remoteAlbums = albumsResponse.body?.items.whereType<AlbumModel>() ?? const <AlbumModel>[];
  // Replacing a server duplicate keeps its first position. Local-only albums keep the first copy.
  final merged = {
    for (final album in remoteAlbums)
      album.id: localById[album.id] ?? _createUnsyncedRemoteItem(parent: item, model: album),
  };
  for (final child in localChildren) {
    if (child.itemModel is AlbumModel) merged.putIfAbsent(child.id, () => child);
  }
  return merged.values.toList();
}

SyncedItem _createUnsyncedRemoteItem({required SyncedItem parent, required ItemBaseModel model}) {
  final isAudio = model is AudioModel;
  final syncPath = parent.path != null ? path.join(parent.path!, model.id) : null;
  return SyncedItem(
    id: model.id,
    parentId: parent.id,
    userId: parent.userId,
    path: syncPath,
    sortName: model.name.toLowerCase(),
    fileSize: isAudio ? 1 : null,
    videoFileName: isAudio ? '${model.id}.audio' : null,
    itemModel: model,
  );
}

@riverpod
class SyncedNestedChildren extends _$SyncedNestedChildren {
  @override
  FutureOr<List<SyncedItem>> build(SyncedItem item) {
    // The root list is republished after database changes and explicit refresh.
    ref.watch(syncProvider.select((state) => state.items));
    return ref.watch(syncProvider.notifier).getNestedChildren(item);
  }
}

// Keep the full list out of the high-frequency progress path. Each slot is
// counted separately so repeated tracks keep their weight in the playlist.
final _activeChildren = Provider.autoDispose.family<({bool complete, List<String> tasks}), List<SyncedItem>>((
  ref,
  children,
) {
  var playable = 0;
  var local = 0;
  final tasks = <String>[];
  for (final child in children) {
    if (child.hasVideoFile) {
      playable++;
      if (ref.watch(syncFileLengthProvider(child).select((bytes) => bytes != null))) local++;
    }
    if (ref.watch(downloadTasksProvider(child.id).select((task) => task.isEnqueuedOrDownloading))) {
      tasks.add(child.id);
    }
  }
  return (complete: playable > 0 && local == playable, tasks: tasks);
});

@riverpod
class SyncDownloadStatus extends _$SyncDownloadStatus {
  @override
  DownloadStream? build(SyncedItem arg, List<SyncedItem> children) {
    final main = ref.watch(downloadTasksProvider(arg.id));
    if (children.isEmpty) {
      return ref.watch(syncFileLengthProvider(arg)) == null ? main : main.copyWith(status: TaskStatus.complete);
    }

    final group = ref.watch(_activeChildren(children));
    var status = main.status;
    var progress = 0.0;
    for (final id in group.tasks) {
      final task = ref.watch(downloadTasksProvider(id));
      if (status != TaskStatus.running) status = task.status;
      progress += task.progress.clamp(0.0, 1.0);
    }
    return main.copyWith(
      status: group.complete ? TaskStatus.complete : status,
      progress: group.tasks.isNotEmpty ? progress / group.tasks.length : (group.complete ? 1.0 : main.progress),
    );
  }
}

@riverpod
class SyncSize extends _$SyncSize {
  @override
  int? build(SyncedItem arg, List<SyncedItem>? children) {
    int bytes(SyncedItem item) => ref.watch(syncFileLengthProvider(item)) ?? item.fileSize ?? 0;
    return (children ?? const <SyncedItem>[]).fold<int>(bytes(arg), (size, child) => size + bytes(child));
  }
}
