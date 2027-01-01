import 'dart:developer';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart' as logging;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/sync_provider.dart';

final albumDetailsProvider =
    StateNotifierProvider.autoDispose.family<AlbumDetailsNotifier, AlbumModel?, String>((ref, id) {
  return AlbumDetailsNotifier(ref);
});

class AlbumDetailsNotifier extends StateNotifier<AlbumModel?> {
  AlbumDetailsNotifier(this.ref) : super(null);

  final Ref ref;
  late final JellyService api = ref.read(jellyApiProvider);

  Future<Response?> fetchDetails(ItemBaseModel item) async {
    if (item is AlbumModel) {
      state = state ?? item;
    }

    final response = await api.usersUserIdItemsItemIdGet(itemId: item.id);
    if (!mounted || !response.isSuccessful || response.body is! AlbumModel) {
      return response;
    }

    final newState = response.bodyOrThrow as AlbumModel;
    state = newState.copyWith(
      images: newState.images ?? state?.images,
      artistIds: newState.artistIds.isNotEmpty ? newState.artistIds : state?.artistIds ?? [],
      albumArtist: newState.albumArtist.isNotEmpty ? newState.albumArtist : state?.albumArtist ?? '',
      albumArtistIds: newState.albumArtistIds.isNotEmpty ? newState.albumArtistIds : state?.albumArtistIds ?? [],
      tracks: state?.tracks ?? const [],
      relatedAlbums: state?.relatedAlbums ?? const [],
      relatedTracks: state?.relatedTracks ?? const [],
    );
    await fetchTracks();
    await fetchArtistRelated();
    return response;
  }

  Future<void> fetchTracks() async {
    if (!mounted || state == null) return;
    final albumId = state!.id;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) {
      final tracks = (await ref.read(syncProvider.notifier).getChildren(albumId))
          .map((item) => item.itemModel)
          .whereType<AudioModel>()
          .toList();
      if (mounted) state = state?.copyWith(tracks: tracks);
      return;
    }

    try {
      final response = await api.itemsGet(
        parentId: albumId,
        includeItemTypes: [BaseItemKind.audio],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: [
          ItemFields.primaryimageaspectratio,
          ItemFields.mediasourcecount,
          ItemFields.childcount,
        ],
        sortBy: [ItemSortBy.sortname, ItemSortBy.parentindexnumber],
        sortOrder: [SortOrder.ascending],
        limit: 100,
      );

      final tracks = response.body?.items.whereType<AudioModel>().toList();
      if (mounted && tracks != null) {
        state = state?.copyWith(tracks: tracks);
      }
    } catch (error, stack) {
      log('Failed to fetch album tracks for $albumId due to $error',
          level: logging.Level.WARNING.value, error: error, stackTrace: stack);
    }
  }

  Future<void> fetchArtistRelated() async {
    if (!mounted) return;
    final current = state;
    if (current == null || current.albumArtistIds.isEmpty) return;
    final artistIds = current.albumArtistIds;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) {
      final parentId = current.parentId;
      if (parentId == null) return;

      final albums = (await ref.read(syncProvider.notifier).getChildren(parentId))
          .map((item) => item.itemModel)
          .whereType<AlbumModel>()
          .where((album) => album.id != current.id && album.albumArtistIds.any(artistIds.contains))
          .toList();

      if (mounted) state = state?.copyWith(relatedAlbums: albums);
      return;
    }

    try {
      final albumsResponse = await api.itemsGet(
        albumArtistIds: artistIds,
        recursive: true,
        includeItemTypes: [BaseItemKind.musicalbum],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: [ItemFields.primaryimageaspectratio],
        sortBy: [ItemSortBy.sortname],
        sortOrder: [SortOrder.ascending],
        limit: 25,
      );

      if (!mounted) return;
      final relatedAlbums =
          albumsResponse.body?.items.whereType<AlbumModel>().where((album) => album.id != current.id).toList();

      final songsResponse = await api.itemsGet(
        artistIds: artistIds,
        recursive: true,
        includeItemTypes: [BaseItemKind.audio],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: [ItemFields.primaryimageaspectratio],
        sortBy: [ItemSortBy.sortname],
        sortOrder: [SortOrder.ascending],
        limit: 25,
      );

      if (!mounted) return;
      final relatedTracks =
          songsResponse.body?.items.whereType<AudioModel>().where((track) => track.albumId != current.id).toList();

      if (relatedAlbums != null || relatedTracks != null) {
        state = state?.copyWith(
          relatedAlbums: relatedAlbums ?? state!.relatedAlbums,
          relatedTracks: relatedTracks ?? state!.relatedTracks,
        );
      }
    } catch (error, stack) {
      log('Failed to fetch related album items for ${current.id} due to $error',
          level: logging.Level.WARNING.value, error: error, stackTrace: stack);
    }
  }
}
