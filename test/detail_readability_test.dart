import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/screens/shared/detail_viewport.dart';
import 'package:jms/screens/shared/media/expanding_text.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';

Widget _screen(String text, {bool reduced = false, Widget? body, InputDevice input = InputDevice.touch}) =>
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: AdaptiveLayout(
              data: AdaptiveLayoutModel(
                viewSize: ViewSize.phone,
                layoutMode: LayoutMode.single,
                inputDevice: input,
                platform: TargetPlatform.android,
                isDesktop: false,
                posterDefaults: const PosterDefaults(size: 180, ratio: 0.7),
                controller: {},
                sideBarWidth: 0,
                topBarHeight: 0,
                statusBarHeight: 0,
              ),
              child: Scaffold(
                body: body ?? SingleChildScrollView(child: ExpandingText(text: text)),
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  String shown(WidgetTester tester) => tester.widget<HtmlWidget>(find.byType(HtmlWidget)).html;

  testWidgets('a short header remains legible on a black or white backdrop in either theme', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 360);
    addTearDown(tester.view.reset);
    for (final brightness in Brightness.values) {
      final theme = ThemeData(brightness: brightness);
      await tester.pumpWidget(_screen('', body: Theme(data: theme, child: const SizedBox.shrink(key: Key('art')))));
      final context = tester.element(find.byKey(const Key('art')));
      final tint = DetailViewport.backdropTint(context) ?? Colors.transparent;
      final foreground = theme.colorScheme.onSurface.computeLuminance();
      for (final art in [Colors.black, Colors.white]) {
        final background = Color.alphaBlend(tint, art).computeLuminance();
        final ratio = (foreground + .05) / (background + .05);
        expect(ratio < 1 ? 1 / ratio : ratio, greaterThanOrEqualTo(3), reason: '$brightness $art');
      }
      expect(tint.a, lessThan(.70));
    }
  });

  testWidgets('a scrolled detail cannot paint or receive taps behind a short landscape toolbar', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 360);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    Widget page(InputDevice input) => _screen(
      '',
      input: input,
      body: DetailViewport(
        child: SingleChildScrollView(
          controller: controller,
          child: const Column(
            children: [
              SizedBox(height: 80),
              SizedBox(height: 60, width: 600, child: Text('Long title')),
              SizedBox(height: 1000),
            ],
          ),
        ),
        toolbar: const [SizedBox(key: Key('toolbar'), height: 60, width: 600, child: Text('Toolbar'))],
      ),
    );
    await tester.pumpWidget(page(InputDevice.touch));
    await tester.pumpAndSettle();
    final top = tester.getBottomLeft(find.byKey(const Key('toolbar'))).dy;
    final viewport = find.byType(SingleChildScrollView);
    expect(tester.getTopLeft(viewport).dy, greaterThanOrEqualTo(top));
    controller.jumpTo(106);
    await tester.pump();
    expect(tester.getTopLeft(viewport).dy, greaterThanOrEqualTo(top));
    await tester.pumpWidget(page(InputDevice.dPad));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(viewport).dy, 0);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(page(InputDevice.touch));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(viewport).dy, 0);
  });

  testWidgets('short descriptions never hide a tail without an expand action', (tester) async {
    final description = '${'A' * 200} complete ending.';
    await tester.pumpWidget(_screen(description));
    await tester.pumpAndSettle();
    expect(find.bySubtype<TextButton>(), findsNothing);
    expect(shown(tester), description);
  });

  for (final reduced in [true, false]) {
    testWidgets('expanding and collapsing descriptions preserves full characters, reduced=$reduced', (tester) async {
      final prefix = '${'a' * 199}🌕';
      final description = '$prefix${' word' * 46}完整結尾🎬';
      await tester.pumpWidget(_screen(description, reduced: reduced));
      await tester.pumpAndSettle();
      expect(shown(tester), startsWith(prefix));
      expect(shown(tester), isNot(description));
      await tester.tap(find.bySubtype<TextButton>());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(shown(tester), description);
      await tester.tap(find.bySubtype<TextButton>());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(shown(tester), startsWith(prefix));
      expect(shown(tester), isNot(description));
    });
  }

  testWidgets('in reduced motion, arriving metadata can resize inside layout without a ticker', (tester) async {
    await tester.pumpWidget(_screen('Loading', reduced: true));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_screen('Two lines<br>of metadata', reduced: true));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.descendant(of: find.byType(ExpandingText), matching: find.byType(AnimatedSize)), findsNothing);
  });
}
