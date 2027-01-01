import 'package:material_ui/material_ui.dart';

class JmsScrollbar extends StatelessWidget {
  final ScrollController controller;
  final Widget child;
  final bool visible;
  const JmsScrollbar({required this.controller, required this.child, this.visible = true, super.key});

  @override
  Widget build(BuildContext context) {
    if (!visible) return child;
    final colors = Theme.of(context).colorScheme;
    // Use the viewport's actual scroll metrics. A separately accumulated
    // thumb offset can go offscreen after restoring a list or rotating.
    return ScrollbarTheme(
      data: ScrollbarTheme.of(context).copyWith(
        radius: const Radius.circular(5),
        thickness: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.dragged) ? 24 : 8),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.dragged)
              ? colors.secondary
              : colors.secondaryContainer.withValues(alpha: .75),
        ),
      ),
      child: Scrollbar(
        controller: controller,
        interactive: true,
        thumbVisibility: false,
        child: ScrollConfiguration(behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false), child: child),
      ),
    );
  }
}
