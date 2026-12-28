import 'package:material_ui/material_ui.dart';

import 'package:jms/util/interface_motion.dart';

extension WidgetExtensions on Widget {
  Widget padding(EdgeInsets insets) {
    return Padding(
      padding: insets,
      child: this,
    );
  }

  Widget setKey(Key? key) {
    return Center(
      key: key,
      child: this,
    );
  }

  Widget withControlVisibility(BuildContext context, bool visible) {
    return AnimatedOpacity(
      duration: InterfaceMotion.of(context, quick: true),
      curve: InterfaceMotion.curve,
      opacity: visible ? 1 : 0.10,
      child: this,
    );
  }
}
