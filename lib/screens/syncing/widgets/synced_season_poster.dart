import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/season_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/screens/shared/flat_button.dart';
import 'package:jms/screens/syncing/sync_widgets.dart';
import 'package:jms/screens/syncing/widgets/sync_options_button.dart';
import 'package:jms/screens/syncing/widgets/sync_progress_builder.dart';
import 'package:jms/screens/syncing/widgets/synced_episode_item.dart';
import 'package:jms/util/jms_image.dart';

class SyncedSeasonPoster extends ConsumerStatefulWidget {
  const SyncedSeasonPoster({
    super.key,
    required this.syncedItem,
    required this.season,
  });

  final SyncedItem syncedItem;
  final SeasonModel season;

  @override
  ConsumerState<SyncedSeasonPoster> createState() => _SyncedSeasonPosterState();
}

class _SyncedSeasonPosterState extends ConsumerState<SyncedSeasonPoster> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final season = widget.season;
    final nestedChildren = ref.watch(syncedNestedChildrenProvider(widget.syncedItem));
    return nestedChildren.when(
      data: (children) => Builder(
        builder: (context) {
          final syncedItem = widget.syncedItem;
          return ExpansionTile(
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            showTrailingIcon: false,
            title: SyncMediaRow(
              poster: SizedBox(
                width: 75,
                child: AspectRatio(
                  aspectRatio: 0.65,
                  child: FlatButton(
                    onTap: () {
                      season.navigateTo(context);
                      return context.maybePop();
                    },
                    child: Card(
                      child: JmsImage(
                        image: season.getPosters?.primary ??
                            season.parentImages?.backDrop?.firstOrNull ??
                            season.parentImages?.primary,
                      ),
                    ),
                  ),
                ),
              ),
              information: SyncProgressBuilder(
                item: syncedItem,
                children: children,
                builder: (context, combinedStream) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Flexible(
                        child: Text(
                          season.name,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Flexible(
                        child: SyncSubtitle(
                          syncItem: syncedItem,
                          children: children,
                        ),
                      ),
                      Flexible(
                        child: SyncSizeLabel(
                          item: syncedItem,
                          children: children,
                          status: combinedStream?.status ?? TaskStatus.notFound,
                        ),
                      ),
                      if (combinedStream != null && combinedStream.hasDownload == true)
                        SyncProgressBar(item: syncedItem, task: combinedStream)
                    ],
                  );
                },
              ),
              actions: [SyncOptionsButton(syncedItem: syncedItem, children: children)],
            ),
            children: [
              for (final item in children)
                if (item.itemModel case final EpisodeModel episode)
                  Padding(
                    key: ValueKey(item.id),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: SyncedEpisodeItem(episode: episode, syncedItem: item),
                  ),
            ],
          );
        },
      ),
      error: (error, stackTrace) => const SizedBox.shrink(),
      loading: () => const SizedBox.shrink(),
    );
  }
}
