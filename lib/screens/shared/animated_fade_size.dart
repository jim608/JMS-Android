import 'package:material_ui/material_ui.dart';

class AnimatedFadeSize extends StatelessWidget {
  final Duration duration;
  final Widget child;
  final Alignment alignment;
  const AnimatedFadeSize({
    this.duration = const Duration(milliseconds: 125),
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
      curve: Curves.easeInOutCubic,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeInOutCubic,
        switchOutCurve: Curves.easeInOutCubic,
        child: child,
      ),
    );
  }
}
