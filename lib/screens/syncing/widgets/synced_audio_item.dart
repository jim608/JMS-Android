import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/screens/shared/flat_button.dart';
import 'package:jms/screens/syncing/sync_widgets.dart';
import 'package:jms/screens/syncing/widgets/sync_file_button.dart';
import 'package:jms/screens/syncing/widgets/sync_item_poster.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/size_formatting.dart';

final _albumArtworkProvider = FutureProvider.autoDispose.family<ImageData?, ({String albumId, String userId})>((
  ref,
  key,
) async {
  final parent = await ref.watch(syncProvider.notifier).getSyncedItem(key.albumId);
  final model = parent?.itemModel;
  if (parent?.userId != key.userId || model is! AlbumModel) return null;
  final posters = model.getPosters;
  return posters?.primary ?? posters?.backDrop?.firstOrNull;
});

class SyncedAudioItem extends ConsumerWidget {
  const SyncedAudioItem({required this.audio, required this.syncedItem, super.key});

  final AudioModel audio;
  final SyncedItem syncedItem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final syncedItem = ref.watch(syncedItemProvider(this.syncedItem.itemModel)).value ?? this.syncedItem;
    final downloadTask = ref.watch(downloadTasksProvider(syncedItem.id));
    final hasFile = ref.watch(syncFileLengthProvider(syncedItem)) != null;
    final artistLabel = audio.artistsLabel;
    final trackLabel = audio.trackLabel(context, audio.trackNumber);
    final albumLabel = audio.albumLabel();
    final parentId = syncedItem.parentId;
    final posters = audio.getPosters;
    final coverImage =
        posters?.primary ??
        posters?.backDrop?.firstOrNull ??
        (parentId == null
            ? null
            : ref.watch(_albumArtworkProvider((albumId: parentId, userId: syncedItem.userId))).value);

    return IntrinsicHeight(
      child: Row(
        children: [
          SyncItemPoster(
            item: syncedItem,
            child: FlatButton(
              onTap: () {
                audio.navigateTo(context);
                return context.maybePop();
              },
              child: SizedBox(
                width: 64,
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Card(
                    child: JmsImage(image: coverImage, fit: BoxFit.cover),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.max,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: Text(
                          audio.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Flexible(
                        child: Opacity(
                          opacity: 0.75,
                          child: Text(
                            [
                              if (trackLabel.isNotEmpty) trackLabel,
                              if (artistLabel.isNotEmpty) artistLabel,
                              if (albumLabel.isNotEmpty) albumLabel,
                            ].join(' • '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!hasFile && downloadTask.hasDownload)
                  Flexible(
                    child: SyncProgressBar(item: syncedItem, task: downloadTask),
                  )
                else
                  Flexible(
                    child: SyncLabel(
                      label: context.localized.totalSize(
                        ref.watch(syncSizeProvider(syncedItem, const [])).byteFormat ?? '--',
                      ),
                      status: ref.watch(
                        syncDownloadStatusProvider(
                          syncedItem,
                          const [],
                        ).select((value) => value?.status ?? TaskStatus.notFound),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (!hasFile && !downloadTask.hasDownload)
            SyncFileButton(syncedItem: syncedItem)
          else if (hasFile)
            RemoveOfflineFileButton(item:syncedItem,task:downloadTask.task),
        ].addInBetween(const SizedBox(width: 16)),
      ),
    );
  }
}
