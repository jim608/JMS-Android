import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jms/screens/photo_viewer/media_viewer/media_gesture_viewer.dart';

void main() {
  late MediaViewerController controller;
  late List<int> items;
  late List<int> displayed;
  late int keysRead;

  setUp(() {
    controller = MediaViewerController();
    items = List.generate(10000, (i) => i);
    displayed = [];
    keysRead = 0;
  });
  Future<void> mount(WidgetTester tester, {bool sideInfo = false, int initial = 9980}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaGestureViewer<int>(
          items: items,
          itemKey: (i) {
            keysRead++;
            return i;
          },
          initialItem: initial,
          controller: controller,
          usesPointer: true,
          sideInfo: sideInfo,
          pageBuilder: (_, i, page) => Center(child: Text('Image $i')),
          infoBuilder: (_, i, placement) => Text('Info ${placement.name} $i'),
          overlayBuilder: (_, i, overlay) => Text('Position ${overlay.index} · $i'),
          onItemChanged: displayed.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('large albums do not rescan all keys on each overlay or item rebuild', (tester) async {
    await mount(tester);
    keysRead = 0;
    for (var i = 0; i < 12; i++) {
      await mount(tester);
    }
    debugPrint('VIEWER album=10000 rebuilds=12 reads=$keysRead');
    expect(keysRead, lessThan(120));
    expect(displayed, [9980]);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(displayed, [9980, 9981]);
  });
  testWidgets('a new selection supersedes a queued move, reordering keeps the item, removal keeps its nearest slot', (
    tester,
  ) async {
    items = [0, 1, 2];
    await mount(tester, initial: 1);
    controller.show(7);
    controller.show(2);
    await tester.pumpAndSettle();
    items.insert(0, 7);
    await mount(tester, initial: 1);
    expect(find.text('Position 3 · 2'), findsOneWidget);
    expect(displayed, [1, 2]);
    items.remove(2);
    await mount(tester, initial: 1);
    expect(find.text('Position 2 · 1'), findsOneWidget);
    expect(displayed, [1, 2, 1]);
  });
  testWidgets('consecutive selections in one frame report only the final image once', (tester) async {
    items = [1, 2, 3];
    await mount(tester, initial: 1);
    controller.show(2);
    controller.show(3);
    await tester.pumpAndSettle();
    expect(displayed, [1, 3]);
    expect(find.text('Position 2 · 3'), findsOneWidget);
  });

  testWidgets('an open information panel follows the same item across phone and desktop layouts', (tester) async {
    items = [12, 13];
    await mount(tester, initial: 12);
    controller.toggleInfo();
    await tester.pumpAndSettle();
    expect(find.text('Info sheet 12'), findsOneWidget);
    await mount(tester, initial: 12, sideInfo: true);
    expect(find.text('Info side 12'), findsOneWidget);
    await mount(tester, initial: 12);
    expect(find.text('Info sheet 12'), findsOneWidget);
    controller.close();
    await tester.pumpAndSettle();
    expect(find.text('Info sheet 12'), findsNothing);
  });
}
