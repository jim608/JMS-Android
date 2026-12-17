import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/screens/video_player/components/phone_movie_viewport.dart';
import 'package:jms/widgets/shared/ambient_blur.dart';
import 'package:jms/widgets/shared/ambient_geometry.dart';
import 'package:jms/widgets/shared/ambient_matte.dart';

const _videoKey = ValueKey('movie');

class _Video extends LeafRenderObjectWidget {
  const _Video(this.bar, this.caption, this.dark) : super(key: _videoKey);

  final double bar;
  final bool caption;
  final bool dark;

  @override
  _Texture createRenderObject(BuildContext context) => _Texture(this);

  @override
  void updateRenderObject(BuildContext context, _Texture renderObject) {
    renderObject
      ..frame = this
      ..markNeedsPaint();
  }
}

class _Texture extends TextureBox {
  _Texture(this.frame) : super(textureId: 7);
  _Video frame;

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    canvas.drawRect(offset & size, Paint()..color = const Color(0xff000000));
    if (frame.dark) return;
    final picture = EdgeInsets.symmetric(
      vertical: frame.bar,
    ).deflateRect(offset & size);
    canvas.drawRect(picture, Paint()..color = const Color(0xff789fb1));
    if (frame.caption) {
      canvas.drawRect(
        Rect.fromCenter(
          center: picture.bottomCenter - const Offset(0, 5),
          width: 350,
          height: 30,
        ),
        Paint()..color = const Color(0xffffffff),
      );
    }
  }
}

void main() {
  test('an isolated bright glyph between samples is inside the safe area', () {
    const crop = Rect.fromLTWH(0, 0, 256, 144);
    final pixels = ByteData(256 * 144 * 4);
    for (var y = 0; y < 144; y++) {
      for (var x = 0; x < 256; x++) {
        final visible = (y >= 8 && y < 136) || (x == 128 && y == 140);
        pixels.setUint32((256 * y + x) * 4, visible ? 0xffffffff : 0x000000ff);
      }
    }
    final bars = AmbientMatte.detect(pixels, 256, crop)!;
    expect(bars.content(crop).bottom, 136);
    expect(bars.clearTop * crop.height, 8);
    expect(bars.clearBottom * crop.height, lessThan(3));
  });

  void surface(WidgetTester tester, {double width = 1280}) {
    tester.view.physicalSize = Size(width, 591);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget scene({
    double bars = 33,
    bool caption = false,
    bool dark = false,
    bool fit = true,
    bool playing = true,
    bool light = false,
    int source = 1,
  }) => Directionality(
    textDirection: TextDirection.ltr,
    child: AmbientBlur(
      enabled: light,
      playing: playing,
      frameSource: source,
      child: PhoneMovieViewport(
        enabled: fit,
        playing: playing,
        source: source,
        child: Center(
          child: SizedBox(
            width: 1050,
            height: 591,
            child: _Video(bars, caption, dark),
          ),
        ),
      ),
    ),
  );

  Future<void> advance(WidgetTester tester, [int steps = 4]) async {
    for (var i = 0; i < steps; i++) {
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 55)),
      );
      await tester.pump();
    }
    expect(tester.takeException(), isNull);
  }

  Rect texture(WidgetTester tester) {
    final box = tester.renderObject<RenderBox>(find.byKey(_videoKey));
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  for (final light in [true, false]) {
    testWidgets(
      'letterboxed phone fills height with ambient $light without feedback',
      (tester) async {
        surface(tester);
        await tester.pumpWidget(scene(light: light));
        await advance(tester);
        final zoomed = texture(tester);
        expect(zoomed.width, closeTo(1182, 2));
        expect(
          (zoomed.center - const Offset(640, 295.5)).distance,
          lessThan(.001),
        );
        expect(zoomed.height / 591, closeTo(zoomed.width / 1050, .0001));
        expect(zoomed.top + 33 * zoomed.height / 591, closeTo(0, 1));
        await advance(tester, 6);
        expect(texture(tester), zoomed);
        await tester.pumpWidget(scene(light: light, playing: false));
        await advance(tester, 2);
        expect(texture(tester), zoomed);
        await tester.pumpWidget(scene(light: light, fit: false));
        await tester.pump();
        expect(texture(tester).width, 1050);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'actual caption bounds stay on screen between cues and over a fade',
    (tester) async {
      surface(tester);
      await tester.pumpWidget(scene(caption: true));
      await advance(tester);
      final safe = texture(tester);
      expect(safe.width, inExclusiveRange(1100, 1182));
      expect(safe.top + 568 * safe.height / 591, lessThanOrEqualTo(588));
      expect(safe.top + 33 * safe.height / 591, closeTo(0, 1));
      await tester.pumpWidget(scene());
      await advance(tester, 5);
      expect(texture(tester), safe);
      await tester.pumpWidget(scene(dark: true));
      await advance(tester, 5);
      expect(texture(tester), safe);
      await tester.pumpWidget(scene(source: 2, bars: 0));
      await advance(tester);
      expect(texture(tester).width, 1050);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a late native caption keeps its margin lit without zooming back between lines',
    (tester) async {
      surface(tester);
      final key = GlobalKey();
      Widget frame(bool caption) => RepaintBoundary(
        key: key,
        child: scene(caption: caption, light: true),
      );
      await tester.pumpWidget(frame(false));
      await advance(tester);
      final initial = texture(tester);
      expect(initial.width, closeTo(1182, 2));
      await tester.pumpWidget(frame(true));
      await advance(tester);
      final safe = texture(tester);
      final geometry = ambientVideoGeometry(
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary,
      )!;
      expect(safe.width, lessThan(initial.width));
      expect(geometry.texture.bottom, 591);
      expect(
        geometry.picture!.bottom,
        closeTo(safe.top + 558 * safe.height / 591, 1),
      );
      expect(safe.top + 568 * safe.height / 591, lessThanOrEqualTo(588));
      await tester.pumpWidget(frame(false));
      await advance(tester, 6);
      expect(texture(tester), safe);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('an initial fade and a normal 16:9 video never trigger zoom', (
    tester,
  ) async {
    surface(tester);
    await tester.pumpWidget(scene(dark: true));
    await advance(tester);
    expect(texture(tester).width, 1050);
    await tester.pumpWidget(scene(bars: 0));
    await advance(tester, 8);
    expect(texture(tester).width, 1050);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'maximum zoom respects width and stops on an aspect change or rotation',
    (tester) async {
      surface(tester, width: 1100);
      await tester.pumpWidget(scene());
      await advance(tester);
      expect(texture(tester).width, closeTo(1100, .01));
      await tester.pumpWidget(scene(bars: 0));
      await advance(tester, 6);
      expect(texture(tester).width, 1050);
      tester.view.physicalSize = const Size(591, 1280);
      await tester.pumpWidget(scene());
      await advance(tester);
      expect(texture(tester).width, 591);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
