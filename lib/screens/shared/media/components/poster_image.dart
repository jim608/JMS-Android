import 'package:jms/models/items/images_models.dart';
import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart' as jelly;
import 'package:material_ui/material_ui.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/providers/pending_items_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/screens/shared/media/components/poster_overlays.dart';
import 'package:jms/screens/shared/media/components/poster_placeholder.dart';
import 'package:jms/screens/syncing/sync_button.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/color_extensions.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/refresh_state.dart';
import 'package:jms/util/string_extensions.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';
import 'package:jms/widgets/shared/status_card.dart';

class PosterImage extends ConsumerWidget {
  final ItemBaseModel poster;
  final bool? selected;
  final ValueChanged<bool>? playVideo;
  final bool inlineTitle;
  final Set<ItemActions> excludeActions;
  final List<ItemAction> otherActions;
  final Function(UserData? newData)? onUserDataChanged;
  final Function(ItemBaseModel newItem)? onItemUpdated;
  final Function(ItemBaseModel oldItem)? onItemRemoved;
  final Function(Function() action, ItemBaseModel item)? onPressed;
  final List<jelly.ImageType>? imagePriority;
  final Function(bool focus)? onFocusChanged;
  final bool showSyncStatus;
  final bool cinematicShelf;

  const PosterImage({
    required this.poster,
    this.selected,
    this.playVideo,
    this.inlineTitle = false,
    this.onItemUpdated,
    this.onItemRemoved,
    this.excludeActions = const {},
    this.otherActions = const [],
    this.onPressed,
    this.onUserDataChanged,
    this.imagePriority,
    this.onFocusChanged,
    this.showSyncStatus = false,
    this.cinematicShelf = false,
    super.key,
  });

  ImageData? _resolveImage() {
    final source = poster.getPosters;
    final fallback = poster.images;

    final effectivePriority =
        imagePriority ?? const [jelly.ImageType.primary, jelly.ImageType.thumb, jelly.ImageType.backdrop];

    for (final type in effectivePriority) {
      final image = switch (type) {
        jelly.ImageType.primary => source?.primary ?? fallback?.primary,
        jelly.ImageType.thumb => source?.thumb ?? fallback?.thumb ?? fallback?.primary,
        jelly.ImageType.backdrop => source?.backDrop?.lastOrNull ?? fallback?.backDrop?.lastOrNull,
        _ => null,
      };

      if (image != null) return image;
    }

    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = _resolveImage();
    final radius = cinematicShelf ? BorderRadius.circular(14) : JmsTheme.smallShape.borderRadius;
    final padding = const EdgeInsets.all(5);
    final myKey = key ?? UniqueKey();
    final isPending = ref.watch(pendingItemsProvider.select((items) => items.contains(poster.id)));
    final feedback = InterfaceMotion.of(context, quick: true);

    final derivePosterColor = ref.watch(clientSettingsProvider.select((value) => value.dynamicPosterColors));
    final colors = Theme.of(context).colorScheme;
    final backgroundColor = derivePosterColor
        ? poster.title.toColor.harmonizeWith(colors.surface)
        : cinematicShelf
            ? colors.surfaceContainerLow
            : colors.surface;

    return Hero(
      tag: myKey,
      child: FocusButton(
        borderRadius: radius,
        onTap: () async {
          if (onPressed != null) {
            onPressed?.call(() async {
              await poster.navigateTo(context, ref: ref, tag: myKey);
              context.refreshData();
            }, poster);
          } else {
            await poster.navigateTo(context, ref: ref, tag: myKey);
            if (!context.mounted) return;
            context.refreshData();
          }
        },
        onFocusChanged: onFocusChanged,
        onLongPress: () => _showBottomSheet(context, ref),
        onSecondaryTapDown: (details) => _showContextMenu(context, ref, details.globalPosition),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            color: backgroundColor,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(width: 1, color: cinematicShelf ? Colors.white12 : Colors.white.withAlpha(45)),
          ),
          child: JmsImage(
            image: image,
            placeHolder: cinematicShelf
                ? Center(child: Icon(poster.type.icon, color: colors.onSurfaceVariant, size: 34))
                : PosterPlaceholder(item: poster),
          ),
        ),
        overlays: [
          if (showSyncStatus)
            Align(
              alignment: Alignment.topRight,
              child: ref.watch(syncedItemProvider(poster)).when(
                    error: (error, stackTrace) => const SizedBox.shrink(),
                    data: (syncedItem) {
                      if (syncedItem == null) {
                        return const SizedBox.shrink();
                      }
                      return StatusCard(
                        child: SyncButton(item: poster, syncedItem: syncedItem),
                      );
                    },
                    loading: () => const SizedBox.shrink(),
                  ),
            ),
          if (selected == true)
            IgnorePointer(
              child: SelectedPosterOverlay(
                poster: poster,
                radius: radius as BorderRadius,
              ),
            ),
          BottomOverlaysContainer(
            showFavourite: poster.userData.isFavourite,
            showProgress: true,
            progress: poster.progress,
            itemType: poster.type,
            progressPadding: cinematicShelf ? const EdgeInsets.all(8) : padding,
            cinematic: cinematicShelf,
          ),
          if (inlineTitle && (image != null || cinematicShelf))
            InlineTitleOverlay(
              title: poster.title.maxLength(limitTo: 25),
            ),
          UnplayedWatchedOverlay(
            poster: poster,
          ),
          VideoDurationOverlay(
            poster: poster,
            padding: padding,
          ),
          IgnorePointer(
            child: AnimatedSwitcher(
              duration: feedback,
              switchInCurve: Curves.easeOutCubic,
              child: isPending
                  ? DecoratedBox(
                      key: const ValueKey('pending'),
                      decoration: BoxDecoration(borderRadius: radius, color: Colors.black54),
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.9),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: SizedBox.square(
                              dimension: 24,
                              child: Semantics(
                                liveRegion: true,
                                label: context.localized.loading,
                                child: feedback == Duration.zero
                                    ? Icon(Icons.hourglass_top, color: Theme.of(context).colorScheme.primary)
                                    : CircularProgressIndicator(
                                        strokeWidth: 4,
                                        strokeCap: StrokeCap.round,
                                        color: Theme.of(context).colorScheme.primary,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        ],
        focusedOverlays: [
          if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer) ...[
            //  Play Button
            if (poster.playAble)
              Align(
                alignment: Alignment.center,
                child: IconButton.filledTonal(
                  onPressed: () => playVideo?.call(false),
                  icon: Icon(cinematicShelf ? Icons.play_arrow_rounded : IconsaxPlusBold.play, size: 32),
                ),
              ),
            Align(
              alignment: Alignment.bottomRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PopupMenuButton(
                    tooltip: context.localized.options,
                    icon: const Icon(
                      Icons.more_vert,
                      color: Colors.white,
                    ),
                    itemBuilder: (context) => poster
                        .generateActions(
                          context,
                          ref,
                          exclude: excludeActions,
                          otherActions: otherActions,
                          onUserDataChanged: onUserDataChanged,
                          onDeleteSuccesFully: onItemRemoved,
                          onItemUpdated: onItemUpdated,
                        )
                        .popupMenuItems(useIcons: true),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _showBottomSheet(BuildContext context, WidgetRef ref) {
    showBottomSheetPill(
      context: context,
      item: poster,
      content: (scrollContext, scrollController) => ListView(
        shrinkWrap: true,
        controller: scrollController,
        children: poster
            .generateActions(
              context,
              ref,
              exclude: excludeActions,
              otherActions: otherActions,
              onUserDataChanged: onUserDataChanged,
              onDeleteSuccesFully: onItemRemoved,
              onItemUpdated: onItemUpdated,
            )
            .listTileItems(scrollContext, useIcons: true),
      ),
    );
  }

  Future<void> _showContextMenu(BuildContext context, WidgetRef ref, Offset globalPos) async {
    final position = RelativeRect.fromLTRB(globalPos.dx, globalPos.dy, globalPos.dx, globalPos.dy);
    await showMenu(
      context: context,
      position: position,
      items: poster
          .generateActions(
            context,
            ref,
            exclude: excludeActions,
            otherActions: otherActions,
            onUserDataChanged: onUserDataChanged,
            onDeleteSuccesFully: onItemRemoved,
            onItemUpdated: onItemUpdated,
          )
          .popupMenuItems(useIcons: true),
    );
  }
}
