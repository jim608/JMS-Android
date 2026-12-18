import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transparent_image/transparent_image.dart';

import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/trick_play_model.dart';
import 'package:jms/util/controller_input.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/widgets/shared/controller_guide.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';
import 'package:jms/widgets/shared/trick_play_image.dart';

class _Image extends ImageData {
  _Image(String id) : super(path: 'memory/$id', key: id);

  @override
  final imageProvider = MemoryImage(Uint8List.fromList(kTransparentImage));
}

void main() {
  final sheet = TrickPlayModel(
    width: 120,
    height: 80,
    tileWidth: 2,
    tileHeight: 2,
    thumbnailCount: 8,
    interval: const Duration(seconds: 1),
    images: const ['first', 'second'],
  );

  test('preview sheet and offset refer to the same thumbnail at both endpoints', () {
    expect(sheet.getTile(const Duration(seconds: -1)), 'first');
    expect(sheet.offset(const Duration(seconds: -1)), Offset.zero);
    expect(sheet.getTile(const Duration(seconds: 4)), 'second');
    expect(sheet.offset(const Duration(seconds: 4)), Offset.zero);
    expect(sheet.getTile(const Duration(seconds: 8)), 'second');
    expect(sheet.offset(const Duration(seconds: 8)), const Offset(120, 80));
    expect(sheet.getTile(const Duration(seconds: 100)), 'second');
    for (final invalid in [
      sheet.copyWith(interval: Duration.zero),
      sheet.copyWith(tileWidth: 0),
      sheet.copyWith(thumbnailCount: 0),
      sheet.copyWith(height: 0),
    ]) {
      expect(invalid.hasPreview, isFalse);
      expect(invalid.getTile(Duration.zero), isNull);
      expect(invalid.offset(Duration.zero), Offset.zero);
    }
  });

  test('moving within one decoded sheet repaints only when the thumbnail changes', () async {
    final image = await createTestImage(width: 240, height: 160, cache: false);
    addTearDown(image.dispose);
    TrickPlayPainter preview(int millis) =>
        TrickPlayPainter(image, sheet.offset(Duration(milliseconds: millis)), sheet);
    expect(preview(950).shouldRepaint(preview(0)), isFalse);
    expect(preview(1000).shouldRepaint(preview(950)), isTrue);
    expect(preview(2000).shouldRepaint(preview(1000)), isTrue);
  });

  testWidgets('missing trick play sheet shows fallback without blocking the slider', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: TrickPlayImage(
            sheet.copyWith(images: const ['first']),
            position: const Duration(seconds: 6),
            fallback: const Text('chapter'),
          ),
        ),
      ),
    );
    expect(find.text('chapter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('direction repeat throttle never suppresses taps, direction changes or release', () {
    final gate = ControllerRepeatGate();
    const right = LogicalKeyboardKey.arrowRight;
    const physical = PhysicalKeyboardKey.arrowRight;
    KeyRepeatEvent repeat(int ms) => KeyRepeatEvent(
      logicalKey: right,
      physicalKey: physical,
      timeStamp: Duration(milliseconds: ms),
    );
    expect(gate.skip(const KeyDownEvent(logicalKey: right, physicalKey: physical, timeStamp: Duration.zero)), isFalse);
    expect(gate.skip(repeat(30)), isTrue);
    expect(gate.skip(repeat(90)), isFalse);
    expect(
      gate.skip(const KeyUpEvent(logicalKey: right, physicalKey: physical, timeStamp: Duration(milliseconds: 95))),
      isFalse,
    );
    expect(
      gate.skip(const KeyDownEvent(logicalKey: right, physicalKey: physical, timeStamp: Duration(milliseconds: 96))),
      isFalse,
    );
    expect(
      gate.skip(
        const KeyRepeatEvent(
          logicalKey: LogicalKeyboardKey.arrowLeft,
          physicalKey: PhysicalKeyboardKey.arrowLeft,
          timeStamp: Duration(milliseconds: 97),
        ),
      ),
      isFalse,
    );
  });

  testWidgets('View opens the button guide and B restores the focused control', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => ControllerNavigation(onBack: () {}, child: child!),
        home: Scaffold(
          body: TextButton(autofocus: true, focusNode: focus, onPressed: () {}, child: const Text('Open')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonSelect);
    await tester.pumpAndSettle();
    expect(find.byType(ControllerGuide), findsOneWidget);
    expect(find.text('Hold A'), findsOneWidget);
    expect(find.text('L1 / R1'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonB);
    await tester.pumpAndSettle();
    expect(find.byType(ControllerGuide), findsNothing);
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('offstage images do not start speculative loads', (tester) async {
    final first = _Image('visible');
    final adjacent = _Image('hidden');
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: TickerMode(enabled: false, child: JmsImage(image: first, preload: adjacent))),
    ));
    await tester.pump(InterfaceMotion.feedback);
    expect(PaintingBinding.instance.imageCache.containsKey(adjacent.imageProvider), isFalse);
  });

  testWidgets('only the settled adjacent image is queued, using the same memory cache', (tester) async {
    final first = _Image('first');
    final skipped = _Image('skip');
    final adjacent = _Image('next');
    Widget page(_Image next) => ProviderScope(
      child: MaterialApp(
        home: JmsImage(image: first, preload: next),
      ),
    );
    final cache = PaintingBinding.instance.imageCache;
    await tester.pumpWidget(page(skipped));
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpWidget(page(adjacent));
    await tester.pump(InterfaceMotion.feedback);
    expect(cache.containsKey(skipped.imageProvider), isFalse);
    expect(cache.containsKey(adjacent.imageProvider), isTrue);
    await tester.pumpAndSettle();
  });
}
