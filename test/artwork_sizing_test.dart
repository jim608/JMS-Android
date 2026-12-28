import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transparent_image/transparent_image.dart';

import 'package:jms/models/items/images_models.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/util/custom_cache_manager.dart';
import 'package:jms/util/image_sizing.dart';
import 'package:jms/util/jms_image.dart';

class _Cache extends Fake implements CacheManager {}

class _Probe extends ImageData {
  _Probe([String path = 'fixture']) : super(path: path, key: 'key');
  final sizes = <String>[];
  @override
  final imageProvider = MemoryImage(kTransparentImage);
  @override
  ImageProvider sizedImageProvider(ImageRequestSize size, BoxFit fit) {
    sizes.add(size.cacheSuffix);
    return imageProvider;
  }
}

void main() {
  setUpAll(() {
    CustomCacheManager.instance = _Cache();
  });
  test('cache identity separates servers, origins, refresh tags and empty image IDs', () {
    const size = ImageRequestSize(width: 384, height: 512);
    const resource = 'Items/id/Images/Primary?quality=88&tag=abc&fillWidth=64';
    for (final key in ['', 'same-id']) {
      final a = ImageData(key: key, path: 'https://a.invalid/$resource');
      for (final b in [
        a.copyWith(path: 'https://b.invalid/$resource'),
        a.copyWith(path: 'https://a.invalid/other/$resource'),
        a.copyWith(path: a.path.replaceAll('abc', 'def')),
        a.copyWith(key: 'updated'),
      ]) {
        expect(a.imageProvider, isNot(equals(b.imageProvider)));
        expect(a.sizedImageProvider(size, BoxFit.cover), isNot(equals(b.sizedImageProvider(size, BoxFit.cover))));
      }
      final fill = a.sizedImageProvider(size, BoxFit.cover) as CachedNetworkImageProvider;
      final fit = a.sizedImageProvider(size, BoxFit.contain) as CachedNetworkImageProvider;
      expect(a.copyWith().sizedImageProvider(size, BoxFit.cover), fill);
      expect(fit, isNot(equals(fill)));
      expect(Uri.parse(fill.url).queryParameters, {
        'quality': '88',
        'tag': 'abc',
        'fillWidth': '384',
        'fillHeight': '512',
      });
      expect(Uri.parse(fit.url).queryParameters, {
        'quality': '88',
        'tag': 'abc',
        'maxWidth': '384',
        'maxHeight': '512',
      });
      expect(fill.cacheKey, isNot(contains('a.invalid')));
    }
  });

  test('cache names and debug representations do not expose signed artwork URLs', () {
    const url = 'https://fixture.invalid/Images?api_key=fake-private-marker';
    final image = ImageData(path: url, key: url);
    expect((image.imageProvider as CachedNetworkImageProvider).cacheKey, isNot(contains('fake-private-marker')));
    expect(image.toString(), isNot(contains('fake-private-marker')));
    expect(image.toMap()['path'], url);
  });

  test('offline artwork decodes at the right aspect for cover and contain without upscaling', () async {
    final dir = await Directory.systemTemp.createTemp('local-art-');
    final file = File('${dir.path}/art.png');
    addTearDown(() async {
      if (await file.exists()) await file.delete();
      await dir.delete();
    });
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const Color(0xff27557e), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final source = await picture.toImage(1440, 960);
    final png = await source.toByteData(format: ui.ImageByteFormat.png);
    source.dispose();
    picture.dispose();
    await file.writeAsBytes(png!.buffer.asUint8List());
    final art = ImageData(path: file.path, key: 'offline');
    for (final (fit, side, w, h) in [
      (BoxFit.cover, 128, 192, 128),
      (BoxFit.contain, 128, 128, 85),
      (BoxFit.cover, 1920, 1440, 960),
      (BoxFit.fitHeight, 256, 384, 256),
      (BoxFit.none, 128, 1440, 960),
    ]) {
      final provider = art.sizedImageProvider(ImageRequestSize(width: side, height: side), fit);
      final stream = provider.resolve(ImageConfiguration.empty);
      final result = Completer<ImageInfo>();
      final listener = ImageStreamListener((info, _) => result.complete(info), onError: result.completeError);
      stream.addListener(listener);
      try {
        final frame = await result.future;
        try {
          expect((frame.image.width, frame.image.height), (w, h), reason: '$fit at $side');
        } finally {
          frame.dispose();
        }
      } finally {
        stream.removeListener(listener);
        await provider.evict();
      }
    }
  });

  testWidgets('a malformed placeholder cannot interrupt decoding or break the page', (tester) async {
    final art = ImageData(key: 'broken-blur', hash: '?');
    await tester.pumpWidget(
      ProviderScope(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: JmsImage(image: art, blurOnly: true, placeHolder: const Text('Artwork')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Artwork'), findsOneWidget);
  });

  testWidgets('static artwork avoids fades and speculative work while resource limited or hidden', (tester) async {
    final art = _Probe(), next = _Probe('adjacent');
    Future<void> mount({required bool visible, required bool lowResource}) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [lowResourceModeProvider.overrideWithValue(lowResource)],
          child: MaterialApp(
            home: TickerMode(
              enabled: visible,
              child: JmsImage(image: art, preload: next),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }

    await mount(visible: true, lowResource: true);
    expect(tester.widget<Image>(find.byType(Image)).opacity, isNull);
    expect(next.sizes, isEmpty);
    await mount(visible: false, lowResource: false);
    expect(next.sizes, isEmpty);
    await mount(visible: true, lowResource: false);
    expect(next.sizes, hasLength(1));
    expect(tester.widget<Image>(find.byType(Image)).opacity, isNotNull);
    expect(tester.takeException(), isNull);
  });

  Future<void> show(
    WidgetTester tester,
    ImageData? art,
    double width,
    double height, {
    ImageData? next,
    bool blurOnly = false,
    int? decodeHeight,
    BoxFit fit = BoxFit.cover,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: width,
                height: height,
                child: JmsImage(image: art, preload: next, blurOnly: blurOnly, decodeHeight: decodeHeight, fit: fit),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a rotation follows the actual rectangle, and returning to a thumbnail releases the large request', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(2048, 2048));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final art = _Probe();
    await show(tester, art, 1600, 800);
    expect(art.sizes.last, '1920x1024');
    await show(tester, art, 800, 1600);
    await tester.pump(const Duration(milliseconds: 600));
    expect(art.sizes.last, '1024x1920');
    await show(tester, art, 180, 240);
    await tester.pump(const Duration(milliseconds: 600));
    expect(art.sizes.last, '192x256');
    await show(tester, art, 178, 234);
    expect(art.sizes.last, '192x256');
  });
  testWidgets('a transient larger frame never issues a late superseded request', (tester) async {
    final art = _Probe();
    await show(tester, art, 180, 240);
    await show(tester, art, 740, 540);
    await tester.pump(const Duration(milliseconds: 100));
    await show(tester, art, 180, 240);
    await tester.pump(const Duration(seconds: 1));
    expect(art.sizes.toSet(), {'192x256'});
  });
  testWidgets('display and preload each reuse their provider until the size, fit or resource changes', (tester) async {
    final art = _Probe(), next = _Probe('other');
    for (int i = 0; i < 32; i++) {
      await show(tester, art, 160 + i % 2.0, 220, next: next);
    }
    expect(art.sizes, ['192x256']);
    expect(next.sizes, ['192x256']);
    final key = tester.widget<Stack>(find.byType(Stack)).key;
    await show(tester, next, 160, 220);
    expect(tester.widget<Stack>(find.byType(Stack)).key, isNot(equals(key)));
    await show(tester, next, 160, 220, fit: BoxFit.contain);
    expect(next.sizes.length, inInclusiveRange(2, 3));
    await show(tester, null, 160, 220);
    expect(find.byType(Image), findsNothing);
  });
  testWidgets('blur-only and explicit decode size cancel the old request and do not queue more work', (tester) async {
    final art = _Probe();
    await show(tester, art, 170, 230);
    await show(tester, art, 740, 540);
    await show(tester, art, 740, 540, blurOnly: true);
    await tester.pump(const Duration(milliseconds: 600));
    await show(tester, art, 100, 100, decodeHeight: 48);
    expect(tester.widget<Image>(find.byType(Image)).image, isA<ResizeImage>());
    await show(tester, art, 100, 100);
    expect(art.sizes.last, '128x128');
  });
}
