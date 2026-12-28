import 'package:material_ui/material_ui.dart';

import 'package:jms/util/interface_motion.dart';

class AnimatedVisibility extends StatelessWidget {
  final Widget? child;
  final bool visible;
  final double hiddenHeight;
  final Duration duration;
  const AnimatedVisibility({
    required this.child,
    required this.visible,
    this.hiddenHeight = 16,
    this.duration = InterfaceMotion.transition,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: InterfaceMotion.resolve(context, duration),
      curve: InterfaceMotion.curve,
      opacity: visible ? 1 : 0,
      child: IgnorePointer(
        ignoring: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: ExcludeFocus(
            excluding: !visible,
            child: TickerMode(
              enabled: visible,
              child: SizedBox(
                height: visible ? null : hiddenHeight,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
