import 'package:material_ui/material_ui.dart';

import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/focus_provider.dart';
import 'package:fladder/util/position_provider.dart';
import 'package:fladder/widgets/shared/ensure_visible.dart';
import 'package:fladder/widgets/shared/item_actions.dart';
import 'package:fladder/widgets/shared/modal_bottom_sheet.dart';

class EnumBox<T> extends StatelessWidget {
  final String? current;
  final Widget? currentWidget;
  final bool autoFocus;
  final bool borderless;
  final String? menuTitle;
  final List<ItemAction> Function(BuildContext context) itemBuilder;
  final Function(bool focused)? onFocusChanged;

  const EnumBox({
    this.current,
    this.currentWidget,
    this.autoFocus = false,
    this.borderless = false,
    this.menuTitle,
    required this.itemBuilder,
    this.onFocusChanged,
    super.key,
  }) : assert(
            current != null || currentWidget != null, "At least one of 'current' or 'currentWidget' must be provided");

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.titleMedium;
    final padding = EdgeInsets.symmetric(horizontal: borderless ? 6 : 12, vertical: 6);
    final itemList = itemBuilder(context);
    final useBottomSheet = AdaptiveLayout.inputDeviceOf(context) != InputDevice.pointer;

    final foreGroundColor = Theme.of(context).colorScheme.onPrimaryContainer;

    final hasMultipleItems = itemList.length > 1;
    final selected = itemList.indexWhere((item) => item is ItemActionButton && item.selected);

    final labelWidget = Padding(
      padding: padding,
      child: Material(
        textStyle: textStyle?.copyWith(fontWeight: FontWeight.bold, color: foreGroundColor),
        color: Colors.transparent,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            Flexible(
              child: currentWidget != null
                  ? DefaultTextStyle.merge(
                      style: textStyle?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: foreGroundColor,
                      ),
                      child: currentWidget!,
                    )
                  : Text(current ?? "", textAlign: TextAlign.start),
            ),
            if (!borderless) const SizedBox(width: 6),
            if (itemList.length > 1)
              Icon(
                Icons.keyboard_arrow_down,
                size: borderless ? 18 : null,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              )
          ],
        ),
      ),
    );
    final position = PositionProvider.of(context);
    final borderRadius = BorderRadius.horizontal(
      left:
          position == null || position == PositionContext.first ? const Radius.circular(16) : const Radius.circular(4),
      right:
          position == null || position == PositionContext.last ? const Radius.circular(16) : const Radius.circular(4),
    );
    return Container(
      decoration: BoxDecoration(
        color: borderless
            ? null
            : Theme.of(context).colorScheme.primaryContainer.withAlpha(hasMultipleItems ? 255 : 100),
        borderRadius: borderRadius,
        border: borderless
            ? null
            : BoxBorder.all(
                color: Theme.of(context).colorScheme.primaryContainer,
                strokeAlign: BorderSide.strokeAlignInside,
                width: 1,
              ),
      ),
      clipBehavior: Clip.hardEdge,
      child: useBottomSheet
          ? FocusButton(
              child: labelWidget,
              darkOverlay: false,
              autoFocus: autoFocus,
              borderRadius: borderRadius,
              onFocusChanged: onFocusChanged ??
                  (value) {
                    if (value) {
                      context.ensureVisible();
                    }
                  },
              onTap: hasMultipleItems ? () => _showChoices(context, itemList, selected) : null,
            )
          : PopupMenuButton(
              tooltip: '',
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              enabled: hasMultipleItems,
              initialValue: selected < 0 ? null : selected,
              itemBuilder: (context) => [
                for (final (index, item) in itemList.indexed)
                  if (item is ItemActionButton)
                    item.toPopupMenuItem(value: index)
                  else
                    item.toPopupMenuItem(),
              ],
              padding: padding,
              child: labelWidget,
              requestFocus: true,
            ),
    );
  }

  void _showChoices(BuildContext context, List<ItemAction> items, int selected) {
    final selectedKey = selected < 0 ? null : GlobalKey();
    showBottomSheetPill(
      context: context,
      content: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 6),
          if (menuTitle != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(menuTitle!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
            ),
          for (var i = 0; i < items.length; i++)
            if (i == selected)
              Semantics(key: selectedKey, selected: true, child: items[i].toListItem(context))
            else
              items[i].toListItem(context),
        ],
      ),
    );
    // Autofocus alone leaves a selected track offscreen in a long list.
    if (selectedKey != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = selectedKey.currentContext;
        if (target != null) Scrollable.ensureVisible(target, alignment: .5);
      });
    }
  }
}

class EnumSelection<T> extends StatelessWidget {
  final Widget label;
  final String current;
  final Widget? currentWidget;
  final List<ItemAction> Function(BuildContext context) itemBuilder;
  const EnumSelection({
    super.key,
    required this.label,
    required this.current,
    this.currentWidget,
    required this.itemBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      textStyle: Theme.of(context).textTheme.titleMedium,
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          runAlignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.titleMedium,
              child: label,
            ),
            EnumBox(current: current, currentWidget: currentWidget, itemBuilder: itemBuilder),
          ].toList(),
        ),
      ),
    );
  }
}
