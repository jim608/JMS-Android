import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/screens/shared/media/carousel_banner.dart';
import 'package:jms/screens/shared/media/media_banner.dart';
import 'package:jms/screens/shared/media/tv_slider_banner.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/widgets/shared/jms_slider.dart';

Future<void> _mount(
  WidgetTester tester, {
  List<String> titles = const ['First', 'Second', 'Third'],
  bool reduced = false,
  bool lowResource = false,
  bool accessible = false,
  bool active = true,
  bool tv = false,
  bool classic = false,
}) async {
  final movies = titles
      .map(
        (name) =>
            MovieModel.fromBaseDto(dto.BaseItemDto(id: name, name: name), null),
      )
      .toList();
  final theme = JmsTheme.theme(
    JmsTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [lowResourceModeProvider.overrideWithValue(lowResource)],
      child: MaterialApp(
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        theme: theme,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduced,
              accessibleNavigation: accessible,
            ),
            child: TickerMode(
              enabled: active,
              child: ThemesData(
                light: theme,
                dark: theme,
                child: AdaptiveLayout(
                  data: AdaptiveLayoutModel(
                    viewSize: ViewSize.desktop,
                    layoutMode: LayoutMode.single,
                    inputDevice: tv ? InputDevice.dPad : InputDevice.pointer,
                    controllerMode: tv,
                    platform: TargetPlatform.linux,
                    isDesktop: true,
                    posterDefaults: const PosterDefaults(
                      size: 240,
                      ratio: 0.55,
                    ),
                    controller: const {},
                    sideBarWidth: 0,
                    topBarHeight: 0,
                    statusBarHeight: 0,
                  ),
                  child: Scaffold(
                    body: SingleChildScrollView(
                      child: Column(
                        children: [
                          if (classic)
                            CarouselBanner(items: movies, useClassicStyle: true)
                          else if (tv)
                            TVSliderBanner(
                              items: movies,
                              onSelect: (_) {},
                              maxHeight: 310,
                            )
                          else
                            MediaBanner(items: movies),
                          const SizedBox(height: 1000),
                        ],
                      ),
                    ),
                  ),
                ),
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
  const period = Duration(seconds: 8);
  Future<void> wait(WidgetTester tester) async {
    await tester.pump(period);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'removing an active swipe restores opacity when the banner list grows again',
    (tester) async {
      await _mount(tester);
      final swipe = find.byKey(const Key('media-banner-swipe'));
      double opacity() => tester
          .widget<Opacity>(
            find.descendant(of: swipe, matching: find.byType(Opacity)).first,
          )
          .opacity;
      final drag = await tester.startGesture(tester.getCenter(swipe));
      await drag.moveBy(const Offset(-35, 0));
      await tester.pump();
      await drag.moveBy(const Offset(-220, 0));
      await tester.pump();
      expect(opacity(), lessThan(1));
      await _mount(tester, titles: ['First']);
      await drag.up();
      await _mount(tester);
      expect(opacity(), 1);
      await wait(tester);
      expect(find.text('Second'), findsOneWidget);
    },
  );

  testWidgets(
    'reordering preserves the artwork focus but replacing a held item cancels activation',
    (tester) async {
      await _mount(tester);
      FocusButtonState artwork() =>
          tester.state<FocusButtonState>(find.byType(FocusButton).first);
      final before = artwork();
      before.focusNode.requestFocus();
      await tester.pumpAndSettle();
      await _mount(tester, titles: ['Second', 'First']);
      expect(artwork(), same(before));
      // The web test runner has no gamepad keyCode mapping.
      const accept = kIsWeb ? LogicalKeyboardKey.enter : LogicalKeyboardKey.gameButtonA;
      await tester.sendKeyDownEvent(accept);
      await _mount(tester, titles: ['Second', 'Third']);
      await tester.sendKeyUpEvent(accept);
      expect(artwork(), isNot(same(before)));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'banner keeps selection through reorders, removal and empty data',
    (tester) async {
      await _mount(tester);
      await wait(tester);
      expect(find.text('Second'), findsOneWidget);
      await _mount(tester, titles: ['Second', 'First']);
      expect(find.text('Second'), findsOneWidget);
      await _mount(tester, titles: ['First']);
      await wait(tester);
      expect(find.text('First'), findsOneWidget);
      expect(find.byType(JmsSlider), findsNothing);
      await _mount(tester, titles: []);
      expect(find.text('First'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final reason in ['reduced', 'low resource', 'accessible', 'offstage']) {
    testWidgets('banner pauses automatic paging when $reason', (tester) async {
      await _mount(
        tester,
        reduced: reason == 'reduced',
        lowResource: reason == 'low resource',
        accessible: reason == 'accessible',
        active: reason != 'offstage',
      );
      await wait(tester);
      expect(find.text('First'), findsOneWidget);
      if (reason == 'reduced' || reason == 'low resource') {
        expect(
          tester.widget<JmsSlider>(find.byType(JmsSlider)).animation,
          Duration.zero,
        );
        await tester.tap(find.byTooltip('Next page'));
        await tester.pumpAndSettle();
        expect(find.text('Second'), findsOneWidget);
      }
    });
  }

  testWidgets(
    'banner does not replace an item under keyboard focus or a modal',
    (tester) async {
      await _mount(tester);
      final node = tester
          .state<FocusButtonState>(find.byType(FocusButton).first)
          .focusNode;
      node.requestFocus();
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      await wait(tester);
      expect(find.text('First'), findsOneWidget);
      node.unfocus();
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(MediaBanner));
      final dialog = showDialog<void>(
        context: context,
        builder: (_) => const Dialog(child: Text('Paused')),
      );
      await tester.pumpAndSettle();
      await wait(tester);
      expect(find.text('First'), findsOneWidget);
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      await dialog;
      await wait(tester);
      expect(find.text('Second'), findsOneWidget);
    },
  );

  testWidgets(
    'classic desktop arrows fade without rebuilding the carousel and stop intercepting on exit',
    (tester) async {
      await _mount(tester, classic: true);
      final carousel = tester.widget<CarouselView>(find.byType(CarouselView));
      final next = find.byTooltip('Next page').hitTestable();
      expect(next, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getCenter(find.byType(CarouselView)),
      );
      await tester.pumpAndSettle();
      expect(next, findsOneWidget);
      expect(
        tester.widget<CarouselView>(find.byType(CarouselView)),
        same(carousel),
      );
      await mouse.moveTo(const Offset(10, 500));
      await tester.pump();
      expect(next, findsNothing);
    },
  );

  testWidgets(
    'fast slider changes retain only the current and last outgoing banner',
    (tester) async {
      await _mount(tester, titles: List.generate(24, (i) => 'Movie $i'));
      final slider = find.byType(JmsSlider);
      final strip = tester.getRect(slider);
      final drag = await tester.startGesture(
        strip.centerLeft + const Offset(2, 0),
      );
      for (var step = 1; step <= 10; step++) {
        await drag.moveTo(
          strip.centerLeft + Offset(strip.width * step / 11, 0),
        );
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.byType(JmsImage).evaluate().length, lessThanOrEqualTo(2));
        expect(
          find.textContaining('Movie ').evaluate().length,
          lessThanOrEqualTo(2),
        );
      }
      await drag.up();
      await tester.pumpAndSettle();
      final page = tester.widget<JmsSlider>(slider).value.round();
      expect(page, greaterThan(15));
      expect(find.text('Movie $page'), findsOneWidget);
      expect(find.byType(JmsImage), findsOneWidget);
    },
  );

  testWidgets('rotation resumes only after a full visible interval', (
    tester,
  ) async {
    await _mount(tester);
    final scroll = Scrollable.of(
      tester.element(find.byType(MediaBanner)),
    ).position;
    scroll.jumpTo(500);
    await tester.pumpAndSettle();
    await wait(tester);
    expect(find.text('First'), findsOneWidget);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('First'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsOneWidget);
  });

  testWidgets('hover and lifecycle suspend rotation without catching up', (
    tester,
  ) async {
    await _mount(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(
      location: tester.getCenter(find.byType(MediaBanner)),
    );
    await tester.pump();
    await wait(tester);
    expect(find.text('First'), findsOneWidget);
    await mouse.moveTo(const Offset(10, 500));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await wait(tester);
    expect(find.text('First'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await wait(tester);
    expect(find.text('Second'), findsOneWidget);
  });

  for (final lowResource in [false, true]) {
    testWidgets(
      'TV banner bounds pager work and artwork transitions, low resource $lowResource',
      (tester) async {
        await _mount(
          tester,
          tv: true,
          lowResource: lowResource,
          titles: List.generate(60, (i) => 'Movie $i'),
        );
        final banner = find.byType(TVSliderBanner);
        final switcher = find.descendant(
          of: banner,
          matching: find.byType(AnimatedSwitcher),
        );
        expect(
          tester.widget<AnimatedSwitcher>(switcher.first).duration,
          lowResource ? Duration.zero : InterfaceMotion.transition,
        );
        final dots = find.descendant(
          of: banner,
          matching: find.byWidgetPredicate(
            (w) => w is AnimatedContainer && w.key is ValueKey<(String, int)>,
          ),
        );
        expect(dots, findsNWidgets(7));
        final images = find.descendant(
          of: switcher.first,
          matching: find.byType(JmsImage),
        );
        for (var n = 1; n <= 4; n++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump(const Duration(milliseconds: 32));
          expect(find.byKey(ValueKey('Movie $n')), findsOneWidget);
          expect(
            images.evaluate().length,
            lessThanOrEqualTo(lowResource ? 1 : 2),
          );
        }
        await tester.pumpAndSettle();
        expect(images, findsOneWidget);
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
