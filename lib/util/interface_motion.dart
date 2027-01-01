import 'package:material_ui/material_ui.dart';

abstract final class InterfaceMotion {
  static const feedback = Duration(milliseconds: 140);
  static const transition = Duration(milliseconds: 220);
  static const curve = Curves.easeOutCubic;

  static Duration resolve(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;

  static Duration of(BuildContext context, {bool quick = false}) =>
      resolve(context, quick ? feedback : transition);

  static Widget resize({
    required Duration duration,
    required Widget child,
    AlignmentGeometry alignment = Alignment.center,
    Curve curve = Curves.linear,
  }) {
    // A zero-duration AnimatedSize finishes synchronously during layout and
    // can invalidate its own RenderObject when async metadata changes size.
    if (duration == Duration.zero) return child;
    return AnimatedSize(
      duration: duration,
      alignment: alignment,
      curve: curve,
      child: child,
    );
  }
}
