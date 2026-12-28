import 'package:material_ui/material_ui.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/artist_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/items/season_model.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/models/syncing/download_stream.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/sync/background_download_provider.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/screens/syncing/widgets/download_options.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/widgets/shared/icon_button_await.dart';
import 'package:jms/util/size_formatting.dart';

// The swipe action and the details panel must ask the same question. A
// playlist is a reference list, not an owner of all its shared tracks.
Future<bool> confirmOfflineRemoval(
  BuildContext context,
  WidgetRef ref,
  SyncedItem item, {
  bool filesOnly = false,
  DownloadTask? task,
}) async {
  final session = ref.read(downloadSessionProvider);
  if (!session.owns(ref, item.userId)) return false;
  final model = item.itemModel;
  final playlist = !filesOnly && model is PlaylistModel;
  final l = context.localized;
  final dPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
  final choice = await showDialog<bool>(
    context: context,
    builder: (dialog) {
      final colors = Theme.of(dialog).colorScheme;
      return AlertDialog(
        scrollable: true,
        title: Text(
          filesOnly
              ? l.syncRemoveDataTitle
              : playlist
              ? l.syncPlaylistDeleteTitle
              : l.syncDeleteItemTitle,
        ),
        content: Text(
          filesOnly
              ? l.syncRemoveDataDesc
              : playlist
              ? l.syncPlaylistDeleteContent
              : l.syncDeleteItemDesc(model?.detailedName(l) ?? item.id),
        ),
        actions: [
          ElevatedButton(autofocus: dPad, onPressed: () => Navigator.of(dialog).pop(), child: Text(l.cancel)),
          if (playlist)
            ElevatedButton(onPressed: () => Navigator.of(dialog).pop(false), child: Text(l.syncPlaylistKeepTracks)),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.errorContainer,
              foregroundColor: colors.onErrorContainer,
            ),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(playlist ? l.syncPlaylistRemoveTracks : l.delete),
          ),
        ],
      );
    },
  );
  if (choice == null || !context.mounted || !session.owns(ref, item.userId)) return false;
  final downloads = ref.read(syncProvider.notifier);
  if (filesOnly) {
    await downloads.deleteFullSyncFiles(item, task);
    return true;
  }
  if (playlist) return downloads.removePlaylistSync(context, item, removeLinkedItems: choice);
  return downloads.removeSync(context, item);
}

class RemoveOfflineFileButton extends ConsumerWidget {
  const RemoveOfflineFileButton({required this.item, this.task, super.key});

  final SyncedItem item;
  final DownloadTask? task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(downloadSessionProvider);
    return Tooltip(
      message: context.localized.syncRemoveDataTitle,
      child: IconButtonAwait(
        color: Theme.of(context).colorScheme.error,
        onPressed: () async {
          await confirmOfflineRemoval(context, ref, item, filesOnly: true, task: task);
        },
        icon: const Icon(IconsaxPlusLinear.trash),
      ),
    );
  }
}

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
      decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(10)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label ?? status.name(context),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold, color: colors.onSurface),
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
                    duration: InterfaceMotion.of(context, quick: true),
                    curve: Curves.easeInOut,
                    tween: Tween<double>(begin: 0, end: downloadProgress),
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
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.75),
                ),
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
  const SyncSubtitle({required this.syncItem, this.children = const [], super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baseItem = syncItem.itemModel;
    final syncStatus = ref.watch(
      syncDownloadStatusProvider(syncItem, children).select((value) => value?.status ?? TaskStatus.notFound),
    );
    final l = context.localized;
    String count<T>(String label) {
      var total = 0, saved = 0;
      for (final item in children) {
        if (item.itemModel is! T) continue;
        total++;
        if (ref.watch(syncFileLengthProvider(item).select((size) => size != null))) saved++;
      }
      return '$label: $total | ${l.syncStatusSynced}: $saved';
    }

    final label = switch (baseItem) {
      SeasonModel _ => count<EpisodeModel>(l.episode(2)),
      SeriesModel _ =>
        '${l.season(2)}: ${children.where((row) => row.itemModel is SeasonModel).length}\n${count<EpisodeModel>(l.episode(2))}',
      ArtistModel _ =>
        '${l.musicAlbum(2)}: ${children.where((row) => row.itemModel is AlbumModel).length}\n${count<AudioModel>(l.audio(2))}',
      AlbumModel _ || PlaylistModel _ => count<AudioModel>(l.audio(2)),
      PhotoAlbumModel _ => count<PhotoModel>(l.mediaTypePhoto(2)),
      _ => syncStatus.name(context),
    };
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: Color.alphaBlend(syncStatus.color(context).withValues(alpha: 0.15), colors.surface),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Material(
        color: Colors.transparent,
        textStyle: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold, color: colors.onSurface),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), child: Text(label)),
      ),
    );
  }
}
