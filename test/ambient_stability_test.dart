import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jms/widgets/shared/ambient_blur.dart';
import 'package:material_ui/material_ui.dart';

import 'ambient_visibility_test.dart'
    show
        SyntheticVideoTexture,
        portraitSurface,
        readPixel,
        scene,
        waitForCapture;

void main() {
  const nativeTextures = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.windows,
  });

  testWidgets(
    'a capture returned after the video closed releases its image without touching the dead widget',
    (tester) async {
      final capture = Completer<ui.Image?>();
      final meter = AmbientBlurDiagnostics();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: AmbientBlur(
            diagnostics: meter,
            captureFrame: (_) => capture.future,
            child: const Center(
              child: SizedBox(
                width: 500,
                height: 200,
                child: SyntheticVideoTexture(color: Colors.blue),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(meter.inFlight, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(Colors.red, ui.BlendMode.src);
      final picture = recorder.endRecording();
      final thumbnail = picture.toImageSync(16, 9);
      picture.dispose();
      capture.complete(thumbnail);
      await tester.pump();
      expect(meter.captures, 0);
      expect(meter.inFlight, isFalse);
      expect(meter.released, 1);
      expect(meter.released, meter.allocated);
      expect(thumbnail.debugDisposed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  for (final zeroOpacity in [true, false]) {
    testWidgets(
      'hidden light skips fallback captures and can resume, zero opacity: $zeroOpacity',
      (tester) async {
        final meter = AmbientBlurDiagnostics();
        Widget fallback(bool hidden) => Directionality(
          textDirection: TextDirection.ltr,
          child: AmbientBlur(
            opacity: hidden && zeroOpacity ? 0 : 1,
            spread: hidden && !zeroOpacity ? 0 : 1,
            diagnostics: meter,
            child: const SizedBox.expand(
              child: ColoredBox(color: Colors.orange),
            ),
          ),
        );
        await tester.pumpWidget(fallback(true));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 80));
          if (meter.inFlight) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)),
            );
          }
        }
        await tester.pump();
        expect(meter.allocated, 0);
        expect(meter.captures, 0);
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(meter.running, isFalse);
        await tester.pumpWidget(fallback(false));
        await tester.pump(const Duration(milliseconds: 16));
        await waitForCapture(tester, meter, 1);
        expect(meter.running, isTrue);
        await tester.pumpWidget(fallback(true));
        await tester.pump();
        expect(meter.retainedBytes, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(meter.allocated, meter.released);
      },
    );
  }

  testWidgets(
    'a static landscape video keeps both halos steady between captures',
    (tester) async {
      tester.view.physicalSize = const Size(2340, 1080);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      final meter = AmbientBlurDiagnostics();
      const video = SizedBox(
        width: 640,
        height: 360,
        child: SyntheticVideoTexture(color: Color(0xff9c7048)),
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: key,
            child: ColoredBox(
              color: Colors.black,
              child: AmbientBlur(
                diagnostics: meter,
                opacity: 1,
                child: const Center(child: video),
              ),
            ),
          ),
        ),
      );
      await waitForCapture(tester, meter, 1);
      // Frames at the sampling interval alone would miss the rising light
      // between two captures and the drop when the next transition starts.
      Future<void> advance(Duration delta) async {
        await tester.pump(delta);
        for (var j = 0; j < 30 && meter.inFlight; j++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        expect(meter.inFlight, isFalse);
        await tester.pump();
      }

      for (var i = 0; i < 6; i++) {
        await advance(const Duration(milliseconds: 75));
      }
      final samples = meter.captures;
      final left = <int>[];
      final right = <int>[];
      for (var i = 0; i < 12; i++) {
        await advance(const Duration(microseconds: 8333));
        left.add((await readPixel(tester, key, 'left', 48, 180)).first);
        right.add((await readPixel(tester, key, 'right', 731, 180)).first);
      }
      expect(meter.captures, greaterThan(samples));
      expect(await readPixel(tester, key, 'picture', 390, 180), [
        156,
        112,
        72,
        255,
      ]);
      for (final side in [left, right]) {
        expect(side.first, greaterThan(30));
        expect(side, everyElement(closeTo(side.first, 1)));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(meter.failures, 0);
      expect(meter.allocated, meter.released);
    },
    variant: nativeTextures,
    skip: kIsWeb,
  );

  for (final missing in [Colors.black, Colors.transparent]) {
    testWidgets(
      'one blank texture ($missing) is ignored but sustained black is followed',
      (tester) async {
        portraitSurface(tester);
        final key = GlobalKey();
        final diagnostics = AmbientBlurDiagnostics();
        Future<int> glow() async =>
            (await readPixel(tester, key, 'halo', 200, 160)).first;
        Future<void> sample(Color color) async {
          await tester.pumpWidget(
            scene(key, diagnostics, color: color),
            duration: const Duration(milliseconds: 67),
          );
          for (var i = 0; i < 30 && diagnostics.inFlight; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
          expect(diagnostics.inFlight, isFalse);
          await tester.pump();
        }

        await tester.pumpWidget(scene(key, diagnostics, color: Colors.white));
        await waitForCapture(tester, diagnostics, 1);
        final reference = await glow();
        expect(reference, greaterThan(55));
        await sample(missing);
        await sample(Colors.white);
        expect(await glow(), closeTo(reference, 2));
        await sample(const Color(0xff404040));
        await sample(Colors.white);
        final low = await glow();
        expect(low, inExclusiveRange(reference * .55, reference * .95));
        for (var i = 0; i < 9; i++) {
          await sample(Colors.black);
        }
        expect(await glow(), lessThan(5));
        expect(diagnostics.failures, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(diagnostics.allocated, diagnostics.released);
      },
      variant: nativeTextures,
      skip: kIsWeb,
    );
  }

  testWidgets('a missed capture cannot replay the previous color transition', (
    tester,
  ) async {
    portraitSurface(tester);
    final key = GlobalKey();
    final diagnostics = AmbientBlurDiagnostics();
    await tester.pumpWidget(scene(key, diagnostics, color: Colors.red));
    await waitForCapture(tester, diagnostics, 1);
    await tester.pumpWidget(
      scene(key, diagnostics, color: Colors.blue),
      duration: const Duration(milliseconds: 67),
    );
    await waitForCapture(tester, diagnostics, 2);
    diagnostics.beforeCapture = () async =>
        throw StateError('unavailable texture');
    await tester.pump(const Duration(milliseconds: 67));
    await tester.pump();
    expect(diagnostics.failures, 1);
    final painter = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((widget) => widget.painter)
        .whereType<AmbientFramePainter>()
        .single;
    expect(painter.blend.value, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(diagnostics.allocated, diagnostics.released);
  });
}
