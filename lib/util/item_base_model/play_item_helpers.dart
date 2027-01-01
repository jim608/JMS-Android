import 'dart:math' show Random, min;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:async/async.dart';
import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:square_progress_indicator/square_progress_indicator.dart';

import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/services/scene_store.dart';
import 'package:jms/providers/scene_provider.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/book_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/artist_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/library_search/library_search_model.dart' show LibraryEntryIdentity;
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';
import 'package:jms/models/playback/tv_playback_model.dart';
import 'package:jms/models/video_stream_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/book_viewer_provider.dart';
import 'package:jms/providers/captured_playback_reporting_provider.dart';
import 'package:jms/providers/items/book_details_provider.dart';
import 'package:jms/providers/rewatch_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/book_viewer/book_viewer_screen.dart';
import 'package:jms/screens/library_search/widgets/library_play_options_.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/playback_diagnostics_dialog.dart';
import 'package:jms/services/playback_diagnostics.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/list_extensions.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/refresh_state.dart';
import 'package:jms/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:jms/widgets/shared/rewatch_controls.dart';

part 'play_playlist_helpers.dart';

extension BookBaseModelExtension on BookModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    int? currentPage,
    StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel>? provider,
    BuildContext? parentContext,
  }) async {
    if (kIsWeb) {
      JmsSnack.show(context.localized.unableToPlayBooksOnWeb,
          context: context);
      return;
    }
    if (this == null) {
      return;
    }
    var newProvider = provider;

    if (newProvider == null) {
      newProvider = bookDetailsProvider(this?.id ?? "");
      await ref
          .watch(bookDetailsProvider(this?.id ?? "").notifier)
          .fetchDetails(this!);
    }

    ref.read(bookViewerProvider.notifier).fetchBook(this);
    await openBookViewer(
      context,
      newProvider,
      initialPage: currentPage ?? this?.currentPage,
    );
    parentContext?.refreshData();
    if (context.mounted) {
      await context.refreshData();
    }
  }
}

extension PhotoAlbumExtension on PhotoAlbumModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    int? currentPage,
    StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel>? provider,
    BuildContext? parentContext,
  }) async {
    final albumModel = this;
    if (albumModel == null) return;

    final api = ref.read(jellyApiProvider);
    final op = CancelableOperation.fromFuture(api.itemsGet(
        parentId: albumModel.id,
        includeItemTypes: FladderItemType.galleryItem
            .map((e) => e.dtoKind)
            .expand((e) => e)
            .toList(),
        recursive: true));

    showPlaybackLoadingIndicator(context, albumModel, op);

    final getChildItems = await op.valueOrCancellation(null);
    if (op.isCanceled || getChildItems == null) {
      if (!op.isCanceled) {
        closePlaybackLoadingIndicator(op);
        JmsSnack.show(context.localized.unableToPlayMedia,
            context: context);
      }
      return;
    }

    final photos = getChildItems.body?.items.whereType<PhotoModel>() ?? [];

    closePlaybackLoadingIndicator(op);

    if (photos.isEmpty) {
      return;
    }

    await context.pushRoute(PhotoViewerRoute(
      items: photos.toList(),
    ));

    if (context.mounted) {
      await context.refreshData();
    }
    return;
  }
}

extension ChannelModelExtension on ChannelModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    int? currentPage,
    StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel>? provider,
    BuildContext? parentContext,
  }) async {
    final channel = this;
    if (channel == null || !context.mounted || !ref.context.mounted) return;

    final attempt = PlaybackDiagnostics.instance.startAttempt();
    final owns = _reservePlaybackChoice(ref, attempt);
    final op = CancelableOperation.fromFuture(
        ref.read(playbackModelHelper).createPlaybackModel(
              context,
              channel,
              forcedPlaybackType: PlaybackType.tv,
              showPlaybackOptions: false,
              startPosition: Duration.zero,
              diagnosticAttempt: attempt,
            ));
    showPlaybackLoadingIndicator(context, channel, op);
    try {
      final model = await op.valueOrCancellation();
      if (!context.mounted || !owns() || _playbackLoadCancelled(op)) return;
      if (model is! TvPlaybackModel) {
        _showPlaybackError(context, unableToPlay: true);
        return;
      }
      await _playVideo(context,
          startPosition: Duration.zero,
          current: model.copyWith(channel: channel),
          ref: ref,
          cancelOperation: op,
          owns: owns,
          attempt: attempt);
    } finally {
      closePlaybackLoadingIndicator(op);
    }
  }
}

extension AudioModelAudioPlayback on AudioModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final audio = this;
    if (audio == null) return;
    await _playAudio(
      context,
      ref,
      () => _fetchAlbumQueue(audio.albumId ?? audio.parentId, ref),
      selected: audio,
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }
}

extension PlayQueueSource on PlaybackQueueSource? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final queueSource = this;
    if (queueSource == null) return;
    await _playAudio(
      context,
      ref,
      () => queueSource.fetchQueue(ref.read),
      source: queueSource,
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }
}

extension ArtistModelLatestTracksPlayback on ArtistModel? {
  Future<void> playLatestTracks(
    BuildContext context,
    WidgetRef ref, {
    AudioModel? startTrack,
    Duration? startPosition,
    bool showPlaybackOption = false,
    bool? shuffleEnabled,
  }) async {
    final artist = this;
    if (artist == null) return;

    if (shuffleEnabled != null) {
      ref
          .read(mediaPlaybackProvider.notifier)
          .update((s) => s.copyWith(shuffleEnabled: shuffleEnabled));
    }

    final queueSource =
        ArtistCatalogQueueSource(artistId: artist.id, limit: 300);
    await _playAudio(
      context,
      ref,
      () => queueSource.fetchQueue(ref.read),
      source: queueSource,
      selected: startTrack,
      shuffle: shuffleEnabled == true,
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }
}

extension AudioModelListPlayback on List<AudioModel> {
  Future<void> addToQueue(BuildContext context, WidgetRef ref) =>
      _addToAudioQueue(context, ref, () async => this);

  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    AudioModel? startTrack,
    PlaybackQueueSource? queueSource,
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    if (isEmpty) return;
    await _playAudio(
      context,
      ref,
      () async => cast<ItemBaseModel>().toList(),
      selected: startTrack,
      source: queueSource,
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }
}

extension AlbumModelInstantMixPlayback on AlbumModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final album = this;
    if (album == null) return;
    await _playAudio(
      context,
      ref,
      () => _fetchAlbumQueue(album.id, ref),
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }

  Future<void> addToQueue(BuildContext context, WidgetRef ref) async {
    final album = this;
    if (album == null) return;
    await _addToAudioQueue(context, ref, () => _fetchAlbumQueue(album.id, ref));
  }
}

extension AudioModelAddToQueue on AudioModel? {
  Future<void> addToQueue(BuildContext context, WidgetRef ref) async {
    final audio = this;
    if (audio == null) return;
    await _addToAudioQueue(context, ref, () async => [audio]);
  }
}

extension ArtistModelAddToQueue on ArtistModel? {
  Future<void> addToQueue(BuildContext context, WidgetRef ref) async {
    final artist = this;
    if (artist == null) return;

    final queueSource =
        ArtistCatalogQueueSource(artistId: artist.id, limit: 300);
    await _addToAudioQueue(context, ref, () => queueSource.fetchQueue(ref.read));
  }
}

Future<List<ItemBaseModel>> _fetchAlbumQueue(String? albumId, WidgetRef ref) async {
  if (albumId == null || albumId.isEmpty) return [];
  final response = await ref.read(jellyApiProvider).itemsGet(
        parentId: albumId,
        includeItemTypes: [BaseItemKind.audio],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: [
          ItemFields.primaryimageaspectratio,
          ItemFields.mediasources,
          ItemFields.mediastreams
        ],
        sortBy: [ItemSortBy.sortname, ItemSortBy.parentindexnumber],
        sortOrder: [SortOrder.ascending],
        limit: 200,
      );

  return response.body?.items.whereType<AudioModel>().toList() ?? [];
}

// Claim the tap before fetching a queue or a stream. A later tap, stop or
// sign-in invalidates preparation without stopping the current player.
bool Function() _reservePlaybackChoice(WidgetRef ref, PlaybackAttemptRef attempt) {
  final session = ref.read(capturedPlaybackReportingProvider).capture();
  final owns = ref.read(videoPlayerProvider.notifier).reservePlaybackChoice(attempt);
  return () => ref.context.mounted && session?.isCurrent != false && owns();
}

Future<void> _playAudio(
  BuildContext context,
  WidgetRef ref,
  Future<List<ItemBaseModel>> Function() fetch, {
  AudioModel? selected,
  PlaybackQueueSource? source,
  bool shuffle = false,
  Duration? startPosition,
  bool showPlaybackOption = false,
  bool showLoading = false,
}) async {
  if (!context.mounted || !ref.context.mounted) return;
  bool inRoom() => ref.read(videoPlayerProvider).syncPlayActive ||
      ref.read(playBackModel)?.serverManagedQueue == true;
  if (inRoom()) return;

  final player = ref.read(videoPlayerProvider.notifier);
  final attempt = PlaybackDiagnostics.instance.startAttempt();
  final owns = _reservePlaybackChoice(ref, attempt);
  CancelableOperation<void>? op;
  bool current() => context.mounted && owns() && !_playbackLoadCancelled(op) && !inRoom();

  Future<void> start() async {
    var queue = await fetch();
    if (!current()) return;
    var index = 0;
    if (selected != null) {
      index = queue.indexWhere((item) => item.libraryKey == selected.libraryKey);
      if (index < 0) {
        // The selected row may be beyond the album or artist page. Do not
        // substitute the first result or refill from an unrelated offset.
        queue = [selected];
        source = null;
        index = 0;
      }
    } else if (shuffle && queue.length > 1) {
      index = Random().nextInt(queue.length);
    }
    if (queue.isEmpty) {
      JmsSnack.show(context.localized.unableToPlayMedia, context: context);
      return;
    }

    final track = queue[index];
    final model = await ref.read(playbackModelHelper).createPlaybackModel(
          context,
          track,
          libraryQueue: queue,
          queueSource: source,
          showPlaybackOptions: showPlaybackOption,
          startPosition: startPosition,
          diagnosticAttempt: attempt,
        );
    if (!current()) return;
    if (model == null || model.item.id != track.id) {
      if (!showPlaybackOption || model != null) {
        JmsSnack.show(context.localized.unableToPlayMedia, context: context);
      }
      return;
    }
    final start = startPosition ?? await model.startDuration() ?? Duration.zero;
    if (!current()) return;
    closePlaybackLoadingIndicator(op);
    final loaded = await player.loadAudioPlaybackItem(
        model, queue, index, start, isCurrent: current);
    if (!current()) return;
    if (!loaded) {
      JmsSnack.show(context.localized.unableToPlayMedia, context: context);
    } else if (showLoading) {
      RefreshState.maybeOf(context)?.refresh();
    }
  }

  try {
    if (!showLoading) {
      await start();
      return;
    }
    final loading = CancelableOperation.fromFuture(start());
    op = loading;
    showPlaybackLoadingIndicator(context, null, loading);
    await loading.valueOrCancellation();
  } on Exception {
    if (current()) JmsSnack.show(context.localized.unableToPlayMedia, context: context);
  } finally {
    closePlaybackLoadingIndicator(op);
  }
}

Future<void> _addToAudioQueue(
  BuildContext context,
  WidgetRef ref,
  Future<List<ItemBaseModel>> Function() fetch,
) async {
  if (!context.mounted || !ref.context.mounted) return;
  final session = ref.read(capturedPlaybackReportingProvider).capture();
  final player = ref.read(videoPlayerProvider.notifier);
  final ownsTarget = player.captureQueueTarget();
  bool current() => context.mounted && ref.context.mounted && session?.isCurrent != false;
  if (!ownsTarget()) return;
  try {
    final queue = await fetch();
    if (!current() || !ownsTarget()) return;
    if (queue.isNotEmpty) {
      final added = await player.addToTemporaryQueue(queue);
      if (added && current()) {
        JmsSnack.show(context.localized.addedToQueue(queue.length), context: context);
      }
      return;
    }
  } on Exception {
    // Report the same localized failure as an empty catalog, without exposing a server reply.
  }
  if (current()) JmsSnack.show(context.localized.unableToPlayMedia, context: context);
}

extension ItemBaseModelExtensions on ItemBaseModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async =>
      switch (this) {
        PhotoAlbumModel album => album.play(context, ref),
        AlbumModel album => album.play(context, ref,
            startPosition: startPosition, showPlaybackOption: showPlaybackOption),
        AudioModel audio => audio.play(context, ref,
            startPosition: startPosition, showPlaybackOption: showPlaybackOption),
        ArtistModel artist => artist.playLatestTracks(context, ref,
            startPosition: startPosition, showPlaybackOption: showPlaybackOption),
        PlaylistModel playlist => playlist.play(
            context,
            ref,
            startPosition: startPosition,
            showPlaybackOption: showPlaybackOption,
          ),
        BookModel book => book.play(context, ref),
        ChannelModel channel => channel.play(context, ref),
        _ => _default(context, this, ref,
            startPosition: startPosition,
            showPlaybackOption: showPlaybackOption),
      };

  Future<void> _default(
    BuildContext context,
    ItemBaseModel? itemModel,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    if (itemModel == null) return;

    if (itemModel is EpisodeModel && startPosition == null) {
      final cursor = ref.read(rewatchProvider)[itemModel.parentId];
      if (cursor != null && cursor.episodeId == itemModel.id) {
        startPosition = cursor.position;
      }
    }
    if (startPosition == null && (itemModel is MovieModel || itemModel is EpisodeModel) &&
        !ref.read(incognitoProvider)) {
      startPosition = smartRewind(
        position: itemModel.userData.playBackPosition,
        seconds: ref.read(rewindSettingProvider),
        lastPlayed: itemModel.userData.lastPlayed,
        now: DateTime.now(),
      );
    }
    final attempt = PlaybackDiagnostics.instance.startAttempt();
    final owns = _reservePlaybackChoice(ref, attempt);
    final op = CancelableOperation.fromFuture(
        ref.read(playbackModelHelper).createPlaybackModel(
              context,
              itemModel,
              showPlaybackOptions: showPlaybackOption,
              startPosition: startPosition,
              diagnosticAttempt: attempt,
            ));

    showPlaybackLoadingIndicator(context, itemModel, op);

    final model = await op.valueOrCancellation(null);
    if (!context.mounted || !owns() || _playbackLoadCancelled(op)) {
      closePlaybackLoadingIndicator(op);
      PlaybackDiagnostics.instance.record(attempt, PlaybackStage.lifecycle,
          cancelled: true, detail: 'loading_cancelled');
      return;
    }
    if (model == null) {
      closePlaybackLoadingIndicator(op);
      if (!showPlaybackOption) _showPlaybackError(context, unableToPlay: true);
      return;
    }

    var current = model;
    if (model.item is EpisodeModel && model.reportingScope?.isOwned == true) {
      final episode = model.item as EpisodeModel;
      final controller = ref.read(rewatchProvider.notifier);
      final progress = ref.read(rewatchProvider)[episode.parentId];
      final active = progress != null && progress.includes(episode);
      final offer = progress == null && controller.enabled && shouldOfferRewatch(episode, model.queue);
      if (active || offer) {
        var season = progress?.season;
        var onlyEpisode = false;
        if (offer) {
          closePlaybackLoadingIndicator(op);
          final choice = await showRewatchSheet(context, [episode], replaying: episode);
          if (choice == null || !context.mounted || !owns() || model.reportingScope?.isOwned != true ||
              !identical(ref.read(rewatchProvider.notifier), controller)) {
            model.dispose();
            return;
          }
          onlyEpisode = choice.onlyEpisode;
          season = choice.wholeSeries ? null : episode.season;
          if (!onlyEpisode) {
            await controller.start(episode, wholeSeries: choice.wholeSeries);
          }
          startPosition = Duration.zero;
        }
        final queue = onlyEpisode ? [episode] : rewatchEpisodes(model.queue, episode.parentId!, season: season);
        if (queue.any((item) => item.id == episode.id)) {
          current = model.updatePlaybackQueue(PlaybackQueueState.fromQueue(
            queue,
            initialItemId: episode.id,
            rewatchSeriesId: onlyEpisode ? null : episode.parentId,
          ));
        }
      }
    }
    await _playVideo(context,
        startPosition: startPosition,
        current: current,
        ref: ref,
        cancelOperation: op,
        owns: owns,
        attempt: attempt);
  }
}

extension ItemBaseModelsBooleans on List<ItemBaseModel> {
  Future<void> playLibraryItems(BuildContext context, WidgetRef ref,
      {bool shuffle = false}) async {
    if (isEmpty) return;

    final attempt = PlaybackDiagnostics.instance.startAttempt();
    final owns = _reservePlaybackChoice(ref, attempt);
    late final CancelableOperation<PlaybackModel?> op;
    bool current() => context.mounted && owns() && !_playbackLoadCancelled(op);
    op = CancelableOperation.fromFuture(Future<PlaybackModel?>(() async {
      if (!current()) return null;
      List<List<ItemBaseModel>> newList =
          await Future.wait(map((element) async {
        switch (element.type) {
          case FladderItemType.series:
            return await ref
                .read(jellyApiProvider)
                .fetchEpisodeFromShow(seriesId: element.id);
          default:
            return [element];
        }
      }));

      if (!current()) return null;
      final expandedList = newList
          .expand((element) => element)
          .where((element) => element.playAble)
          .toList()
          .uniqueBy((item) => item.id);
      if (shuffle) expandedList.shuffle();

      return ref.read(playbackModelHelper).createPlaybackModel(
            context,
            expandedList.firstOrNull,
            libraryQueue: expandedList,
            diagnosticAttempt: attempt,
          );
    }));

    showPlaybackLoadingIndicator(context, null, op);
    try {
      final model = await op.valueOrCancellation();
      if (!current()) return;
      await _playVideo(context,
          ref: ref, current: model, cancelOperation: op, owns: owns, attempt: attempt);
      if (current()) RefreshState.maybeOf(context)?.refresh();
    } finally {
      closePlaybackLoadingIndicator(op);
    }
  }

  Future<void> playMusicItems(BuildContext context, WidgetRef ref,
      {bool shuffle = false}) async {
    if (isEmpty) return;

    await _playAudio(context, ref, () async {
      final newList = await Future.wait(map((element) async {
        switch (element) {
          case AudioModel audio:
            return <ItemBaseModel>[audio];
          case AlbumModel album:
            return await _fetchAlbumQueue(album.id, ref);
          case ArtistModel artist:
            return await ArtistCatalogQueueSource(
                    artistId: artist.id, limit: 300)
                .fetchQueue(ref.read);
          default:
            return const <ItemBaseModel>[];
        }
      }));

      final expandedList = newList
          .expand((element) => element)
          .whereType<AudioModel>()
          .cast<ItemBaseModel>()
          .toList()
          .uniqueBy((item) => item.libraryKey);

      if (shuffle) {
        expandedList.shuffle();
      }
      return expandedList;
    }, showLoading: true);
  }
}

final _playbackLoadingRoutes = Expando<DialogRoute<void>>();
// The metadata operation may already be complete while its player is opening.
final _cancelledPlaybackLoads = Expando<bool>();

bool _playbackLoadCancelled(CancelableOperation? op) =>
    op != null && (op.isCanceled || _cancelledPlaybackLoads[op] == true);

@visibleForTesting
Future<void> showPlaybackLoadingIndicator(
    BuildContext context, ItemBaseModel? item, CancelableOperation op) async {
  if (!context.mounted) return;
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    barrierDismissible: false,
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (context) => _LoadIndicatorCancelable(op: op, item: item),
  );
  _playbackLoadingRoutes[op] = route;
  try {
    await navigator.push(route);
  } finally {
    if (identical(_playbackLoadingRoutes[op], route)) {
      _playbackLoadingRoutes[op] = null;
      // The system Back button can dismiss the route while the metadata
      // operation is already complete and a start position is still pending.
      _cancelledPlaybackLoads[op] = true;
      await op.cancel();
    }
  }
}

@visibleForTesting
void closePlaybackLoadingIndicator(CancelableOperation? op) {
  if (op == null) return;
  final route = _playbackLoadingRoutes[op];
  _playbackLoadingRoutes[op] = null;
  // A diagnostic dialog may be on top. Remove only this operation's loader.
  if (route != null) {
    route.navigator?.removeRoute(route);
  }
}

class _LoadIndicatorCancelable extends StatelessWidget {
  final ItemBaseModel? item;
  final CancelableOperation op;
  const _LoadIndicatorCancelable({required this.op, this.item});

  @override
  Widget build(BuildContext context) {
    final radius = const BorderRadius.all(Radius.circular(4));
    final compact = MediaQuery.sizeOf(context).width < 420 ||
        MediaQuery.textScalerOf(context).scale(14) >= 21;

    return Dialog(
      insetPadding: compact
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
          : null,
      constraints: const BoxConstraints(
        maxWidth: 450,
        maxHeight: 500,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisSize: MainAxisSize.max,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: 16,
          children: [
            Expanded(
              child: Row(
                spacing: 16,
                children: [
                  if (!compact && item != null)
                    Flexible(
                      child: Container(
                        decoration: JmsTheme.defaultPosterDecoration,
                        clipBehavior: Clip.hardEdge,
                        height: 175,
                        child: AspectRatio(
                          aspectRatio: 0.7,
                          child: SquareProgressIndicator(
                            color: Theme.of(context).colorScheme.primary,
                            strokeCap: StrokeCap.round,
                            strokeWidth: 8,
                            child: Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: radius,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainer,
                                ),
                                foregroundDecoration: BoxDecoration(
                                  borderRadius: radius,
                                  border: Border.all(
                                      width: 1,
                                      color: Colors.white.withAlpha(45)),
                                ),
                                clipBehavior: Clip.hardEdge,
                                child: JmsImage(
                                  image: item!.getPosters?.primary,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  else if (!compact)
                    SquareProgressIndicator(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.start,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          if (compact) const LinearProgressIndicator(),
                          Text(
                            context.localized.loading,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          if (item != null) ...[
                            Text(
                              item!.title,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                          TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(48, 48),
                              visualDensity: VisualDensity.standard,
                            ),
                            onPressed: () {
                              if (context.mounted) {
                                showPlaybackDiagnostics(context);
                              }
                            },
                            child: Text(context.localized.jmsPlaybackDiagnostics),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad)
              IconButton(
                tooltip: context.localized.close,
                onPressed: () {
                  _cancelledPlaybackLoads[op] = true;
                  try {
                    op.cancel();
                  } catch (_) {}
                  closePlaybackLoadingIndicator(op);
                },
                icon: const Icon(IconsaxPlusLinear.close_square),
              ),
          ],
        ),
      ),
    );
  }
}

void _showPlaybackError(BuildContext context, {bool unableToPlay = false}) {
  if (!context.mounted) return;
  final message = unableToPlay
      ? context.localized.unableToPlayMedia
      : context.localized.errorOpeningMedia;
  JmsSnack.show(message,
      context: context, actionLabel: context.localized.jmsPlaybackDiagnostics,
      onActionPressed: () {
    if (context.mounted) showPlaybackDiagnostics(context);
  });
}

Future<void> _playVideo(
  BuildContext context, {
  required PlaybackModel? current,
  Duration? startPosition,
  required WidgetRef ref,
  required CancelableOperation cancelOperation,
  required bool Function() owns,
  required PlaybackAttemptRef attempt,
}) async {
  final diagnostics = PlaybackDiagnostics.instance;
  bool invalid() => !context.mounted || !owns() || _playbackLoadCancelled(cancelOperation);
  if (invalid()) {
    closePlaybackLoadingIndicator(cancelOperation);
    diagnostics.record(attempt, PlaybackStage.lifecycle,
        cancelled: true, detail: 'loading_cancelled');
    return;
  }
  final player = ref.read(videoPlayerProvider.notifier);
  void closeLoading() => closePlaybackLoadingIndicator(cancelOperation);

  bool cancelled() {
    if (!invalid()) {
      return false;
    }
    diagnostics.record(attempt, PlaybackStage.lifecycle,
        cancelled: true, detail: 'loading_cancelled');
    return true;
  }

  if (current == null) {
    diagnostics.record(attempt, PlaybackStage.streamSelection,
        event: PlaybackEvent.failed, detail: 'missing_playback_model');
    closeLoading();
    _showPlaybackError(context, unableToPlay: true);
    return;
  }

  if (cancelled()) return;
  var stage = PlaybackStage.resume;
  var step = 'start_position';
  try {
    diagnostics.record(attempt, stage,
        event: PlaybackEvent.started, detail: step);
    final actualStartPosition =
        startPosition ?? await current.startDuration() ?? Duration.zero;
    diagnostics.record(attempt, stage,
        event: PlaybackEvent.succeeded, detail: step);
    if (cancelled()) return;
    stage = PlaybackStage.mediaOpen;
    step = 'load_playback';
    final loadedCorrectly = await player.loadPlaybackItem(
      current,
      actualStartPosition,
      diagnosticAttempt: attempt,
      isCurrent: () => !cancelled(),
    );

    if (!loadedCorrectly) {
      closeLoading();
      if (cancelled() || !player.isPlaybackAttemptCurrent(attempt)) return;
      _showPlaybackError(context);
      return;
    }
  } catch (error) {
    diagnostics.record(attempt, stage,
        event: PlaybackEvent.failed,
        errorClass: error.runtimeType.toString(),
        detail: step);
    if (cancelled()) return;
    closeLoading();
    _showPlaybackError(context);
    return;
  } finally {
    if (invalid()) {
      closeLoading();
      await player.cancelPlaybackAttempt(attempt, current);
    }
  }

  bool currentAttempt() =>
      !cancelled() && player.isPlaybackAttemptCurrent(attempt);
  if (!currentAttempt()) {
    closeLoading();
    return;
  }
  closeLoading();
  if (!currentAttempt()) return;

  try {
    await player.openPlaybackAttempt(context, attempt,
        isCurrent: currentAttempt);
  } catch (error) {
    diagnostics.record(attempt, PlaybackStage.lifecycle,
        event: PlaybackEvent.failed,
        errorClass: error.runtimeType.toString(),
        detail: 'open_player_route');
    _showPlaybackError(context);
    return;
  }
  if (!currentAttempt()) return;
  if (AdaptiveLayout.of(context).isDesktop &&
      defaultTargetPlatform != TargetPlatform.macOS) {
    fullScreenHelper.closeFullScreen(ref);
  }

  if (context.mounted) {
    if (cancelled()) return;
    await context.refreshData();
  }
}
