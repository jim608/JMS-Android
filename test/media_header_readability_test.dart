import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/screens/shared/media/components/item_logo.dart';
import 'package:jms/screens/shared/media/components/media_header.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transparent_image/transparent_image.dart';

class _Logo extends ImageData {
  _Logo({required bool available})
    : imageProvider = available ? MemoryImage(kTransparentImage) : const AssetImage('absent-header.png'),
      super(key: available ? 'present' : 'absent');

  @override
  final ImageProvider imageProvider;
}

const _name = '劇集 歸途中的星辰與未完成的約定 這是一段比較長的片名 25 The long road home';

Future<void> _mount(
  WidgetTester tester,
  Size viewport, {
  required ImageData? logo,
  required double scale,
  bool classic = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [classicInterfaceProvider.overrideWithValue(classic)],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: viewport, textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  MediaHeader(name: _name, logo: logo, cinematic: !classic, textAlign: TextAlign.start),
                  const Text('2026'),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final missingLogo in [true, false]) {
    testWidgets('a compact player keeps one complete line when artwork is missing=$missingLogo', (tester) async {
      final item = MovieModel.fromBaseDto(
        const dto.BaseItemDto(id: 'movie', name: _name, type: dto.BaseItemKind.movie),
        null,
      ).copyWith(images: missingLogo ? ImagesData(logo: _Logo(available: false)) : null);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(1280, 720), textScaler: TextScaler.linear(2)),
              child: Scaffold(
                body: Align(
                  child: SizedBox(
                    width: 480,
                    height: 64,
                    child: ItemLogo(item: item, textStyle: const TextStyle(fontSize: 28, height: 1.25)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final title = tester.widget<Text>(find.text(_name));
      expect(title.maxLines, 1);
      expect(title.overflow, TextOverflow.ellipsis);
      final painted = tester.getRect(find.text(_name));
      expect(painted.width, greaterThan(320));
      expect(painted.height, lessThanOrEqualTo(64.1));
      expect(tester.takeException(), isNull);
    });
  }

  for (final (size, scale, classic) in [
    (const Size(640, 360), 2.0, false),
    (const Size(844, 390), 1.3, true),
    (const Size(390, 844), 1.6, false),
    (const Size(1280, 720), 1.4, false),
    (const Size(1920, 1080), 2.0, false),
  ]) {
    testWidgets('missing artwork leaves the entire selectable title above the metadata at $size / $scale', (
      tester,
    ) async {
      await _mount(tester, size, logo: _Logo(available: false), scale: scale, classic: classic);
      final state = tester.state<EditableTextState>(find.byType(EditableText));
      final RenderEditable paragraph = state.renderEditable;
      final last = paragraph.getLocalRectForCaret(const TextPosition(offset: _name.length));
      expect(last.bottom, lessThanOrEqualTo(paragraph.size.height + 2));
      expect(
        paragraph.localToGlobal(last.bottomLeft).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('2026')).dy + 2),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a decoded logo keeps the original artwork height budget and title semantics', (tester) async {
    const size = Size(640, 360);
    final logo = _Logo(available: true);
    await tester.pumpWidget(const SizedBox.shrink());
    final context = tester.element(find.byType(SizedBox));
    await tester.runAsync(() => precacheImage(logo.imageProvider, context));
    await _mount(tester, size, logo: logo, scale: 2);
    expect(find.byType(SelectableText), findsNothing);
    expect(find.bySemanticsLabel(_name), findsOneWidget);
    expect(tester.getSize(find.byType(MediaHeader)).height, inInclusiveRange(1.0, size.height * .275 + .01));
    expect(tester.takeException(), isNull);
  });
}
