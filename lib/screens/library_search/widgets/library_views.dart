import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_sticky_header/flutter_sticky_header.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';
import 'package:sliver_tools/sliver_tools.dart';

import 'package:jms/models/boxset_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/providers/library_search_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/library_search/widgets/poster_masonry.dart';
import 'package:jms/screens/shared/media/poster_list_item.dart';
import 'package:jms/screens/shared/media/poster_widget.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/map_bool_helper.dart';
import 'package:jms/util/refresh_state.dart';
import 'package:jms/util/theme_extensions.dart';
import 'package:jms/widgets/shared/grid_focus_traveler.dart';
import 'package:jms/widgets/shared/item_actions.dart';

final libraryViewTypeProvider = StateProvider<LibraryViewTypes>((ref) {
  return LibraryViewTypes.grid;
});

enum LibraryViewTypes {
  grid(icon: IconsaxPlusLinear.grid_2),
  list(icon: IconsaxPlusLinear.grid_6),
  masonry(icon: IconsaxPlusLinear.grid_3);

  const LibraryViewTypes({required this.icon});

  String label(BuildContext context) => switch (this) {
    LibraryViewTypes.grid => context.localized.grid,
    LibraryViewTypes.list => context.localized.list,
    LibraryViewTypes.masonry => context.localized.masonry,
  };

  final IconData icon;
}

/// Revalidate both the folder and the exact entries after confirmation. The
/// same action is used for an individual card and for a multi-selection.
ItemActionButton? libraryRemovalAction(
  BuildContext context,
  LibrarySearchNotifier library,
  ItemBaseModel? folder,
  List<ItemBaseModel> items,
) {
  final playlist = folder is PlaylistModel;
  if (folder == null || (!playlist && folder is! BoxSetModel)) return null;
  final local = context.localized;
  final label = playlist ? local.removeFromPlaylist : local.removeFromCollection;
  final valid =
      folder.id.isNotEmpty &&
      items.isNotEmpty &&
      items.every((item) => playlist ? item.playlistId?.isNotEmpty == true : item.id.isNotEmpty);
  Future<void> confirm() async {
    if (!context.mounted || library.currentFolder?.id != folder.id) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(folder.name),
        content: Text('$label · ${local.itemCount(items.length)}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(local.cancel)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(label)),
        ],
      ),
    );
    if (!context.mounted || ok != true || library.currentFolder?.id != folder.id) return;
    try {
      final response = await (playlist
          ? library.removeFromPlaylist(items: items)
          : library.removeFromCollection(items: items));
      if (response?.isSuccessful == true) {
        if (context.mounted && library.currentFolder?.id == folder.id) await context.refreshData();
        return;
      }
    } catch (_) {
      // Preserve the current selection after transport failure.
    }
    if (context.mounted && library.currentFolder?.id == folder.id) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$label · ${local.error}')));
    }
  }

  return ItemActionButton(
    action: valid ? confirm : null,
    label: Text(label),
    icon: Icon(playlist ? IconsaxPlusLinear.save_remove : IconsaxPlusLinear.archive_slash),
  );
}

class LibraryViews extends ConsumerWidget {
  static const _groupHeaderHeight = 50.0;
  final List<ItemBaseModel> items;
  final GroupBy groupByType;
  final Function(ItemBaseModel)? onPressed;
  final Set<ItemActions> excludeActions = const {ItemActions.openParent};
  final double? contentWidth;
  final double? compactGridHeight;
  const LibraryViews({
    required this.items,
    required this.groupByType,
    this.contentWidth,
    this.compactGridHeight,
    this.onPressed,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SliverPadding(
      padding: contentWidth == null ? const EdgeInsets.symmetric(horizontal: 4) : EdgeInsets.zero,
      sliver: SliverAnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 250),
        child: _getWidget(context, ref),
      ),
    );
  }

  Widget _getWidget(BuildContext context, WidgetRef ref) {
    final library = librarySearchProvider(key!);
    final selected = ref.watch(library.select((value) => value.selectedKeys));
    final posterSizeMultiplier = ref.watch(clientSettingsProvider.select((value) => value.posterSize));
    final libraryProvider = ref.read(library.notifier);
    final posterSize =
        MediaQuery.sizeOf(context).width / (AdaptiveLayout.poster(context).gridRatio * posterSizeMultiplier);
    final decimal = posterSize - posterSize.toInt();

    final sortingOptions = ref.watch(library.select((value) => value.filters.sortingOption));
    final folder = ref.watch(library.select((value) => value.folderOverwrite.included.firstOrNull));
    List<ItemAction> otherActions(ItemBaseModel item) => [
      ?libraryRemovalAction(context, libraryProvider, folder, [item]),
    ];

    Widget posterCard(ItemBaseModel item, {bool masonry = false}) => PosterWidget(
      key: item.playlistId?.isNotEmpty == true ? ValueKey(item.libraryKey) : Key(item.id),
      poster: item,
      maxLines: masonry || compactGridHeight != null ? 3 : 2,
      inlineTitle: masonry,
      aspectRatio: masonry ? item.primaryRatio : null,
      subTitle: item.subTitle(sortingOptions),
      excludeActions: excludeActions,
      otherActions: otherActions(item),
      selected: selected.contains(item.libraryKey),
      onUserDataChanged: libraryProvider.updateUserData,
      onItemRemoved: (oldItem) => libraryProvider.removeFromPosters([oldItem.id]),
      onItemUpdated: libraryProvider.updateItem,
      onPressed: (action, item) => onItemPressed(action, key, item, ref, context),
    );

    Widget grouped(Widget Function(List<ItemBaseModel>) build) => MultiSliver(
      children: [
        for (final group in groupItemsBy(context, items, groupByType).entries)
          stickyHeaderBuilder(context, header: group.key, sliver: build(group.value)),
      ],
    );

    switch (ref.watch(libraryViewTypeProvider)) {
      case LibraryViewTypes.grid:
        Widget createGrid(List<ItemBaseModel> items, double? maxHeight) {
          final width = contentWidth ?? MediaQuery.sizeOf(context).width;
          final cellWidth = (width / posterSize).floorToDouble();
          final preferredColumns = contentWidth == null
              ? (width / cellWidth).floor().clamp(2, 10)
              : (width / (220 * posterSizeMultiplier)).round().clamp(2, 10);
          final gap = contentWidth == null ? 8.0 : (width < 600 ? 12.0 : 20.0);
          final ratio = items.getMostCommonType.aspectRatio;
          var crossAxisCount = maxHeight == null || maxHeight <= 0
              ? preferredColumns
              : ((width + gap) / (maxHeight * ratio + gap)).ceil().clamp(preferredColumns, 10);
          double? extent;
          if (compactGridHeight != null && maxHeight != null && maxHeight > 0) {
            // A height-only limit can create five thumbnails with just two
            // readable glyphs apiece. Reserve room for the scaled title too.
            final minimumWidth = MediaQuery.textScalerOf(context).scale(14) * 4.5;
            final readableColumns = ((width + gap) / (minimumWidth + gap)).floor().clamp(2, 10);
            crossAxisCount = crossAxisCount.clamp(2, readableColumns);
            final cardWidth = (width + gap) / crossAxisCount - gap;
            extent = (cardWidth / ratio).clamp(0.0, maxHeight);
          }
          return GridFocusTraveler(
            revealWholeCell: true,
            itemCount: items.length,
            crossAxisCount: crossAxisCount,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: gap,
              mainAxisSpacing: gap,
              childAspectRatio: ratio,
              mainAxisExtent: extent,
            ),
            itemBuilder: (_, selectedIndex, index) => posterCard(items[index]),
          );
        }

        Widget grids(double? maxHeight) {
          if (groupByType != GroupBy.none) {
            return grouped((group) => createGrid(group, maxHeight == null ? null : maxHeight - _groupHeaderHeight));
          }
          return SliverPadding(
            padding: contentWidth == null ? const EdgeInsets.symmetric(horizontal: 8) : EdgeInsets.zero,
            sliver: createGrid(items, maxHeight),
          );
        }

        if (compactGridHeight case final height?) {
          // Preserve pinch zoom and leave enough room for the title at minimum zoom.
          return grids((height * posterSizeMultiplier).clamp(210.0, double.infinity));
        }
        if (!AdaptiveLayout.of(context).controllerMode) return grids(null);
        // Reserve the pinned search controls. Scrolling changes sliver offsets,
        // but should not regroup items or rebuild the grid on every frame.
        double? lastHeight;
        Widget? cachedGrid;
        return SliverLayoutBuilder(
          builder: (_, constraints) {
            final height = constraints.viewportMainAxisExtent - constraints.precedingScrollExtent;
            if (height != lastHeight) {
              lastHeight = height;
              cachedGrid = grids(height);
            }
            return cachedGrid!;
          },
        );
      case LibraryViewTypes.list:
        Widget listBuilder(List<ItemBaseModel> items) {
          return SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) {
              final poster = items[index];
              return FocusProvider(
                autoFocus: index == 0,
                child: PosterListItem(
                  poster: poster,
                  selected: selected.contains(poster.libraryKey),
                  excludeActions: excludeActions,
                  otherActions: otherActions(poster),
                  subTitle: poster.subTitle(sortingOptions),
                  onUserDataChanged: (id, newData) => libraryProvider.updateUserData(id, newData),
                  onItemRemoved: (oldItem) => libraryProvider.removeFromPosters([oldItem.id]),
                  onItemUpdated: (newItem) => libraryProvider.updateItem(newItem),
                  onPressed: (action, item) async => onItemPressed(action, key, item, ref, context),
                ),
              );
            },
          );
        }
        if (groupByType != GroupBy.none) {
          return grouped(listBuilder);
        }
        return listBuilder(items);
      case LibraryViewTypes.masonry:
        final fallback = AdaptiveLayout.poster(context).ratio;
        Widget masonry(List<ItemBaseModel> group) => SliverGrid.builder(
          gridDelegate: PosterMasonry(group, posterSize.clamp(2, double.maxFinite).toInt(), 8 * decimal + 8, fallback),
          itemCount: group.length,
          itemBuilder: (_, index) => posterCard(group[index], masonry: true),
        );
        return groupByType == GroupBy.none ? masonry(items) : grouped(masonry);
    }
  }

  SliverStickyHeader stickyHeaderBuilder(BuildContext context, {required String header, Widget? sliver}) {
    return SliverStickyHeader(
      header: Container(
        height: _groupHeaderHeight,
        alignment: Alignment.centerLeft,
        child: Transform.translate(
          offset: const Offset(-20, 0),
          child: Container(
            decoration: BoxDecoration(
              color: context.colors.surface.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                header,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ),
      ),
      sliver: sliver,
    );
  }

  Map<String, List<ItemBaseModel>> groupItemsBy(BuildContext context, List<ItemBaseModel> list, GroupBy groupOption) {
    switch (groupOption) {
      case GroupBy.dateAdded:
        final local = context.localized;
        final format = DateFormat.yMMMMd(local.localeName);
        final dates = <(int, int, int), String>{};
        return groupBy(list, (poster) {
          final date = poster.overview.dateAdded;
          if (date == null) return local.unknown;
          return dates.putIfAbsent((date.year, date.month, date.day), () => format.format(date));
        });
      case GroupBy.releaseDate:
        return groupBy(list, (poster) => poster.overview.yearAired?.toString() ?? context.localized.unknown);
      case GroupBy.rating:
        return groupBy(list, (poster) => poster.overview.parentalRating ?? context.localized.noRating);
      case GroupBy.tags:
        return groupByList(context, list, true);
      case GroupBy.genres:
        return groupByList(context, list, false);
      case GroupBy.name:
        final unknown = context.localized.unknown;
        return groupBy(list, (poster) {
          final name = poster.name.trimLeft();
          return name.isEmpty ? unknown : name.characters.first.toUpperCase();
        });
      case GroupBy.type:
        return groupBy(list, (poster) => poster.type.label(context.localized));
      case GroupBy.none:
        return {};
    }
  }

  Future<void> onItemPressed(
    Function() action,
    Key? key,
    ItemBaseModel item,
    WidgetRef ref,
    BuildContext context,
  ) async {
    final selectMode = ref.read(librarySearchProvider(key!).select((value) => value.selecteMode));
    if (selectMode) {
      ref.read(librarySearchProvider(key).notifier).toggleSelection(item);
      return;
    }
    switch (item) {
      case PhotoModel _:
        final photoList = items.whereType<PhotoModel>().toList();
        if (context.mounted) {
          await context.router.push(
            PhotoViewerRoute(
              items: photoList,
              photoQueueSource: ref.read(librarySearchProvider(key).notifier).createPhotoQueueSource(shuffle: false),
              selected: item.id,
            ),
          );
        }
        if (context.mounted) context.refreshData();
        break;
      default:
        action.call();
        break;
    }
  }
}

Map<String, List<ItemBaseModel>> groupByList(BuildContext context, List<ItemBaseModel> items, bool tags) {
  List<String> labels(ItemBaseModel item) => tags ? item.overview.tags : item.overview.genres;
  final counts = <String, int>{};
  for (final item in items) {
    for (final tag in labels(item)) {
      counts[tag] = (counts[tag] ?? 0) + 1;
    }
  }
  // Lower frequency wins. The insertion order breaks ties consistently.
  // Reuse the counts table, leaving server metadata untouched.
  var index = 0;
  counts.updateAll((key, count) => count * counts.length + index++);
  final groupedItems = <String, List<ItemBaseModel>>{};
  for (final item in items) {
    String? first, second;
    for (final tag in labels(item)) {
      if (first == null || counts[tag]! < counts[first]!) {
        second = first;
        first = tag;
      } else if (second == null || counts[tag]! < counts[second]!) {
        second = tag;
      }
    }
    final name = second == null ? first ?? '' : '$first, $second';
    (groupedItems[name.isEmpty ? context.localized.none : name] ??= []).add(item);
  }
  return groupedItems;
}
