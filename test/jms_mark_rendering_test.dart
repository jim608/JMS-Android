import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/screens/shared/jms_icon.dart';

class _Bundle extends CachingAssetBundle {
  final loads = <String>[];

  @override
  Future<ByteData> load(String key) {
    loads.add(key);
    return rootBundle.load(key);
  }
}

Future<Uint8List> _rgba(ui.Image image) async {
  try {
    return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

Future<Uint8List> _assetPixels(int size) async {
  final mark = await vg.loadPicture(const SvgAssetLoader('icons/jms/mark.svg'), null);
  try {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..scale(size / mark.size.width, size / mark.size.height)
      ..drawPicture(mark.picture);
    final picture = recorder.endRecording();
    try {
      return await _rgba(await picture.toImage(size, size));
    } finally {
      picture.dispose();
    }
  } finally {
    mark.picture.dispose();
  }
}

void main() {
  testWidgets('drawing the splash and navigation marks does not request SVG assets', (tester) async {
    final bundle = _Bundle();
    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: bundle,
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [
              JmsIcon(),
              JmsIconOutlined(color: Colors.white),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(bundle.loads.where((asset) => asset.endsWith('.svg')), isEmpty);
    expect(find.byType(ShaderMask), findsNothing);
  });

  for (final length in [24, 55, 100, 104, 256]) {
    testWidgets('JMS mark at $length renders with the original silhouette on frame one', (tester) async {
      const key = Key('startup-mark');
      final side = length.toDouble();
      final gradient = length == 55 || length == 100;
      const ink = Color(0xff227d67);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: gradient ? JmsIcon(size: side) : JmsIconOutlined(size: side, color: ink),
            ),
          ),
        ),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
      expect(boundary.size, Size.square(side));
      final pixels = await tester.runAsync(() async => _rgba(await boundary.toImage()));
      final source = await tester.runAsync(() => _assetPixels(length));
      expect(pixels, isNotNull);
      expect(source, isNotNull);
      expect(pixels!.length, length * length * 4);
      var difference = 0;
      var strength = 0;
      var opaque = 0;
      for (var i = 3; i < pixels.length; i += 4) {
        difference += (pixels[i] - source![i]).abs();
        strength += source[i];
        if (pixels[i] == 255) {
          opaque++;
          if (!gradient) {
            expect(pixels.sublist(i - 3, i), [34, 125, 103]);
          }
        }
      }
      expect(strength, greaterThan(0));
      expect(opaque, greaterThan(0));
      expect(difference / strength, lessThan(.02));
    });
  }
}
