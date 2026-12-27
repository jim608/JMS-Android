import 'package:material_ui/material_ui.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/screens/syncing/widgets/download_options.dart';
import 'package:jms/screens/syncing/sync_item_details.dart';
import 'package:jms/screens/syncing/sync_widgets.dart';
import 'package:jms/screens/syncing/widgets/sync_progress_builder.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/localization_helper.dart';

class SyncListItem extends ConsumerWidget {
  final SyncedItem syncedItem;
  const SyncListItem({required this.syncedItem, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(downloadSessionProvider).owns(ref, syncedItem.userId)) return const SizedBox.shrink();
    final nestedChildren = ref.watch(syncedNestedChildrenProvider(syncedItem)).value ?? const <SyncedItem>[];
    final baseItem = syncedItem.itemModel;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceDim,
          borderRadius: JmsTheme.defaultShape.borderRadius,
        ),
        child: Dismissible(
          key: Key(syncedItem.id),
          background: Container(
            color: Theme.of(context).colorScheme.errorContainer,
            child: const Padding(
              padding: EdgeInsets.all(8.0),
              child: Row(children: [Icon(IconsaxPlusBold.trash)]),
            ),
          ),
          direction: DismissDirection.startToEnd,
          confirmDismiss: (direction) async {
            await confirmOfflineRemoval(context, ref, syncedItem);
            return false;
          },
          child: FocusButton(
            onTap: () => baseItem?.navigateTo(context),
            onLongPress: () => showSyncItemDetails(context, syncedItem, ref),
            onSecondaryTapDown: (_) => showSyncItemDetails(context, syncedItem, ref),
            autoFocus: FocusProvider.autoFocusOf(context) && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
            overlays: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: SyncMediaRow(
                  poster: Container(
                    height: 150,
                    decoration: JmsTheme.defaultPosterDecoration,
                    clipBehavior: Clip.hardEdge,
                    child: AspectRatio(
                      aspectRatio: baseItem?.primaryRatio ?? 0.67,
                      child: JmsImage(image: baseItem?.getPosters?.primary, fit: BoxFit.cover),
                    ),
                  ),
                  information: SyncProgressBuilder(
                    item: syncedItem,
                    children: nestedChildren,
                    builder: (context, combinedStream) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          Flexible(
                            child: IgnorePointer(
                              child: Text(
                                baseItem?.detailedName(context.localized) ?? "",
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          ),
                          IgnorePointer(
                            child: SyncSubtitle(syncItem: syncedItem, children: nestedChildren),
                          ),
                          IgnorePointer(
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
                  ),
                  actions: [
                    IconButton(
                      onPressed: () => showSyncItemDetails(context, syncedItem, ref),
                      tooltip: context.localized.showDetails,
                      icon: const Icon(IconsaxPlusLinear.more_square),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
