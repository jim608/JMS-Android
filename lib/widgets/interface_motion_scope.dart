import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/util/jms_smooth_scroll.dart';

/// Keep one stable subtree when accessibility or resource settings change.
/// Direct manipulation and essential timers remain independent of this flag.
class InterfaceMotionScope extends ConsumerWidget {
  const InterfaceMotionScope({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final media = MediaQuery.of(context);
    final reduced =
        media.disableAnimations || ref.watch(lowResourceModeProvider);
    return MediaQuery(
      data: reduced == media.disableAnimations
          ? media
          : media.copyWith(disableAnimations: reduced),
      child: Listener(
        onPointerSignal: (event) =>
            JmsWheelInputObserver.observe(event, enabled: !reduced),
        child: child,
      ),
    );
  }
}
