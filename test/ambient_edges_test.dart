import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/settings/ambient_edges_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/widgets/shared/ambient_blur.dart';
import 'package:jms/widgets/shared/ambient_controls.dart';
import 'package:jms/widgets/shared/ambient_matte.dart';

void main() {
  testWidgets(
    'top and bottom default on and persist independently of zoom and master',
    (tester) async {
      SharedPreferences.setMockInitialValues({'other': true});
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer create() => ProviderContainer(
        overrides: [
          sharedUtilityProvider.overrideWith(
            (ref) => SharedUtility(ref: ref, sharedPreferences: prefs),
          ),
        ],
      );
      final container = create();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Material(child: AmbientEdgesToggle())),
        ),
      );
      expect(container.read(ambientTopBottomProvider), isTrue);
      await tester.tap(find.byKey(const Key('ambient-top-bottom')));
      await tester.pumpAndSettle();
      final reopened = create();
      addTearDown(reopened.dispose);
      expect(reopened.read(ambientTopBottomProvider), isFalse);
      expect(prefs.getBool('other'), isTrue);
      await tester.tap(find.byKey(const Key('ambient-top-bottom')));
      await tester.pumpAndSettle();
      expect(prefs.getBool(AmbientTopBottom.key), isTrue);
    },
  );

  for (final encoded in [true, false]) {
    test(
      'edge mask keeps side glow and picture intact, encoded=$encoded',
      () async {
        final input = ui.PictureRecorder();
        const size = Size(100, 80);
        const picture = Rect.fromLTRB(20, 20, 80, 60);
        final texture = encoded ? const Rect.fromLTRB(20, 0, 80, 80) : picture;
        Canvas(input).drawColor(Colors.red, BlendMode.src);
        final source = input.endRecording();
        final frame = await source.toImage(12, 12);
        addTearDown(source.dispose);
        addTearDown(frame.dispose);
        for (final on in [true, false]) {
          final output = ui.PictureRecorder();
          final canvas = Canvas(output)..drawColor(Colors.black, BlendMode.src);
          AmbientFramePainter(
            oldImage: null,
            image: frame,
            blend: const AlwaysStoppedAnimation(1.0),
            opacity: 1,
            spread: 1,
            topBottom: on,
            videoRect: texture,
            viewport: size,
            matte: encoded ? AmbientMatte.visible(texture, picture) : null,
            vignetteColor: Colors.black,
          ).paint(canvas, size);
          final render = output.endRecording();
          final pixels = await render.toImage(100, 80);
          final data = (await pixels.toByteData())!;
          int red(int x, int y) => data.getUint8(4 * (y * 100 + x));
          expect(red(50, 14), on ? greaterThan(0) : equals(0));
          expect(red(50, 65), on ? greaterThan(0) : equals(0));
          expect(red(50, 40), 0);
          expect(red(14, 40), greaterThan(0));
          expect(red(85, 40), greaterThan(0));
          pixels.dispose();
          render.dispose();
        }
      },
    );
  }
}
