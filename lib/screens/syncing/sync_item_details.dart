import 'package:material_ui/material_ui.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/screens/shared/adaptive_dialog.dart';
import 'package:jms/screens/syncing/widgets/download_options.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/media/poster_widget.dart';
import 'package:jms/screens/syncing/sync_child_item.dart';
import 'package:jms/screens/syncing/sync_widgets.dart';
import 'package:jms/screens/syncing/widgets/sync_file_button.dart';
import 'package:jms/screens/syncing/widgets/sync_item_poster.dart';
import 'package:jms/screens/syncing/widgets/sync_options_button.dart';
import 'package:jms/screens/syncing/widgets/sync_progress_builder.dart';
import 'package:jms/screens/syncing/widgets/sync_status_overlay.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/refresh_state.dart';
import 'package:jms/widgets/shared/alert_content.dart';
import 'package:jms/widgets/shared/pull_to_refresh.dart';

Future<void> showSyncItemDetails(BuildContext context, SyncedItem syncItem, WidgetRef ref) async {
  await showDialogAdaptive(
    context: context,
    builder: (context) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: SyncItemDetails(syncItem: syncItem),
    ),
  );
  context.refreshData();
}

class SyncItemDetails extends ConsumerStatefulWidget {
  final SyncedItem syncItem;
  const SyncItemDetails({required this.syncItem, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SyncItemDetailsState();
}

final _syncDetailsRow = StreamProvider.autoDispose.family<SyncedItem?, String>(
  (ref, id) => ref.watch(syncProvider.notifier).watchItem(id),
);

class _SyncItemDetailsState extends ConsumerState<SyncItemDetails> {
  late SyncedItem _selectedItem = widget.syncItem;
  late final _session = ref.read(downloadSessionProvider);

  bool current(SyncedItem row) => mounted && row.id == _selectedItem.id && _session.owns(ref, row.userId);

  @override
  Widget build(BuildContext context) {
    if (!identical(_session, ref.watch(downloadSessionProvider)) || !current(_selectedItem)) {
      return const Center(child: CloseButton());
    }
    final syncedItem = ref.watch(_syncDetailsRow(_selectedItem.id)).value ?? _selectedItem;
    final baseItem = syncedItem.itemModel;
    final hasFile = ref.watch(syncFileLengthProvider(syncedItem)) != null;
    final posterScale = ref.watch(clientSettingsProvider.select((value) => value.posterSize));
    final downloadTask = ref.watch(downloadTasksProvider(syncedItem.id));
    final syncedChildren = ref.watch(syncedChildrenProvider(syncedItem));
    final nestedChildren = ref.watch(syncedNestedChildrenProvider(syncedItem));
    final canDeleteSyncedItem =
        syncedItem.parentId == null ||
        baseItem?.type == FladderItemType.musicAlbum ||
        baseItem?.type == FladderItemType.audio;
    return PullToRefresh(
      refreshOnStart: false,
      onRefresh: () async {
        try {
          final updated = await ref.read(syncProvider.notifier).refreshSyncItem(syncedItem);
          if (!current(syncedItem)) return;
          setState(() => _selectedItem = updated);
          ref.invalidate(_syncDetailsRow(updated.id));
          ref.invalidate(syncedChildrenProvider);
          ref.invalidate(syncedNestedChildrenProvider);
        } catch (_) {
          if (!current(syncedItem)) return;
          JmsSnack.show(context.localized.unableToSyncItem(baseItem?.name ?? syncedItem.id), context: context);
        }
      },
      child: (context) => Padding(
        padding: const EdgeInsets.all(12.0),
        child: SyncStatusOverlay(
          syncedItem: syncedItem,
          child: switch (syncedChildren) {
            AsyncValue<List<SyncedItem>>(value: final children) => ActionContent(
              padding: EdgeInsets.zero,
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Card(
                          elevation: 1,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(baseItem?.type.label(context.localized) ?? ''),
                          ),
                        ),
                        Text(context.localized.navigationSync, style: Theme.of(context).textTheme.titleMedium),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                    icon: const Icon(IconsaxPlusBold.close_circle),
                  ),
                ],
              ),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: 1 + (children?.length ?? 0),
                itemBuilder: (context, index) {
                  if (index != 0) {
                    final row = children![index - 1];
                    return ChildSyncWidget(key: ValueKey((row.id, index)), syncedChild: row);
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (syncedItem.syncing && !syncedItem.markedForDelete)
                        Semantics(
                          container: true,
                          child: LinearProgressIndicator(semanticsLabel: context.localized.syncOverlaySyncing),
                        ),
                      if (baseItem != null) ...{
                        SyncMediaRow(
                          poster: SyncItemPoster(
                            item: syncedItem,
                            child: SizedBox(
                              height: AdaptiveLayout.poster(context).size * posterScale * 0.6,
                              child: IgnorePointer(
                                child: MediaQuery.withClampedTextScaling(
                                  maxScaleFactor: 1,
                                  child: PosterWidget(aspectRatio: 0.70, poster: baseItem, underTitle: false),
                                ),
                              ),
                            ),
                          ),
                          information: switch (nestedChildren) {
                            AsyncValue<List<SyncedItem>>(:final value) => Builder(
                              builder: (context) {
                                final nestedChildren = value ?? [];
                                return SyncProgressBuilder(
                                  item: syncedItem,
                                  children: nestedChildren,
                                  builder: (context, combinedStream) {
                                    return Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 4,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            baseItem.detailedName(context.localized) ?? "",
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context).textTheme.titleMedium,
                                          ),
                                        ),
                                        Flexible(
                                          child: SyncSubtitle(syncItem: syncedItem, children: nestedChildren),
                                        ),
                                        Flexible(
                                          child: SyncSizeLabel(
                                            item: syncedItem,
                                            children: nestedChildren,
                                            status: combinedStream?.status ?? TaskStatus.notFound,
                                          ),
                                        ),
                                        if (combinedStream != null && combinedStream.hasDownload == true)
                                          SyncProgressBar(item: syncedItem, task: combinedStream),
                                      ],
                                    );
                                  },
                                );
                              },
                            ),
                          },
                          actions: [
                            if (syncedItem.hasVideoFile && !hasFile && !downloadTask.hasDownload)
                              SyncFileButton(syncedItem: syncedItem)
                            else if (hasFile)
                              RemoveOfflineFileButton(item: syncedItem, task: downloadTask.task),
                            nestedChildren.when(
                              data: (data) => SyncOptionsButton(syncedItem: syncedItem, children: data),
                              error: (error, stackTrace) => const SizedBox.shrink(),
                              loading: () => const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      },
                      if (children?.isNotEmpty == true) ...[
                        const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Divider()),
                      ],
                    ],
                  );
                },
              ),
              actions: [
                if (canDeleteSyncedItem)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.errorContainer,
                      foregroundColor: Theme.of(context).colorScheme.onErrorContainer,
                      iconColor: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                    onPressed: () async {
                      final removed = await confirmOfflineRemoval(context, ref, syncedItem);
                      if (removed && current(syncedItem) && context.mounted && ModalRoute.isCurrentOf(context) == true) {
                        Navigator.of(context).pop();
                      }
                    },
                    child: Text(context.localized.delete),
                  ),
                if (syncedItem.parentId != null && baseItem?.parentBaseModel != null)
                  ElevatedButton(
                    onPressed: () async {
                      final parentItem = await ref
                          .read(syncProvider.notifier)
                          .getSyncedItem(baseItem!.parentBaseModel.id);
                      if (!current(syncedItem) || parentItem == null || parentItem.userId != syncedItem.userId) return;
                      setState(() => _selectedItem = parentItem);
                    },
                    child: Text(context.localized.syncOpenParent),
                  ),
              ],
            ),
          },
        ),
      ),
    );
  }
}
