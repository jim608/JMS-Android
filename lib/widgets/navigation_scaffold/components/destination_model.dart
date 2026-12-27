import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';

import 'package:jms/widgets/navigation_scaffold/components/adaptive_fab.dart';
import 'package:jms/widgets/navigation_scaffold/components/navigation_button.dart';

class DestinationModel {
  final String label;
  final Widget? icon;
  final Widget? selectedIcon;
  final PageRouteInfo? route;
  final Function()? action;
  final Function()? onLongPress;
  final Function(TapDownDetails details)? onSecondaryTapDown;
  final String? tooltip;
  final Widget? badge;
  final AdaptiveFab? floatingActionButton;

  DestinationModel({
    required this.label,
    this.icon,
    this.selectedIcon,
    this.route,
    this.action,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.tooltip,
    this.badge,
    this.floatingActionButton,
  });

  NavigationButton toNavigationButton(bool selected, bool horizontal, bool expanded,
      {bool navFocusNode = false, Widget? customIcon}) {
    return NavigationButton(
      label: label,
      selected: selected,
      navFocusNode: navFocusNode,
      badge: badge,
      onPressed: action,
      onLongPress: onLongPress,
      onSecondaryTapDown: onSecondaryTapDown,
      horizontal: horizontal,
      expanded: expanded,
      customIcon: customIcon,
      selectedIcon: selectedIcon!,
      icon: icon!,
    );
  }
}
