import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:fladder/jellyfin/jellyfin_open_api.enums.swagger.dart' as jelly;
import 'package:fladder/localization_delegates.dart';
import 'package:fladder/models/items/movie_model.dart';
import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/screens/shared/media/components/poster_image.dart';
import 'package:fladder/screens/shared/media/poster_row.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/widgets/shared/clickable_text.dart';

Future<void> mountShelf(
  WidgetTester tester, {
  required Size size,
  required ViewSize viewSize,
  InputDevice input = InputDevice.pointer,
  bool classic = false,
  double textScale = 1,
  double? ratio,
  List<jelly.ImageType>? imagePriority,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final films = List.generate(
    8,
    (index) => MovieModel.fromBaseDto(
      dto.BaseItemDto(id: 'film-$index', name: 'Film $index', productionYear: 2026),
      null,
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [classicInterfaceProvider.overrideWithValue(classic)],
      child: MaterialApp(
        localizationsDelegates: FladderLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: viewSize,
            layoutMode: LayoutMode.single,
            inputDevice: input,
            platform: TargetPlatform.windows,
            isDesktop: input == InputDevice.pointer,
            posterDefaults: const PosterDefaults(size: 240, ratio: .55),
            controller: const {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: Scaffold(
            body: ListView(
              children: [
                PosterRow(
                  adaptiveCinematic: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  collectionAspectRatio: ratio,
                  imagePriority: imagePriority,
                  label: 'Continue watching',
                  posters: films,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

ScrollPosition shelfScrollPosition(WidgetTester tester) => tester.state<ScrollableState>(
      find.descendant(of: find.byType(PosterRow), matching: find.byType(Scrollable)),
    ).position;

void main() {
  testWidgets('wide cinematic shelves align four landscape cards and let the mouse page', (tester) async {
    const size = Size(1200, 760);
    await mountShelf(tester, size: size, viewSize: ViewSize.desktop);
    final artwork = find.byType(PosterImage);
    expect(tester.getRect(artwork.first).left, 16);
    expect(tester.getRect(artwork.at(3)).right, closeTo(size.width - 16, .1));
    final art = tester.getSize(artwork.first);
    expect(art.aspectRatio, closeTo(16 / 9, .001));
    expect(tester.widget<PosterImage>(artwork.first).imagePriority?.first, jelly.ImageType.backdrop);
    expect(find.byWidgetPredicate((widget) => widget is ClickableText && widget.text == 'Film 0'), findsOneWidget);

    final pageForward = find.byTooltip(MaterialLocalizations.of(tester.element(artwork.first)).nextPageTooltip);
    expect(pageForward, findsOneWidget);
    await tester.tap(pageForward);
    await tester.pumpAndSettle();
    expect(shelfScrollPosition(tester).pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact cinematic shelves show landscape video cards and support horizontal touch scrolling', (tester) async {
    await mountShelf(
      tester,
      size: const Size(390, 700),
      viewSize: ViewSize.phone,
      input: InputDevice.touch,
      textScale: 2,
    );
    final artwork = find.byType(PosterImage);
    expect(tester.getSize(artwork.first).aspectRatio, closeTo(16 / 9, .001));
    expect(tester.getRect(artwork.at(1)).left, lessThan(390));
    expect(tester.getRect(artwork.at(1)).right, greaterThan(390));
    await tester.dragFrom(tester.getCenter(artwork.first), const Offset(-220, 0));
    await tester.pumpAndSettle();
    expect(shelfScrollPosition(tester).pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide shelf retains an explicitly requested portrait ratio and artwork priority', (tester) async {
    const priority = [jelly.ImageType.primary];
    await mountShelf(tester, size: const Size(1200, 760), viewSize: ViewSize.desktop, ratio: .55, imagePriority: priority);
    final artwork = find.byType(PosterImage).first;
    expect(tester.getSize(artwork).aspectRatio, closeTo(.55, .001));
    expect(tester.widget<PosterImage>(artwork).imagePriority, priority);
    expect(tester.takeException(), isNull);
  });

  for (final (viewSize, classic) in [(ViewSize.desktop, true), (ViewSize.television, false)]) {
    testWidgets('the adaptive shelf keeps existing artwork on $viewSize with classic=$classic', (tester) async {
      await mountShelf(tester, size: const Size(1200, 760), viewSize: viewSize, classic: classic);
      final artwork = tester.widget<PosterImage>(find.byType(PosterImage).first);
      expect(artwork.cinematicShelf, isFalse);
      expect(artwork.imagePriority, isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
