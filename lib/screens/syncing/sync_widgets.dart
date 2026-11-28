import 'package:material_ui/material_ui.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:fladder/models/items/album_model.dart';
import 'package:fladder/models/items/artist_model.dart';
import 'package:fladder/models/items/audio_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/photos_model.dart';
import 'package:fladder/models/items/playlist_model.dart';
import 'package:fladder/models/items/season_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/syncing/download_stream.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/sync/background_download_provider.dart';
import 'package:fladder/providers/sync/sync_provider_helpers.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/size_formatting.dart';

class SyncMediaRow extends StatelessWidget {
  const SyncMediaRow({super.key, required this.poster, required this.information, required this.actions});

  final Widget poster;
  final Widget information;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep room for a readable title beside the artwork and trailing controls.
        final minimumTextWidth = MediaQuery.textScalerOf(context).scale(16) * 7;
        final compact = constraints.maxWidth - 190 < minimumTextWidth;
        return Row(
          spacing: compact ? 12 : 16,
          children: [
            if (compact)
              SizedBox(
                width: (constraints.maxWidth * 0.23).clamp(48.0, 80.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    FittedBox(fit: BoxFit.scaleDown, child: poster),
                    ...actions,
                  ],
                ),
              )
            else
              poster,
            Expanded(child: information),
            if (!compact) ...actions,
          ],
        );
      },
    );
  }
}

class SyncSizeLabel extends ConsumerWidget {
  const SyncSizeLabel({super.key, required this.item, required this.children, required this.status});

  final SyncedItem item;
  final List<SyncedItem> children;
  final TaskStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = ref.watch(syncSizeProvider(item, children));
    if (size == null || size == 0) return const SizedBox.shrink();
    return SyncLabel(label: context.localized.totalSize(size.byteFormat!), status: status);
  }
}

class SyncLabel extends ConsumerWidget {
  final String? label;
  final TaskStatus status;
  const SyncLabel({this.label, required this.status, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final fill = Color.alphaBlend(status.color(context).withValues(alpha: 0.15), colors.surface);
    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label ?? status.name(context),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colors.onSurface,
              ),
        ),
      ),
    );
  }
}

class SyncProgressBar extends ConsumerWidget {
  final SyncedItem item;
  final DownloadStream task;
  const SyncProgressBar({required this.item, required this.task, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloadStatus = task.status;
    final downloadProgress = task.progress;
    final downloadSpeed = task.downloadSpeed;
    final downloadTask = task.task;

    if (!task.hasDownload) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IgnorePointer(
          child: Row(
            spacing: 8,
            children: [
              Text(downloadStatus.name(context)),
              if (downloadSpeed.isNotEmpty) Opacity(opacity: 0.45, child: Text("($downloadSpeed)")),
            ],
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            if (downloadProgress >= 0 && downloadStatus != TaskStatus.enqueued) ...[
              Flexible(
                child: IgnorePointer(
                  child: TweenAnimationBuilder(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    tween: Tween<double>(
                      begin: 0,
                      end: downloadProgress,
                    ),
                    builder: (context, value, child) => LinearProgressIndicator(
                      minHeight: 8,
                      value: value,
                      color: downloadStatus.color(context),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              Text(
                "${(downloadProgress * 100).toStringAsFixed(0)}%",
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.75)),
              ),
            ],
            if (downloadTask != null) ...{
              if (downloadStatus == TaskStatus.running)
                IconButton(
                  onPressed: () => ref.read(backgroundDownloaderProvider).pause(downloadTask),
                  icon: const Icon(IconsaxPlusBold.pause),
                ),
              if (downloadStatus != TaskStatus.running)
                IconButton(
                  tooltip: context.localized.cancel,
                  onPressed: () {
                    final downloads = ref.read(syncProvider.notifier);
                    if (downloadStatus == TaskStatus.paused) {
                      downloads.deleteFullSyncFiles(item, downloadTask);
                    } else {
                      downloads.cancelSyncTasks([downloadTask]);
                    }
                  },
                  icon: const Icon(IconsaxPlusBold.stop),
                ),
              if (downloadStatus == TaskStatus.paused)
                IconButton(
                  onPressed: () => ref.read(backgroundDownloaderProvider).resume(downloadTask),
                  icon: const Icon(IconsaxPlusBold.play),
                ),
            },
          ],
        ),
        const SizedBox(width: 6),
      ],
    );
  }
}

class SyncSubtitle extends ConsumerWidget {
  final SyncedItem syncItem;
  final List<SyncedItem> children;
  const SyncSubtitle({
    required this.syncItem,
    this.children = const [],
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baseItem = syncItem.itemModel;
    final syncStatus = ref
        .watch(syncDownloadStatusProvider(syncItem, children).select((value) => value?.status ?? TaskStatus.notFound));
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: Color.alphaBlend(syncStatus.color(context).withValues(alpha: 0.15), colors.surface),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Material(
        color: Colors.transparent,
        textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold, color: colors.onSurface),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: switch (baseItem) {
            SeasonModel _ => Builder(
                builder: (context) {
                  final itemBaseModels = children.map((e) => e.itemModel);
                  final episodes = itemBaseModels.whereType<EpisodeModel>().length;
                  return Text(
                    [
                      "${context.localized.episode(2)}: $episodes | ${context.localized.syncStatusSynced}: ${children.where((element) => element.videoFile.existsSync()).length}"
                    ].join('\n'),
                  );
                },
              ),
            SeriesModel _ => Builder(
                builder: (context) {
                  final itemBaseModels = children.map((e) => e.itemModel);
                  final seasons = itemBaseModels.whereType<SeasonModel>().length;
                  final episodes = itemBaseModels.whereType<EpisodeModel>().length;
                  return Text(
                    [
                      "${context.localized.season(2)}: $seasons",
                      "${context.localized.episode(2)}: $episodes | ${context.localized.syncStatusSynced}: ${children.where((element) => element.videoFile.existsSync()).length}"
                    ].join('\n'),
                  );
                },
              ),
            ArtistModel _ => Builder(
                builder: (context) {
                  final itemBaseModels = children.map((e) => e.itemModel);
                  final albums = itemBaseModels.whereType<AlbumModel>().length;
                  final tracks = itemBaseModels.whereType<AudioModel>().length;
                  final syncedTracks = children
                      .where((element) => element.itemModel is AudioModel && element.videoFile.existsSync())
                      .length;
                  return Text(
                    [
                      '${context.localized.musicAlbum(2)}: $albums',
                      '${context.localized.audio(2)}: $tracks | ${context.localized.syncStatusSynced}: $syncedTracks',
                    ].join('\n'),
                  );
                },
              ),
            AlbumModel _ => Builder(
                builder: (context) {
                  final tracks = children.where((element) => element.itemModel is AudioModel).length;
                  final syncedTracks = children
                      .where((element) => element.itemModel is AudioModel && element.videoFile.existsSync())
                      .length;
                  return Text(
                    '${context.localized.audio(2)}: $tracks | ${context.localized.syncStatusSynced}: $syncedTracks',
                  );
                },
              ),
            PlaylistModel _ => Builder(
                builder: (context) {
                  final totalTracks = children.where((element) => element.itemModel is AudioModel).length;
                  final syncedTracks = children
                      .where((element) => element.itemModel is AudioModel && element.videoFile.existsSync())
                      .length;
                  return Text(
                    '${context.localized.audio(2)}: $totalTracks | ${context.localized.syncStatusSynced}: $syncedTracks',
                  );
                },
              ),
            PhotoAlbumModel _ => Builder(
                builder: (context) {
                  final photos = children.where((element) => element.itemModel is PhotoModel).toList();
                  final syncedPhotos = photos.where((element) => element.videoFile.existsSync()).length;
                  return Text(
                    '${context.localized.mediaTypePhoto(2)}: ${photos.length} | ${context.localized.syncStatusSynced}: $syncedPhotos',
                  );
                },
              ),
            _ => Text(syncStatus.name(context)),
          },
        ),
      ),
    );
  }
}
