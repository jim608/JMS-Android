import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jms/widgets/shared/ambient_blur.dart';
import 'package:jms/widgets/shared/ambient_matte.dart';
import 'package:material_ui/material_ui.dart';

import 'ambient_visibility_test.dart' show readPixel, waitForCapture;

class _Movie extends LeafRenderObjectWidget {
  const _Movie({required this.bars, this.caption = true});

  final EdgeInsets bars;
  final bool caption;

  @override
  TextureBox createRenderObject(BuildContext context) =>
      _MovieBox(bars, caption);

  @override
  void updateRenderObject(BuildContext context, _MovieBox renderObject) {
    renderObject
      ..bars = bars
      ..caption = caption
      ..markNeedsPaint();
  }
}

class _MovieBox extends TextureBox {
  _MovieBox(this.bars, this.caption) : super(textureId: 42);

  EdgeInsets bars;
  bool caption;

  @override
  void paint(PaintingContext context, Offset offset) {
    final bounds = offset & size;
    final active = bars.deflateRect(bounds);
    final canvas = context.canvas;
    canvas.drawRect(bounds, Paint()..color = Colors.black);
    canvas.drawRect(active, Paint()..color = const Color(0xff3496ce));
    canvas.drawRect(
      Rect.fromLTRB(active.center.dx, active.top, active.right, active.bottom),
      Paint()..color = const Color(0xffdc862c),
    );
    if (caption) {
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(active.center.dx, active.bottom - 5),
          width: 410,
          height: 30,
        ),
        Paint()..color = Colors.white,
      );
    }
  }
}

void main() {
  const bounds = Rect.fromLTWH(0, 0, 100, 100);
  Rect? detect(int Function(int x, int y) color) {
    final pixels = ByteData(100 * 100 * 4);
    for (int y = 0; y < 100; y++) {
      for (int x = 0; x < 100; x++) {
        pixels.setUint32((y * 100 + x) * 4, color(x, y));
      }
    }
    return AmbientMatte.detect(pixels, 100, bounds)?.content(bounds);
  }

  const black = 0x000000ff;
  const lit = 0xa8b6ddff;
  test('only opaque, symmetric borders around a visible picture count', () {
    expect(detect((x, y) => black), isNull);
    expect(detect((x, y) => lit), isNull);
    expect(detect((x, y) => y < 9 || y > 90 ? 0 : lit), isNull);
    expect(detect((x, y) => y < 9 ? black : lit), isNull);
    expect(detect((x, y) => y < 9 || y > 96 ? black : lit), isNull);
    expect(
      detect((x, y) => x < 8 || x >= 92 ? black : lit),
      const Rect.fromLTRB(8, 0, 92, 100),
    );
  });

  test('central highlights at both edges never extend the inferred bars', () {
    expect(
      detect((x, y) {
        if (y < 3 || y >= 97) return black;
        if (y >= 10 && y < 90) return lit;
        return x < 30 || x >= 70 ? black : lit;
      }),
      const Rect.fromLTRB(0, 3, 100, 97),
    );
  });

  test('sparse subtitle strokes can cross just one edge', () {
    expect(
      detect((x, y) {
        if (y >= 6 && y < 94) return lit;
        if (y == 94 && x >= 35 && x < 50) return 0x171717ff;
        return black;
      }),
      const Rect.fromLTRB(0, 6, 100, 94),
    );
  });

  testWidgets('full Android texture skips blur but still discovers new encoded bars', (tester) async {
    final diagnostics = AmbientBlurDiagnostics();
    Widget scene(EdgeInsets bars) => Directionality(
      textDirection: TextDirection.ltr,
      child: AmbientBlur(
        diagnostics: diagnostics,
        synchronizeToPlayback: true,
        duration: const Duration(milliseconds: 67),
        child: _Movie(bars: bars, caption: false),
      ),
    );
    await tester.pumpWidget(scene(EdgeInsets.zero));
    await tester.pump(const Duration(milliseconds: 70));
    for (var i = 0; i < 20 && diagnostics.inFlight; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
    expect(diagnostics.inFlight, isFalse);
    expect(diagnostics.backgroundFraction, 0);
    expect(diagnostics.allocated, 1);
    expect(diagnostics.released, 1);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 70));
    }
    expect(diagnostics.captures, 0);
    expect(diagnostics.allocated, 1);
    await tester.pumpWidget(scene(const EdgeInsets.symmetric(vertical: 48)));
    await tester.pump(const Duration(milliseconds: 180));
    await waitForCapture(tester, diagnostics, 1);
    expect(diagnostics.videoRect!.top, closeTo(48, 3));
    expect(diagnostics.allocated, 3);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(diagnostics.allocated, diagnostics.released);
  });

  testWidgets(
    'wide phone lights all four margins and leaves the picture and native caption intact',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 591);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      final diagnostics = AmbientBlurDiagnostics();
      Widget scene(EdgeInsets bars, {double spread = .9, int source = 0}) =>
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: Colors.black,
                child: AmbientBlur(
                  diagnostics: diagnostics,
                  spread: spread,
                  frameSource: source,
                  child: Center(
                    child: SizedBox(
                      width: 1050,
                      height: 591,
                      child: _Movie(bars: bars, caption: bars.bottom > 0),
                    ),
                  ),
                ),
              ),
            ),
          );
      Future<List<int>> pixel(int x, int y) =>
          readPixel(tester, key, 'phone', x, y);

      const matte = EdgeInsets.symmetric(vertical: 33);
      await tester.pumpWidget(scene(matte));
      await waitForCapture(tester, diagnostics, 1);
      expect(diagnostics.videoRect!.top, closeTo(33, 1));
      expect(diagnostics.allocated, 2);
      expect((await pixel(305, 24))[2], greaterThan(40));
      expect((await pixel(955, 565))[0], greaterThan(40));
      expect((await pixel(92, 291))[2], greaterThan(40));
      expect((await pixel(1188, 291))[0], greaterThan(40));
      expect((await pixel(106, 25))[2], greaterThan(20));
      expect((await pixel(1173, 565))[0], greaterThan(20));
      expect(await pixel(640, 564), [255, 255, 255, 255]);
      expect(await pixel(305, 33), [52, 150, 206, 255]);
      expect(await pixel(955, 557), [220, 134, 44, 255]);
      expect((await pixel(305, 1))[2], lessThan(5));
      expect((await pixel(305, 3))[2], lessThan(5));

      await tester.pumpWidget(scene(matte, spread: 0));
      expect(await pixel(305, 24), [0, 0, 0, 255]);
      expect(await pixel(640, 564), [255, 255, 255, 255]);
      await tester.pumpWidget(scene(EdgeInsets.zero, source: 1));
      await waitForCapture(tester, diagnostics, 2);
      expect(diagnostics.videoRect!.top, 0);
      expect(await pixel(305, 24), [52, 150, 206, 255]);
      expect(await pixel(955, 565), [220, 134, 44, 255]);
      await tester.pumpWidget(scene(matte, source: 1));
      await tester.pump(const Duration(milliseconds: 4001));
      await waitForCapture(tester, diagnostics, 3);
      expect(diagnostics.videoRect!.top, closeTo(33, 1));
      await tester.pumpWidget(scene(EdgeInsets.zero, source: 1));
      await tester.pump(const Duration(milliseconds: 4001));
      await waitForCapture(tester, diagnostics, 4);
      expect(diagnostics.videoRect!.top, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(diagnostics.allocated, diagnostics.released);
    },
  );
}
