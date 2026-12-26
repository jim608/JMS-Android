import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jms/widgets/shared/ambient_blur.dart';
import 'package:material_ui/material_ui.dart';

import 'ambient_visibility_test.dart'
    show portraitSurface, readPixel, scene, waitForCapture;

void main() {
  for (final missing in [Colors.black, Colors.transparent]) {
    testWidgets(
      'Android rejects one blank texture ($missing) but follows sustained black',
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
