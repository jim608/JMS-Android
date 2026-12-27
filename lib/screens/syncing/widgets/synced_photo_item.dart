import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/screens/shared/flat_button.dart';
import 'package:jms/screens/syncing/sync_widgets.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/size_formatting.dart';
import 'package:jms/widgets/shared/icon_button_await.dart';

class SyncedPhotoItem extends ConsumerWidget {
  const SyncedPhotoItem({
    super.key,
    required this.photo,
    required this.syncedItem,
  });

  final PhotoModel photo;
  final SyncedItem syncedItem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloadTask = ref.watch(downloadTasksProvider(syncedItem.id));
    final hasFile = ref.watch(syncFileLengthProvider(syncedItem)) != null;
    return Row(
      children: [
        FlatButton(
          onTap: () {
            photo.navigateTo(context);
            return context.maybePop();
          },
          child: Container(
            width: 64,
            height: 64,
            decoration: JmsTheme.defaultPosterDecoration,
            clipBehavior: Clip.hardEdge,
            child: JmsImage(
              image: photo.thumbnail?.primary,
              fit: BoxFit.cover,
            ),
          ),
        ),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                photo.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (!hasFile && downloadTask.hasDownload)
                SyncProgressBar(item: syncedItem, task: downloadTask)
              else
                SyncLabel(
                  label: context.localized.totalSize(ref.watch(syncSizeProvider(syncedItem, const [])).byteFormat ?? '--'),
                  status: ref.watch(syncDownloadStatusProvider(syncedItem, const [])
                      .select((value) => value?.status ?? TaskStatus.notFound)),
                ),
            ],
          ),
        ),
        if (!hasFile && !downloadTask.hasDownload)
          IconButtonAwait(
            onPressed: () async => await ref.read(syncProvider.notifier).syncSyncedItem(syncedItem),
            icon: const Icon(IconsaxPlusLinear.import_3),
          )
        else if (hasFile)
          RemoveOfflineFileButton(item:syncedItem,task:downloadTask.task),
      ].addInBetween(const SizedBox(width: 16)),
    );
  }
}
