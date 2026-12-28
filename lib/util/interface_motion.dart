import 'package:material_ui/material_ui.dart';

abstract final class InterfaceMotion {
  static const feedback = Duration(milliseconds: 140);
  static const transition = Duration(milliseconds: 220);
  static const curve = Curves.easeOutCubic;

  static Duration resolve(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;

  static Duration of(BuildContext context, {bool quick = false}) =>
      resolve(context, quick ? feedback : transition);
}
