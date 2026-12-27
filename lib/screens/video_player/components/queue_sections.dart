import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';

typedef QueueSectionReorderCallback = Future<void> Function(AudioQueueSection section, int oldIndex, int newIndex);

// SliverReorderableList keys its own elements by index. Carry the tile's focus
// across those elements, scoped to this panel and playlist occurrence.
class _PlaylistTileKey extends GlobalObjectKey {
  const _PlaylistTileKey(super.value, this.entry);

  final (AudioQueueSection, String, Object) entry;

  @override
  bool operator ==(Object other) => other is _PlaylistTileKey && identical(value, other.value) && entry == other.entry;

  @override
  int get hashCode => Object.hash(identityHashCode(value), entry);
}

class PlaybackQueuePanel extends ConsumerWidget {
  const PlaybackQueuePanel({
    super.key,
    this.video = false,
    this.items = const [],
    this.currentItem,
    this.playSelected,
    this.onSectionReorder,
  });
  final bool video;
  final List<ItemBaseModel> items;
  final ItemBaseModel? currentItem;
  final Function(ItemBaseModel)? playSelected;
  final QueueSectionReorderCallback? onSectionReorder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wrap = ref.watch(mediaPlaybackProvider.select((s) => s.repeatMode == AudioRepeatMode.all));
    final snapshot = ref.watch(playBackModel.select((m) => (m?.item.id, m?.playbackQueue)));
    final player = ref.watch(videoPlayerProvider);
    final controls = ref.read(videoPlayerProvider.notifier);
    final local = context.localized;
    final active = ref.read(playBackModel)?.item ?? currentItem;
    final queue = snapshot.$2;
    final rows = queue != null
        ? player.audioQueueForDisplay(wrapAround: wrap)
        : active == null || !items.any((i) => i.id == active.id)
        ? items
        : PlaybackQueueState(queue: items).queueForDisplay(active.id, wrapAround: wrap);
    final now = active ?? rows.firstOrNull;
    final hasCurrent = now != null && rows.firstOrNull?.id == now.id;
    final total = rows.length + (now != null && !hasCurrent ? 1 : 0);
    final tempCount = player.temporaryQueueCountInDisplay() ?? 0;
    final (temporary, existing) = queueSections(hasCurrent || now == null ? rows : [now, ...rows], tempCount);

    // A manual queue can contain the very same playlist entry twice. Only
    // key the first built copy of each entry without scanning offscreen rows.
    final keyedRows = <(AudioQueueSection, String, Object), int>{};

    bool current() {
      if (!context.mounted) return false;
      final model = ref.read(playBackModel);
      return (model?.item.id, model?.playbackQueue) == snapshot &&
          (ref.read(mediaPlaybackProvider).repeatMode == AudioRepeatMode.all) == wrap;
    }

    void play(ItemBaseModel item) {
      if (!current()) return;
      (playSelected ?? controls.playAudioQueueItem)(item);
      Navigator.of(context).maybePop();
    }

    Widget tile(ItemBaseModel item, {AudioQueueSection? section, int index = 0, int count = 0}) {
      final sortable = section != null && onSectionReorder != null && (section == AudioQueueSection.nextUp || video);
      final labels = WidgetsLocalizations.of(context);
      final up = sortable && index > 0;
      final down = sortable && index + 1 < count;
      void move(int to) {
        if (current()) onSectionReorder!(section!, index, to);
      }

      void menu(Offset position) {
        if (!current()) return;
        final actions = item.generateActions(context, ref, exclude: {ItemActions.play, ItemActions.refreshMetaData});
        final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
        showMenu(
          context: context,
          position: RelativeRect.fromSize(overlay.globalToLocal(position) & Size.zero, overlay.size),
          items: [
            if (up)
              ItemActionButton(
                label: Text(labels.reorderItemUp),
                icon: const Icon(Icons.arrow_upward),
                action: () => move(index - 1),
              ),
            if (down)
              ItemActionButton(
                label: Text(labels.reorderItemDown),
                icon: const Icon(Icons.arrow_downward),
                action: () => move(index + 1),
              ),
            ItemActionButton(
              label: Text(local.removeFromQueue),
              icon: const Icon(IconsaxPlusLinear.minus_cirlce),
              action: () async {
                if (!current()) return;
                if (section == null) {
                  await controls.removeAudioQueueItem(item);
                } else {
                  await controls.removeAudioQueueSectionItem(section, index);
                }
              },
            ),
            ...actions,
          ].popupMenuItems(useIcons: true),
        );
      }

      final entry = item.playlistId;
      Key? focusKey;
      if (!video && section != null) {
        final token = queue?.ownsQueue == true || entry == null || entry.isEmpty ? ObjectKey(item) : entry;
        final id = (section, item.id, token);
        if ((keyedRows[id] ??= index) == index) focusKey = _PlaylistTileKey(context, id);
      }
      return Semantics(
        key: ValueKey((section, index, item.id)),
        selected: section == null,
        customSemanticsActions: {
          if (up) CustomSemanticsAction(label: labels.reorderItemUp): () => move(index - 1),
          if (down) CustomSemanticsAction(label: labels.reorderItemDown): () => move(index + 1),
        },
        child: _QueueTile(
          key: focusKey,
          item: item,
          video: video,
          isCurrent: section == null,
          dragIndex: sortable ? index : null,
          onTap: () => play(item),
          onShowActions: menu,
        ),
      );
    }

    Widget rowsFor(List<ItemBaseModel> items, AudioQueueSection section) {
      Widget build(BuildContext context, int index) =>
          tile(items[index], section: section, index: index, count: items.length);
      if (onSectionReorder == null || (!video && section == AudioQueueSection.existing)) {
        return SliverList.builder(itemCount: items.length, itemBuilder: build);
      }
      return SliverReorderableList(
        itemCount: items.length,
        itemBuilder: build,
        proxyDecorator: (child, index, animation) => Material(elevation: 6, child: child),
        onReorderItem: (from, to) {
          if (current()) onSectionReorder!(section, from, to);
        },
      );
    }

    final playing = <Widget>[
      if (now != null) ...[
        _QueueSectionHeader(icon: IconsaxPlusBold.play, title: local.nowPlaying),
        tile(now),
        const Divider(),
      ],
    ];
    final text = Theme.of(context).textTheme;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .85,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 360 || MediaQuery.textScalerOf(context).scale(16) > 22;
            final pin = !video && !compact;
            return Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            local.queue,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: (compact ? text.titleMedium : text.headlineSmall)?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            local.queueItemCount(total),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: (compact ? text.bodySmall : text.titleMedium)?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      tooltip: local.close,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const Divider(),
                if (pin) ...playing,
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      if (!pin)
                        for (final child in playing) SliverToBoxAdapter(child: child),
                      if (temporary.isNotEmpty)
                        DecoratedSliver(
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          sliver: SliverPadding(
                            padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
                            sliver: SliverMainAxisGroup(
                              slivers: [
                                SliverToBoxAdapter(
                                  child: _QueueSectionHeader(
                                    icon: IconsaxPlusBold.music_playlist,
                                    title: local.upNext,
                                    trailing: IconButton(
                                      tooltip: local.clear,
                                      onPressed: () {
                                        if (current()) controls.clearTemporaryQueue();
                                      },
                                      icon: const Icon(Icons.clear_all_rounded),
                                    ),
                                  ),
                                ),
                                rowsFor(temporary, AudioQueueSection.nextUp),
                              ],
                            ),
                          ),
                        ),
                      SliverToBoxAdapter(
                        child: _QueueSectionHeader(icon: IconsaxPlusBold.row_vertical, title: local.queue),
                      ),
                      if (existing.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(local.queueIsEmpty, style: text.bodyMedium),
                          ),
                        )
                      else
                        rowsFor(existing, AudioQueueSection.existing),
                      const SliverToBoxAdapter(child: SizedBox(height: 24)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _QueueSectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? trailing;

  const _QueueSectionHeader({required this.icon, required this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Row(
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0.8),
            ),
          ),
          if (trailing != null) Padding(padding: const EdgeInsets.only(left: 8), child: trailing!),
        ],
      ),
    );
  }
}

class _QueueTile extends StatelessWidget {
  final ItemBaseModel item;
  final VoidCallback onTap;
  final ValueChanged<Offset> onShowActions;
  final bool video;
  final bool isCurrent;
  final int? dragIndex;

  const _QueueTile({
    super.key,
    required this.video,
    required this.item,
    required this.onTap,
    required this.onShowActions,
    required this.isCurrent,
    required this.dragIndex,
  });

  @override
  Widget build(BuildContext context) {
    final placeholder = Center(child: Icon(video ? Icons.movie_outlined : Icons.music_note_rounded, size: 20));
    return GestureDetector(
      onSecondaryTapDown: (details) => onShowActions(details.globalPosition),
      onLongPressStart: (details) => onShowActions(details.globalPosition),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        minLeadingWidth: 0,
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            borderRadius: JmsTheme.smallShape.borderRadius,
            color: Theme.of(context).colorScheme.surfaceContainer,
          ),
          clipBehavior: Clip.hardEdge,
          child: JmsImage(
            image: item.images?.primary,
            fit: BoxFit.cover,
            placeHolder: placeholder,
            imageErrorBuilder: (context, error, stack) => placeholder,
          ),
        ),
        title: Text(
          item.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: isCurrent ? FontWeight.bold : null),
        ),
        subtitle: Text(item.subTextShort(context.localized) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: isCurrent
            ? Icon(Icons.play_arrow_rounded, color: Theme.of(context).colorScheme.primary)
            : dragIndex != null
            ? ReorderableDragStartListener(
                index: dragIndex!,
                child: const SizedBox.square(dimension: 48, child: Icon(Icons.drag_indicator_rounded)),
              )
            : null,
        onTap: onTap,
      ),
    );
  }
}
