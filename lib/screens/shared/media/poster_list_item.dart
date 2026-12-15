import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:fladder/models/book_model.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/fladder_image.dart';
import 'package:fladder/util/focus_provider.dart';
import 'package:fladder/util/item_base_model/item_base_model_extensions.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/shared/clickable_text.dart';
import 'package:fladder/widgets/shared/ensure_visible.dart';
import 'package:fladder/widgets/shared/item_actions.dart';
import 'package:fladder/widgets/shared/modal_bottom_sheet.dart';

class PosterListItem extends ConsumerWidget {
  final ItemBaseModel poster;
  final bool? selected;
  final Widget? subTitle;
  final Set<ItemActions> excludeActions;
  final List<ItemAction> otherActions;

  // Useful for intercepting button press
  final Function(VoidCallback action, ItemBaseModel item)? onPressed;
  final Function(String id, UserData? newData)? onUserDataChanged;
  final Function(ItemBaseModel newItem)? onItemUpdated;
  final Function(ItemBaseModel oldItem)? onItemRemoved;

  const PosterListItem({
    super.key,
    this.selected,
    this.subTitle,
    this.excludeActions = const {},
    this.otherActions = const [],
    required this.poster,
    this.onPressed,
    this.onItemUpdated,
    this.onItemRemoved,
    this.onUserDataChanged,
  });

  void pressedWidget(BuildContext context) {
    if (onPressed != null) {
      onPressed?.call(() {
        poster.navigateTo(context);
      }, poster);
    } else {
      poster.navigateTo(context);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final posterSize = ref.watch(clientSettingsProvider.select((value) => value.posterSize));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Card(
        color: Theme.of(context).colorScheme.surface,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary.withValues(alpha: selected == true ? 0.25 : 0),
              borderRadius: BorderRadius.circular(6),
            ),
            child: FocusButton(
              onTap: () => pressedWidget(context),
              autoFocus:
                  FocusProvider.autoFocusOf(context) && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
              onFocusChanged: (focus) {
                if (focus) {
                  context.ensureVisible();
                }
              },
              onSecondaryTapDown: (details) async {
                Offset localPosition = details.globalPosition;
                RelativeRect position =
                    RelativeRect.fromLTRB(localPosition.dx, localPosition.dy, localPosition.dx, localPosition.dy);
                await showMenu(
                  context: context,
                  position: position,
                  items: poster
                      .generateActions(
                        context,
                        ref,
                        exclude: excludeActions,
                        otherActions: otherActions,
                        onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
                        onDeleteSuccesFully: onItemRemoved,
                        onItemUpdated: onItemUpdated,
                      )
                      .popupMenuItems(useIcons: true),
                );
              },
              onLongPress: () {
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
                          onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
                          onDeleteSuccesFully: onItemRemoved,
                          onItemUpdated: onItemUpdated,
                        )
                        .listTileItems(scrollContext, useIcons: true),
                  ),
                );
              },
              overlays: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  child: Row(
                    spacing: 8,
                    mainAxisSize: MainAxisSize.max,
                    children: [
                      IgnorePointer(
                        child: SizedBox.square(
                          dimension: (75 * posterSize - 16).clamp(32.0, double.infinity),
                          child: Hero(
                            tag: poster.id,
                            child: Card(
                              margin: EdgeInsets.zero,
                              child: FladderImage(
                                image: poster.getPosters?.primary ?? poster.getPosters?.backDrop?.lastOrNull,
                                placeHolder: Center(
                                  child: Icon(poster.type.icon, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              poster.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                if (subTitle != null) subTitle!,
                                if (poster.subText != null && poster.subText != poster.name)
                                  Flexible(
                                    child: ClickableText(
                                      opacity: 0.45,
                                      text: poster.subText!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (poster.type == FladderItemType.book)
                        if (poster.userData.progress > 0)
                          Card(
                            color: Theme.of(context).colorScheme.primary,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              child: Text(
                                context.localized.page((poster as BookModel).currentPage),
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.onPrimary),
                              ),
                            ),
                          ),
                      if (poster.userData.isFavourite)
                        const Icon(
                          IconsaxPlusBold.heart,
                          color: Colors.red,
                        ),
                      if (AdaptiveLayout.of(context).isDesktop)
                        Tooltip(
                          message: context.localized.options,
                          child: PopupMenuButton(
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
                                  onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
                                  onDeleteSuccesFully: onItemRemoved,
                                  onItemUpdated: onItemUpdated,
                                )
                                .popupMenuItems(useIcons: true),
                          ),
                        )
                    ],
                  ),
                )
              ],
            ),
          ),
        ),
      ),
    );
  }
}
