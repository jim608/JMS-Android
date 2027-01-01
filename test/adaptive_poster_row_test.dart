import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart' as jelly;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/screens/shared/media/components/poster_image.dart';
import 'package:jms/screens/shared/media/poster_row.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/input_detector.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/clickable_text.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:jms/widgets/shared/pull_to_refresh.dart';

Future<void> mountShelf(
  WidgetTester tester, {
  required Size size,
  required ViewSize viewSize,
  InputDevice input = InputDevice.pointer,
  bool classic = false,
  bool keyboardDashboard = false,
  bool useHomeInsets = false,
  String? firstTitle,
  double textScale = 1,
  double? ratio,
  VoidCallback? onLabelClick,
  List<jelly.ImageType>? imagePriority,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final films = List.generate(
    8,
    (index) => MovieModel.fromBaseDto(
      dto.BaseItemDto(
        id: 'film-$index',
        name: index == 0 && firstTitle != null ? firstTitle : 'Film $index',
        productionYear: 2026,
      ),
      null,
    ),
  );
  final list = ListView(
    children: [
      if (keyboardDashboard) const SizedBox(height: 700),
      FocusProvider(
        autoFocus: input == InputDevice.dPad,
        child: PosterRow(
          adaptiveCinematic: true,
          contentPadding: EdgeInsets.symmetric(horizontal: useHomeInsets ? JmsCinematicStyle.contentInset(size.width) : 16),
          collectionAspectRatio: ratio,
          imagePriority: imagePriority,
          onLabelClick: onLabelClick,
          label: 'Continue watching',
          posters: films,
        ),
      ),
      if (keyboardDashboard) PosterRow(adaptiveCinematic: true, label: 'Next up', posters: films),
      const SizedBox(height: 900),
    ],
  );
  Widget home(InputDevice device) => AdaptiveLayout(
        data: AdaptiveLayoutModel(
          viewSize: viewSize,
          layoutMode: LayoutMode.single,
          inputDevice: device,
          controllerMode: input == InputDevice.dPad,
          platform: TargetPlatform.windows,
          isDesktop: input == InputDevice.pointer,
          posterDefaults: const PosterDefaults(size: 240, ratio: .55),
          controller: const {},
          sideBarWidth: 0,
          topBarHeight: 0,
          statusBarHeight: 0,
        ),
        child: ControllerNavigation(
          onBack: () {},
          child: Scaffold(
            body: keyboardDashboard ? PullToRefresh(refreshOnStart: false, onRefresh: null, child: (_) => list) : list,
          ),
        ),
      );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [classicInterfaceProvider.overrideWithValue(classic)],
      child: MaterialApp(
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: keyboardDashboard ? InputDetector(isDesktop: true, htpcMode: false, child: home) : home(input),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

ScrollPosition shelfScrollPosition(WidgetTester tester) => tester.state<ScrollableState>(
      find.descendant(of: find.byType(PosterRow), matching: find.byType(Scrollable)),
    ).position;

void main() {
  for (final (size, columns) in [
    (const Size(1200, 760), 4),
    (const Size(1920, 1080), 5),
    (const Size(2560, 1392), 6),
  ]) {
    testWidgets('desktop home fits $columns landscape cards at ${size.width} with room for two title lines', (tester) async {
      const title = 'A long movie title that wraps onto another line';
      await mountShelf(tester, size: size, viewSize: ViewSize.desktop, useHomeInsets: true, firstTitle: title, textScale: 1.5);
      final artwork = find.byType(PosterImage);
      final inset = JmsCinematicStyle.contentInset(size.width);
      final first = tester.getRect(artwork.first);
      expect(first.left, closeTo(inset, .1));
      expect(first.size.aspectRatio, closeTo(16 / 9, .001));
      expect(first.width, lessThanOrEqualTo(400));
      expect(tester.getRect(artwork.at(columns - 1)).right, closeTo(size.width - inset, .1));

      final card = find.byKey(const Key('film-0'));
      final heading = tester.getRect(find.descendant(of: card, matching: find.text(title)));
      final year = tester.getRect(find.descendant(of: card, matching: find.text('2026')));
      expect(heading.top, greaterThan(first.bottom));
      expect(heading.height, greaterThan(40));
      expect(year.top, greaterThanOrEqualTo(heading.bottom));
      expect(year.bottom, lessThanOrEqualTo(tester.getRect(card).bottom + .1));
      expect(tester.takeException(), isNull);
    });
  }

  for (final ratio in [null, 16 / 9, 1.3, .8, .55]) {
    testWidgets('desktop cinematic rows contain artwork and titles within both gutters at $ratio', (tester) async {
      const size = Size(2560, 1392);
      await mountShelf(tester, size: size, viewSize: ViewSize.desktop, ratio: ratio, useHomeInsets: true);
      final viewport = tester.getRect(find.descendant(of: find.byType(PosterRow), matching: find.byType(Scrollable)));
      final art = tester.getRect(find.byType(PosterImage).first);
      final inset = JmsCinematicStyle.contentInset(size.width);
      expect(art.width, lessThanOrEqualTo(400));
      expect(art.height, lessThanOrEqualTo(320));
      expect(art.size.aspectRatio, closeTo(ratio ?? 16 / 9, .001));
      expect(viewport.left, closeTo(inset, .1));
      expect(viewport.right, closeTo(size.width - inset, .1));
      expect(tester.takeException(), isNull);
    });
  }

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

    final l10n = MaterialLocalizations.of(tester.element(artwork.first));
    final pageForward = find.byTooltip(l10n.nextPageTooltip);
    final pageBack = find.byTooltip(l10n.previousPageTooltip);
    expect(pageForward, findsOneWidget);
    await tester.tap(pageForward);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const Key('film-4'))).left, closeTo(16, .1));
    expect(tester.getRect(find.byKey(const Key('film-7'))).right, closeTo(size.width - 16, .1));
    await tester.tap(pageBack);
    await tester.pumpAndSettle();
    expect(shelfScrollPosition(tester).pixels, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mouse wheel over the shelf scrolls the page and shift-wheel browses the shelf', (tester) async {
    await mountShelf(tester, size: const Size(1200, 760), viewSize: ViewSize.desktop);
    final outer = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    final shelf = shelfScrollPosition(tester);
    Future<void> wheel() async {
      await tester.sendEventToBinding(PointerScrollEvent(
        position: tester.getCenter(find.byType(PosterImage).first),
        scrollDelta: const Offset(0, 60),
      ));
      await tester.pumpAndSettle();
    }
    await wheel();
    expect(outer.pixels, 60);
    expect(shelf.pixels, 0);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await wheel();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(outer.pixels, 60);
    expect(shelf.pixels, 60);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop Down starts on the first full card without shifting the mouse layout', (tester) async {
    const size = Size(1920, 1080);
    await mountShelf(tester, size: size, viewSize: ViewSize.desktop, keyboardDashboard: true);
    final firstRow = find.byType(PosterRow).first;
    final initialHeight = tester.getSize(firstRow).height;
    Future<void> press(LogicalKeyboardKey key, String label) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      final focus = FocusManager.instance.primaryFocus!;
      expect(focus.context!.findAncestorWidgetOfExactType<PosterRow>()?.label, label);
      expect(tester.getSize(firstRow).height, initialHeight);
      expect(InputDetector.activeControllerMode, isFalse);
      final row = find.byWidgetPredicate((widget) => widget is PosterRow && widget.label == label);
      expect(tester.getBottomLeft(row).dy, lessThanOrEqualTo(size.height));
    }

    await press(LogicalKeyboardKey.arrowDown, 'Continue watching');
    await press(LogicalKeyboardKey.arrowRight, 'Continue watching');
    final card = FocusManager.instance.primaryFocus;
    final offset = tester.getTopLeft(firstRow);
    await press(LogicalKeyboardKey.arrowDown, 'Next up');
    await press(LogicalKeyboardKey.arrowUp, 'Continue watching');
    expect(FocusManager.instance.primaryFocus, same(card));
    expect(tester.getTopLeft(firstRow), offset);
  });

  testWidgets('Deck starts on the first card, keeps visible cards still and reaches Show more', (tester) async {
    const size = Size(1280, 800);
    var opened = 0;
    await mountShelf(
      tester,
      size: size,
      viewSize: ViewSize.tablet,
      input: InputDevice.dPad,
      onLabelClick: () => opened++,
    );
    final shelf = shelfScrollPosition(tester);
    void checkCard(int index) {
      final card = find.byKey(Key('film-$index'));
      final button = find.descendant(of: card, matching: find.byType(FocusButton)).first;
      expect(tester.state<FocusButtonState>(button).focusNode.hasPrimaryFocus, isTrue, reason: 'card $index');
      final bounds = tester.getRect(card);
      expect(bounds.left, greaterThanOrEqualTo(-.1));
      expect(bounds.right, lessThanOrEqualTo(size.width + .1));
    }
    checkCard(0);
    for (var i = 1; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      checkCard(i);
      if (i < 4) expect(shelf.pixels, 0);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(kIsWeb ? LogicalKeyboardKey.enter : LogicalKeyboardKey.gameButtonA);
    await tester.pumpAndSettle();
    expect(opened, 1);
    for (var i = 7; i >= 0; i--) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      checkCard(i);
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    for (var i = 1; i < 7; i++) {
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    checkCard(7);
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
