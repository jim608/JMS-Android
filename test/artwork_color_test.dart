import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/providers/artwork_color_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/widgets/shared/theme_overwrite.dart';

class _PendingCover extends ImageProvider<_PendingCover> {
  int reads = 0;
  final result = Completer<ImageInfo>();

  @override
  Future<_PendingCover> obtainKey(ImageConfiguration configuration) {
    reads++;
    return SynchronousFuture(this);
  }

  @override
  ImageStreamCompleter loadImage(_PendingCover key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(result.future);
}

void main() {
  testWidgets('artwork appearing, failing or being disabled keeps input and focus intact', (tester) async {
    final first = _PendingCover(), second = _PendingCover();
    final colors = [Completer<Color?>(), Completer<Color?>()];
    final scope = ProviderContainer.test(
      overrides: [
        artworkColorProvider(first).overrideWith((ref) => colors[0].future),
        artworkColorProvider(second).overrideWith((ref) => colors[1].future),
      ],
    );
    Widget page(ImageProvider cover) => UncontrolledProviderScope(
      container: scope,
      child: MaterialApp(
        home: ThemeOverwrite(
          image: cover,
          child: (context) => const Scaffold(body: TextField()),
        ),
      ),
    );
    await tester.pumpWidget(page(first));
    await tester.enterText(find.byType(TextField), 'track 7');
    final editing = tester.state<EditableTextState>(find.byType(EditableText));
    void unchanged() {
      expect(tester.state<EditableTextState>(find.byType(EditableText)), same(editing));
      expect(editing.widget.controller.text, 'track 7');
      expect(editing.widget.focusNode.hasFocus, isTrue);
    }

    final initial = Theme.of(tester.element(find.byType(TextField))).colorScheme.primary;
    colors.first.complete(Colors.amber);
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.byType(TextField))).colorScheme.primary, isNot(initial));
    unchanged();
    await tester.pumpWidget(page(second));
    colors.last.complete(null);
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.byType(TextField))).colorScheme.primary, initial);
    unchanged();
    scope
        .read(clientSettingsProvider.notifier)
        .applyRestoredSettings(ClientSettingsModel.defaultModel().copyWith(deriveColorsFromItem: false));
    await tester.pumpAndSettle();
    unchanged();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the palette uses a small real decode and releases the sampled frame', (tester) async {
    final scope = ProviderContainer.test();
    await tester.runAsync(() async {
      final cache = PaintingBinding.instance.imageCache;
      cache.clear();
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(const Color(0xff208877), BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(768, 512);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      final provider = artworkColorProvider(MemoryImage(data!.buffer.asUint8List()));
      final reader = scope.listen(provider.future, (_, _) {});
      final color = await reader.read();
      expect(color, isNotNull);
      expect(color!.g, greaterThan(color.r));
      expect(cache.currentSizeBytes, inInclusiveRange(1, 64 * 64 * 4));
      reader.close();
      await scope.pump();
      expect(scope.read(provider.exists), isFalse);
      cache.clear();
    });
  });

  Widget surfaces(ProviderContainer scope, ImageProvider cover) => UncontrolledProviderScope(
    container: scope,
    child: MaterialApp(
      home: Column(
        children: [for (var i = 0; i < 3; i++) ThemeOverwrite(image: cover, child: (_) => const SizedBox.shrink())],
      ),
    ),
  );

  testWidgets('disabled media tint never starts a decode, toggling on observes the current image', (tester) async {
    final first = _PendingCover(), next = _PendingCover();
    final container = ProviderContainer.test();
    final settings = container.read(clientSettingsProvider.notifier);
    final base = ClientSettingsModel.defaultModel();
    settings.applyRestoredSettings(base.copyWith(deriveColorsFromItem: false));
    await tester.pumpWidget(surfaces(container, first));
    await tester.pumpWidget(surfaces(container, next));
    expect(first.reads, 0);
    expect(next.reads, 0);
    settings.applyRestoredSettings(base.copyWith(deriveColorsFromItem: true));
    await tester.pump();
    expect(next.reads, 1);
    settings.applyRestoredSettings(base.copyWith(deriveColorsFromItem: false));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 20));
    expect(tester.takeException(), isNull);
  });

  testWidgets('three surfaces share one palette request and recover from an image failure', (tester) async {
    final scope = ProviderContainer.test();
    final first = _PendingCover(), next = _PendingCover();
    await tester.pumpWidget(surfaces(scope, first));
    await tester.pumpWidget(surfaces(scope, first));
    expect(first.reads, 1);
    await tester.pumpWidget(surfaces(scope, next));
    expect(next.reads, 1);
    next.result.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 20));
    expect(tester.takeException(), isNull);
  });
}
