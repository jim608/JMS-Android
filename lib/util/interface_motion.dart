import 'package:material_ui/material_ui.dart';

abstract final class InterfaceMotion {
  static const feedback = Duration(milliseconds: 140);
  static const transition = Duration(milliseconds: 220);

  static Duration of(BuildContext context, {bool quick = false}) => MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : quick
      ? feedback
      : transition;
}
