import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:jms/util/refresh_state.dart';
import 'package:jms/widgets/shared/async_button_state.dart';
import 'package:jms/widgets/shared/ensure_visible.dart';

class SelectableIconButton extends StatefulWidget {
  final FutureOr<void>? Function()? onPressed;
  final String? label;
  final IconData icon;
  final IconData? selectedIcon;
  final bool selected;
  final Color? backgroundColor;
  final Color? iconColor;
  final bool refreshOnEnd;
  final bool autofocus;
  const SelectableIconButton({
    required this.onPressed,
    this.selected = false,
    required this.icon,
    this.selectedIcon,
    this.label,
    this.backgroundColor,
    this.iconColor,
    this.refreshOnEnd = true,
    this.autofocus = false,
    super.key,
  });

  @override
  State<SelectableIconButton> createState() => _SelectableIconButtonState();
}

class _SelectableIconButtonState extends State<SelectableIconButton> with AsyncButtonState {
  Future<void> _activate() async {
    try {
      await widget.onPressed?.call();
    } finally {
      if (mounted && widget.refreshOnEnd) await context.refreshData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final chosen = widget.selected && widget.selectedIcon != null;
    final theme = Theme.of(context).colorScheme;
    final buttonState = WidgetStateProperty.resolveWith((states) {
      return BorderSide(
        width: 2,
        color: theme.onPrimaryContainer.withValues(alpha: states.contains(WidgetState.focused) ? 0.9 : 0.0),
      );
    });
    return Tooltip(
      excludeFromSemantics: true,
      message: widget.label ?? "",
      child: ElevatedButton(
        autofocus: widget.autofocus,
        style: ButtonStyle(
          side: buttonState,
          elevation: const WidgetStatePropertyAll(0),
          backgroundColor: WidgetStatePropertyAll(
            widget.backgroundColor ?? (widget.selected ? theme.primaryContainer : theme.surfaceContainerLow),
          ),
          iconColor: WidgetStatePropertyAll(widget.iconColor ?? (widget.selected ? theme.onPrimaryContainer : null)),
          foregroundColor: WidgetStatePropertyAll(
            widget.iconColor ?? (widget.selected ? theme.onPrimaryContainer : null),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        ),
        onFocusChange: (focused) {
          if (focused) context.ensureVisible(alignment: 1.0);
        },
        onPressed: action(widget.onPressed == null ? null : _activate),
        child: Semantics(
          selected: widget.selectedIcon != null || widget.selected ? widget.selected : null,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 10, horizontal: widget.label != null ? 18 : 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                content(
                  Opacity(
                    opacity: chosen || widget.selectedIcon == null ? 1 : .65,
                    child: Icon(
                      chosen ? widget.selectedIcon : widget.icon,
                      key: Key(chosen ? 'selected-on' : 'selected-off'),
                      size: 24,
                    ),
                  ),
                  widget.iconColor ?? (widget.selected ? theme.onPrimaryContainer : theme.primary),
                ),
                if (widget.label case final label?) Flexible(child: Text(label)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
