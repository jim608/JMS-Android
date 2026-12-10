import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/providers/settings/home_settings_provider.dart';

class NestedBottomAppBar extends ConsumerWidget {
  final Widget child;
  const NestedBottomAppBar({required this.child, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cinematic = ref.watch(adaptiveCinematicInterfaceProvider);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(8.0).copyWith(bottom: MediaQuery.paddingOf(context).bottom + 8),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow.withValues(alpha: 0.965),
          border: cinematic ? Border.all(color: colors.outlineVariant) : null,
          borderRadius: BorderRadiusDirectional.circular(24),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: child,
        ),
      ),
    );
  }
}
