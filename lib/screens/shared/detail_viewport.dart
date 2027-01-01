import 'package:material_ui/material_ui.dart';

import 'package:jms/util/adaptive_layout/adaptive_layout.dart';

class DetailViewport extends StatelessWidget {
  const DetailViewport({super.key, required this.child, required this.toolbar});

  final Widget child;
  final List<Widget> toolbar;

  static bool separatesToolbar(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.height < 500 && size.width > size.height && AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad;
  }

  static double headingInset(BuildContext context) => separatesToolbar(context)
      ? 12
      : MediaQuery.paddingOf(context).top + AdaptiveLayout.of(context).topBarHeight + kToolbarHeight + 24;

  @override
  Widget build(BuildContext context) {
    // In a short window the user may need to scroll just to reach Play.
    // Give the toolbar its own space so titles and buttons cannot pass under it.
    final separate = separatesToolbar(context);
    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (separate) ...toolbar,
            Expanded(child: child),
          ],
        ),
        if (!separate) ...toolbar,
      ],
    );
  }
}
