import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:jms/widgets/shared/item_actions.dart';

class NavigationButton extends ConsumerStatefulWidget {
  final String? label;
  final Widget selectedIcon;
  final Widget icon;
  final Widget? badge;
  final bool navFocusNode;
  final bool horizontal;
  final bool expanded;
  final Function()? onPressed;
  final Function()? onLongPress;
  final Function(TapDownDetails details)? onSecondaryTapDown;
  final List<ItemAction> trailing;
  final Widget? customIcon;
  final bool selected;
  final Duration duration;
  const NavigationButton({
    required this.label,
    required this.selectedIcon,
    required this.icon,
    this.badge,
    this.navFocusNode = false,
    this.horizontal = false,
    this.expanded = false,
    this.onPressed,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.customIcon,
    this.selected = false,
    this.trailing = const [],
    this.duration = InterfaceMotion.feedback,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _NavigationButtonState();
}

class _NavigationButtonState extends ConsumerState<NavigationButton> {
  bool onHover = false;
  bool hasFocus = false;
  @override
  Widget build(BuildContext context) {
    final duration = InterfaceMotion.resolve(context, widget.duration);
    final currentIcon = widget.selected ? widget.selectedIcon : widget.icon;
    final selectionIcon = duration == Duration.zero
        ? currentIcon
        : AnimatedSwitcher(
            duration: duration,
            switchInCurve: InterfaceMotion.curve,
            switchOutCurve: Curves.easeInCubic,
            child: KeyedSubtree(
              key: ValueKey(widget.selected),
              child: currentIcon,
            ),
          );
    final classic = ref.watch(classicInterfaceProvider);
    final cinematic = ref.watch(adaptiveCinematicInterfaceProvider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reverse = cinematic && widget.selected && widget.horizontal;
    final foreground = switch ((cinematic, classic, widget.selected)) {
      (true, _, true) => reverse ? colors.surface : colors.onSurface,
      (true, _, false) => colors.onSurface.withValues(alpha: onHover || hasFocus ? 1 : 0.72),
      (_, false, true) => colors.onPrimaryContainer,
      (_, false, false) => colors.onSurfaceVariant,
      (_, true, true) => widget.expanded ? colors.onPrimary : colors.primary,
      (_, true, false) => colors.onSurface.withValues(alpha: 0.45),
    };
    final isFocused = onHover || hasFocus;
    final background = switch ((cinematic, widget.selected)) {
      (true, _) =>
        reverse
            ? colors.onSurface
            : colors.onSurface.withAlpha(
                widget.selected
                    ? 40
                    : isFocused
                    ? 32
                    : 0,
              ),
      (false, true) when !classic || widget.expanded => classic ? colors.primary : colors.primaryContainer,
      _ => colors.primary.withAlpha(isFocused ? 25 : 0),
    };
    final radius = BorderRadius.circular(cinematic ? 26 : (classic ? 16 : 12));
    final icon =
        widget.customIcon ??
        Stack(
          alignment: Alignment.center,
          children: [
            selectionIcon,
            if (widget.badge != null && !widget.expanded)
              Transform.translate(offset: const Offset(8, -8), child: widget.badge),
          ],
        );
    final button = Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.horizontal ? (cinematic ? 10 : 6) : 0),
      child: InkWell(
        borderRadius: classic ? null : radius,
        focusNode: widget.navFocusNode ? navBarNode : null,
        onHover: (value) => setState(() => onHover = value),
        onFocusChange: (value) => setState(() => hasFocus = value),
        onTap: widget.onPressed,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        onLongPress: widget.onLongPress,
        child: AnimatedContainer(
          duration: duration,
          curve: InterfaceMotion.curve,
          margin: EdgeInsets.zero,
          padding: EdgeInsets.zero,
          decoration: BoxDecoration(
            color: background,
            borderRadius: radius,
            border: Border.all(
              width: cinematic ? 2.0 : 3.0,
              strokeAlign: BorderSide.strokeAlignInside,
              color: (cinematic ? foreground : colors.primary).withValues(
                alpha: (classic ? isFocused : hasFocus) ? 1 : 0,
              ),
            ),
          ),
          child: DefaultTextStyle(
            style: (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
              color: foreground,
              fontWeight: !classic && widget.selected ? FontWeight.w700 : null,
              fontSize: cinematic ? 15 : null,
            ),
            child: IconTheme(
              data: IconThemeData(color: foreground, size: cinematic && widget.horizontal ? 22 : 24),
              child: ExcludeFocusTraversal(
                child: widget.horizontal
                    ? Padding(
                        padding: cinematic
                            ? EdgeInsets.symmetric(horizontal: widget.expanded ? 12 : 0)
                            : widget.customIcon != null
                            ? EdgeInsetsGeometry.zero
                            : const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
                        child: SizedBox(
                          height: cinematic ? 44 : (widget.customIcon != null ? 60 : 35),
                          child: Row(
                            spacing: 4,
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              if (!cinematic)
                                AnimatedContainer(
                                  duration: duration,
                                  curve: InterfaceMotion.curve,
                                  height: widget.selected ? (classic ? 16 : 20) : 0,
                                  margin: const EdgeInsets.only(top: 1.5),
                                  width: classic ? 6 : 3,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(8),
                                    color: colors.primary.withValues(
                                      alpha: widget.selected && (!classic || !widget.expanded) ? 1 : 0,
                                    ),
                                  ),
                                ),
                              if (cinematic && widget.customIcon != null)
                                SizedBox.square(dimension: 36, child: icon)
                              else
                                icon,
                              if (!cinematic || widget.expanded) const SizedBox(width: 6),
                              if (widget.expanded) ...[
                                if (widget.label != null)
                                  Expanded(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(minWidth: 80),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        crossAxisAlignment: CrossAxisAlignment.center,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              widget.label!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              softWrap: false,
                                            ),
                                          ),
                                          if (widget.badge != null) widget.badge!,
                                        ],
                                      ),
                                    ),
                                  ),
                                if (widget.trailing.isNotEmpty && onHover)
                                  PopupMenuButton(
                                    tooltip: context.localized.options,
                                    iconColor: foreground,
                                    iconSize: 18,
                                    itemBuilder: (context) => widget.trailing.popupMenuItems(useIcons: true),
                                  ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : Padding(
                        padding: cinematic || widget.customIcon != null ? EdgeInsets.zero : const EdgeInsets.all(8),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            icon,
                            if (cinematic && widget.label != null)
                              Flexible(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(2, 3, 2, 0),
                                  child: ExcludeSemantics(
                                    child: Text(
                                      widget.label!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11, height: 1.2),
                                    ),
                                  ),
                                ),
                              )
                            else
                              AnimatedContainer(
                                duration: duration,
                                curve: InterfaceMotion.curve,
                                margin: EdgeInsets.only(top: widget.selected ? 4 : 0),
                                height: widget.selected ? 6 : 0,
                                width: widget.selected ? 14 : 0,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  color: colors.primary.withValues(alpha: widget.selected ? 1 : 0),
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      selected: widget.selected ? true : null,
      label: widget.horizontal && widget.expanded ? null : widget.label,
      child: button,
    );
  }
}
