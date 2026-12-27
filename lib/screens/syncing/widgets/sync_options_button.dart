import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/sync/background_download_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/screens/syncing/widgets/download_options.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/refresh_state.dart';
import 'package:jms/widgets/shared/filled_button_await.dart';

class SyncOptionsButton extends ConsumerWidget {
  final SyncedItem syncedItem;
  final List<SyncedItem> children;
  const SyncOptionsButton({required this.syncedItem, required this.children, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(downloadSessionProvider);
    bool current() => session.owns(ref, syncedItem.userId);
    return PopupMenuButton<void>(
      itemBuilder: (context) {
        if (!current()) return [];
        final pending = <SyncedItem>[];
        final local = <SyncedItem>[];
        final running = <DownloadTask>[];
        final paused = <DownloadTask>[];
        final active = <DownloadTask>[];
        for (final item in children) {
          if (item.userId != syncedItem.userId) continue;
          // Read the filesystem just once per child and only when opening the menu.
          if (item.videoFile.existsSync()) {
            if (item.hasVideoFile) local.add(item);
            continue;
          }
          final stream = ref.read(downloadTasksProvider(item.id));
          if ((item.itemModel?.syncAble == true || item.hasVideoFile) &&
              const {TaskStatus.notFound, TaskStatus.failed}.contains(stream.status)) {
            pending.add(item);
          }
          final task = stream.task;
          if (task == null) continue;
          if (stream.status == TaskStatus.running) running.add(task);
          if (stream.status == TaskStatus.paused) paused.add(task);
          if (const {TaskStatus.running, TaskStatus.paused, TaskStatus.enqueued}.contains(stream.status)) {
            active.add(task);
          }
        }
        final text = context.localized;
        PopupMenuItem<void> action(IconData icon, String label, VoidCallback? run, {Widget? trailing}) {
          return PopupMenuItem<void>(
            enabled: run != null,
            onTap: () {
              if (current()) run?.call();
            },
            child: Row(
              spacing: 12,
              children: [
                Icon(icon),
                Expanded(child: Text(label)),
                if (trailing != null) trailing,
              ],
            ),
          );
        }

        Future<void> confirm(List<SyncedItem> items, {bool delete = false, DownloadOptions? options}) async {
          if (items.isEmpty || !current()) return;
          final name = syncedItem.itemModel?.name ?? '';
          await showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (dialog) => AlertDialog(
              title: Text(delete ? text.syncDeleteAllItemsTitle(name) : text.syncAllItemsTitle(name)),
              content: Text(
                delete ? text.syncDeleteAllItemsDesc(name, items.length) : text.syncAllItemsDesc(name, items.length),
              ),
              scrollable: true,
              actions: [
                ElevatedButton(onPressed: () => Navigator.of(dialog).pop(), child: Text(text.cancel)),
                FilledButtonAwait(
                  style: delete
                      ? FilledButton.styleFrom(
                          backgroundColor: Theme.of(dialog).colorScheme.errorContainer,
                          foregroundColor: Theme.of(dialog).colorScheme.onErrorContainer,
                        )
                      : null,
                  onPressed: () async {
                    if (!current()) {
                      Navigator.of(dialog).pop();
                      return;
                    }
                    final downloads = ref.read(syncProvider.notifier);
                    if (delete) {
                      await Future.wait(items.map((item) => downloads.deleteFullSyncFiles(item, null)));
                      if (dialog.mounted && ModalRoute.isCurrentOf(dialog) == true) Navigator.of(dialog).pop();
                    } else {
                      Navigator.of(dialog).pop();
                      await downloads.queueDownloads(
                        items,
                        transcodeModel: options?.video,
                        musicTranscodeModel: options?.music,
                      );
                    }
                  },
                  child: Text(delete ? text.delete : text.sync),
                ),
              ],
            ),
          );
        }

        return [
          action(IconsaxPlusLinear.arrow_right, text.showDetails, () {
            syncedItem.itemModel?.navigateTo(context);
            context.maybePop();
          }),
          action(IconsaxPlusLinear.refresh_2, text.refreshMetadata, () => context.refreshData()),
          if (children.isNotEmpty) ...[
            const PopupMenuDivider(),
            action(
              IconsaxPlusLinear.cloud_add,
              text.syncAllFiles,
              pending.isEmpty ? null : () => confirm(pending),
              trailing: IconButton(
                tooltip: text.qualityOptionsTitle,
                onPressed: pending.isEmpty
                    ? null
                    : () async {
                        if (!current()) return;
                        final options = await chooseDownloadOptions(
                          context,
                          ref,
                          music: pending.every((item) => item.itemModel is AudioModel),
                        );
                        if (options != null) await confirm(pending, options: options);
                      },
                icon: const Icon(Icons.more_vert_rounded),
              ),
            ),
            action(
              IconsaxPlusLinear.trash,
              text.syncDeleteAll,
              local.isEmpty ? null : () => confirm(local, delete: true),
            ),
            const PopupMenuDivider(),
            action(
              IconsaxPlusLinear.play,
              text.syncResumeAll,
              paused.isEmpty ? null : () => ref.read(backgroundDownloaderProvider).resumeAll(tasks: paused),
            ),
            action(
              IconsaxPlusLinear.pause,
              text.syncPauseAll,
              running.isEmpty ? null : () => ref.read(backgroundDownloaderProvider).pauseAll(tasks: running),
            ),
            action(
              IconsaxPlusLinear.stop,
              text.syncStopAll,
              active.isEmpty ? null : () => ref.read(syncProvider.notifier).cancelSyncTasks(active),
            ),
          ],
        ];
      },
    );
  }
}
