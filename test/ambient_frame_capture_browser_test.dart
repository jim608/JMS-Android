@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:ui' as ui;

import 'package:jms/util/ambient_frame_capture_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mpv;
import 'package:web/web.dart' as web;

mpv.WebPlayer _player() {
  final player = mpv.WebPlayer(configuration: const mpv.PlayerConfiguration());
  addTearDown(player.dispose);
  return player;
}

web.HTMLVideoElement _element(mpv.WebPlayer player) =>
    (player as dynamic).element as web.HTMLVideoElement;

void main() {
  test(
    'canvas capture owns its colours, orientation and alpha after release',
    () async {
      final canvas = web.HTMLCanvasElement()
        ..width = 3
        ..height = 2;
      final context = canvas.context2D;
      context
        ..fillStyle = '#ff0000'.toJS
        ..fillRect(0, 0, 1, 1)
        ..fillStyle = '#0000ff'.toJS
        ..fillRect(2, 1, 1, 1)
        ..fillStyle = 'rgba(0,255,0,0.5)'.toJS
        ..fillRect(1, 0, 1, 1);
      final frame = (await copyAmbientCanvas(canvas))!;
      addTearDown(frame.dispose);
      canvas
        ..width = 0
        ..height = 0
        ..remove();
      expect((frame.width, frame.height), (3, 2));
      final bytes = (await frame.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      ))!;
      expect(bytes.getUint32(0), 0xff0000ff);
      expect(bytes.getUint32(20), 0x0000ffff);
      expect(bytes.getUint32(8), 0);
      final alpha = bytes.getUint8(7);
      expect(alpha, inInclusiveRange(127, 128));
      expect(bytes.getUint8(5), 255);

      // Draw over opaque black to catch incorrect or double premultiplication.
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..drawColor(const ui.Color(0xff000000), ui.BlendMode.src)
        ..drawImage(frame, ui.Offset.zero, ui.Paint());
      final picture = recorder.endRecording();
      addTearDown(picture.dispose);
      final blended = await picture.toImage(3, 2);
      addTearDown(blended.dispose);
      final pixels = (await blended.toByteData())!;
      expect(pixels.getUint8(5), closeTo(alpha, 1));
      expect(pixels.getUint8(7), 255);
    },
  );

  test('empty canvases have no frame', () async {
    final canvas = web.HTMLCanvasElement()..width = 0;
    expect(await copyAmbientCanvas(canvas), isNull);
  });

  test('anonymous capture is configured only for the specified player', () {
    final first = _player();
    final second = _player();
    configureAmbientVideoCapture(first);
    expect(_element(first).getAttribute('crossorigin'), 'anonymous');
    expect(_element(second).getAttribute('crossorigin'), isNull);
    expect(_element(first).currentSrc, isEmpty);
    expect(_element(second).currentSrc, isEmpty);
  });

  for (final configured in ['', 'anonymous', 'use-credentials']) {
    test('existing crossorigin "$configured" is preserved', () {
      final player = _player();
      _element(player).setAttribute('crossorigin', configured);
      configureAmbientVideoCapture(player);
      expect(_element(player).getAttribute('crossorigin'), configured);
    });
  }

  test(
    'capture without a ready frame never configures or changes media',
    () async {
      final player = _player();
      final element = _element(player);
      expect(await captureAmbientVideoFrame(player, 192), isNull);
      expect(element.getAttribute('crossorigin'), isNull);
      expect(element.currentSrc, isEmpty);
      expect(element.srcObject, isNull);
    },
  );

  test('unsupported platforms do not inspect any browser media', () async {
    configureAmbientVideoCapture(null);
    configureAmbientVideoCapture(Object());
    expect(await captureAmbientVideoFrame(null, 192), isNull);
    expect(await captureAmbientVideoFrame(Object(), 192), isNull);
  });

  test('disposed players cannot be configured or captured', () async {
    final player = mpv.WebPlayer(
      configuration: const mpv.PlayerConfiguration(),
    );
    final element = _element(player);
    await player.dispose();
    configureAmbientVideoCapture(player);
    expect(await captureAmbientVideoFrame(player, 192), isNull);
    expect(element.getAttribute('crossorigin'), isNull);
  });

  test('invalid capture bounds remain visible as programmer errors', () async {
    final player = _player();
    for (final bound in [0.0, -1.0, double.nan, double.infinity]) {
      await expectLater(
        captureAmbientVideoFrame(player, bound),
        throwsArgumentError,
      );
    }
  });
}
