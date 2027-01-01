import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/widgets/shared/jms_scrollbar.dart';

void main() {
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  ]) {
    testWidgets('touch or controller mode gives the library one scrollbar on $platform', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: platform),
          home: Scaffold(
            body: JmsScrollbar(
              controller: controller,
              child: ListView.builder(
                controller: controller,
                itemCount: 50,
                itemBuilder: (_, index) => SizedBox(height: 64, child: Text('Title $index')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySubtype<RawScrollbar>(), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -230));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(0));
      expect(tester.takeException(), isNull);
    });
  }

  for (final restore in [true, false]) {
    testWidgets('library thumb waits for layout when correcting a saved or resized offset, restore=$restore', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 360);
      final controller = ScrollController(initialScrollOffset: restore ? 2400 : 0);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            scrollBehavior: const _ClampedLibrary(),
            home: Scaffold(
              body: JmsScrollbar(
                controller: controller,
                child: ListView.builder(
                  controller: controller,
                  itemCount: 34,
                  itemExtent: 64,
                  itemBuilder: (_, index) => Text('Title $index'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(1280, 720);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(controller.offset, closeTo(controller.position.maxScrollExtent, .1));
      expect(find.text('Title 33'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 260));
      await tester.pumpAndSettle();
      expect(controller.offset, lessThan(controller.position.maxScrollExtent));
      final offset = controller.offset;
      final rect = tester.getRect(find.byType(ListView));
      final total = controller.position.maxScrollExtent + rect.height;
      final y = rect.height * (offset + rect.height / 2) / total;
      final gesture = await tester.startGesture(rect.topRight + Offset(-4, y));
      await tester.pump(const Duration(milliseconds: 140));
      await gesture.moveBy(const Offset(0, 75));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(offset));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

class _ClampedLibrary extends MaterialScrollBehavior {
  const _ClampedLibrary();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const ClampingScrollPhysics();
}
