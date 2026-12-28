import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/keyboard/slide_in_keyboard.dart';
import 'package:jms/widgets/shared/modal_side_sheet.dart';

Widget surface(
  ViewSize view,
  TargetPlatform platform,
  InputDevice device, {
  bool reduced = false,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
    child: AdaptiveLayout(
      data: AdaptiveLayoutModel(
        viewSize: view,
        layoutMode: LayoutMode.single,
        platform: platform,
        inputDevice: device,
        isDesktop: view == ViewSize.desktop,
        controllerMode: device == InputDevice.dPad,
        controller: const {},
        posterDefaults: const PosterDefaults(size: 240, ratio: .55),
        sideBarWidth: 0,
        topBarHeight: 0,
        statusBarHeight: 0,
      ),
      child: child!,
    ),
  ),
  home: const Scaffold(
    body: CustomKeyboardWrapper(child: SizedBox.expand(key: ValueKey('body'))),
  ),
);

void main() {
  for (final (view, platform, device, size) in [
    (
      ViewSize.phone,
      TargetPlatform.android,
      InputDevice.touch,
      const Size(360, 800),
    ),
    (
      ViewSize.phone,
      TargetPlatform.iOS,
      InputDevice.touch,
      const Size(390, 844),
    ),
    (
      ViewSize.tablet,
      TargetPlatform.android,
      InputDevice.touch,
      const Size(1024, 768),
    ),
    (
      ViewSize.tablet,
      TargetPlatform.linux,
      InputDevice.dPad,
      const Size(1280, 800),
    ),
    (
      ViewSize.desktop,
      TargetPlatform.windows,
      InputDevice.pointer,
      const Size(1366, 768),
    ),
    (
      ViewSize.desktop,
      TargetPlatform.linux,
      InputDevice.pointer,
      const Size(1440, 900),
    ),
    (
      ViewSize.desktop,
      TargetPlatform.macOS,
      InputDevice.pointer,
      const Size(1280, 720),
    ),
    (
      ViewSize.television,
      TargetPlatform.android,
      InputDevice.dPad,
      const Size(1920, 1080),
    ),
  ]) {
    testWidgets('reduced overlays remain usable on $view $platform', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(() {
        JmsSnack().clearAll();
        isKeyboardOpen.value = false;
      });
      await tester.pumpWidget(surface(view, platform, device, reduced: true));
      final body = find.byKey(const ValueKey('body'));
      final context = tester.element(body);
      isKeyboardOpen.value = true;
      await tester.pump();
      expect(tester.getSize(body).width, closeTo(size.width * .75, .01));
      isKeyboardOpen.value = false;
      await tester.pump();
      expect(tester.getSize(body).width, size.width);
      JmsSnack.show(
        'Saved',
        context: context,
        showCloseButton: true,
        permanent: true,
      );
      await tester.pump();
      expect(find.text('Saved').hitTestable(), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump();
      expect(find.text('Saved'), findsNothing);
      var dismissed = 0;
      final done = showModalSideSheet(
        context,
        content: const Text('Options'),
        closeButton: true,
        onDismiss: () => dismissed++,
      );
      await tester.pump();
      expect(find.text('Options').hitTestable(), findsOneWidget);
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      await done;
      expect(dismissed, 1);
      expect(tester.takeException(), isNull);
    });
  }

  for (final phone in [true, false]) {
    testWidgets(
      'swipe completes without rebuilding a dismissed notification, phone=$phone',
      (tester) async {
        addTearDown(JmsSnack().clearAll);
        await tester.pumpWidget(
          phone
              ? surface(
                  ViewSize.phone,
                  TargetPlatform.android,
                  InputDevice.touch,
                )
              : surface(
                  ViewSize.desktop,
                  TargetPlatform.windows,
                  InputDevice.pointer,
                ),
        );
        JmsSnack.show(
          'Saved',
          context: tester.element(find.byType(Scaffold)),
          permanent: true,
        );
        await tester.pumpAndSettle();
        await tester.drag(
          find.text('Saved'),
          phone ? const Offset(0, 200) : const Offset(-480, 0),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Saved'), findsNothing);
      },
    );
  }

  testWidgets('a closing notification cannot run the action twice', (
    tester,
  ) async {
    addTearDown(JmsSnack().clearAll);
    await tester.pumpWidget(
      surface(ViewSize.desktop, TargetPlatform.windows, InputDevice.pointer),
    );
    var actions = 0;
    JmsSnack.show(
      'Saved',
      context: tester.element(find.byType(Scaffold)),
      permanent: true,
      actionLabel: 'Undo',
      onActionPressed: () => actions++,
    );
    await tester.pumpAndSettle();
    final target = tester.getCenter(find.text('Undo'));
    await tester.tapAt(target);
    await tester.pump();
    await tester.tapAt(target);
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(find.text('Undo'), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
  });
}
