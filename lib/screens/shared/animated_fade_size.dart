import 'package:material_ui/material_ui.dart';

import 'package:jms/util/interface_motion.dart';

class AnimatedFadeSize extends StatelessWidget {
  final Duration duration;
  final Widget child;
  final Alignment alignment;
  const AnimatedFadeSize({
    this.duration = InterfaceMotion.feedback,
    required this.child,
    this.alignment = Alignment.center,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    if (duration == Duration.zero || MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedSize(
      duration: duration,
      alignment: alignment,
      curve: InterfaceMotion.curve,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: InterfaceMotion.curve,
        switchOutCurve: Curves.easeInCubic,
        child: child,
      ),
    );
  }
}
