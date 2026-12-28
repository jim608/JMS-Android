import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/keyboard/alpha_numeric_keyboard.dart';
import 'package:jms/widgets/keyboard/slide_in_keyboard.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/interface_typography_environment_stub.dart'
    if (dart.library.js_interop) 'helpers/interface_typography_environment_web.dart';

Future<TextEditingController> _open(
  WidgetTester tester, {
  required Size size,
  required double scale,
  required FutureOr<List<String>> Function(String) search,
  String initial = '',
  bool checkTransition = false,
  Locale keyboardLocale = const Locale('en', 'US'),
}) async {
  // The keyboard follows the device language when no profile language
  // is selected. Keep that input independent of the test machine.
  tester.platformDispatcher.localeTestValue = keyboardLocale;
  addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final controller = TextEditingController(text: initial);
  const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
  final router = RootStackRouter.build(
    routes: [
      NamedRouteDef(
        name: 'KeyboardTest',
        path: '/',
        builder: (context, _) => CustomKeyboardWrapper(
          child: Scaffold(
            key: const Key('keyboard-page'),
            body: TextButton(
              onPressed: () =>
                  openKeyboard<void>(context, controller, inputAction: TextInputAction.search, searchQuery: search),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    router.dispose();
    isKeyboardOpen.value = false;
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: preferences)),
      ],
      child: MaterialApp.router(
        locale: locale,
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: JmsTheme.theme(
          JmsTheme.defaultScheme(Brightness.dark),
          DynamicSchemeVariant.tonalSpot,
          locale: locale,
        ),
        routerConfig: router.config(),
        builder: (context, child) => AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.tablet,
            layoutMode: LayoutMode.single,
            platform: TargetPlatform.linux,
            inputDevice: InputDevice.dPad,
            controllerMode: true,
            isDesktop: true,
            controller: {},
            posterDefaults: PosterDefaults(size: 240, ratio: .55),
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              padding: const EdgeInsets.only(top: 32, bottom: 16),
              navigationMode: NavigationMode.directional,
            ),
            child: ControllerNavigation(onBack: () => router.maybePopTop(), child: child!),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open'));
  if (checkTransition) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    final panel = find.byWidgetPredicate(
      (widget) =>
          widget is FractionallySizedBox &&
          widget.widthFactor == keyboardWidthFactor,
    );
    final edge = tester.getTopRight(panel).dx;
    expect(edge, inExclusiveRange(0, size.width * keyboardWidthFactor));
    expect(
      tester.getTopLeft(find.byKey(const Key('keyboard-page'))).dx,
      closeTo(edge, 1),
    );
  }
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final restore = useBundledTypographyFonts();
  tearDownAll(restore);
  setUpAll(() async {
    if (kIsWeb) return;
    final loader = FontLoader('NotoSansTC');
    loader.addFont(rootBundle.load('assets/fonts/notosanstc/NotoSansTC-Regular.ttf'));
    await loader.load();
  });

  testWidgets('the focused key sends the displayed character on a Chinese keyboard', (tester) async {
    final controller = await _open(tester, size: const Size(1280, 800), scale: 1,
      search: (_) => [], keyboardLocale: const Locale('zh', 'TW'));
    expect(find.text('\u554a').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.text, '\u554a');
  });

  testWidgets('keyboard meets the resized page throughout the slide', (
    tester,
  ) async {
    await _open(
      tester,
      size: const Size(1280, 800),
      scale: 1,
      search: (_) => [],
      checkTransition: true,
    );
  });

  for (final (size, scale) in [
    (const Size(800, 500), 1.5),
    (const Size(1280, 800), 1.0),
    (const Size(854, 480), 2.0),
  ]) {
    testWidgets('handheld search keeps keys visible and suggestions reachable at $size x$scale', (tester) async {
      final results = List.generate(5, (i) => '搜尋建議第$i筆內容很長的電影名稱');
      final controller = await _open(tester, size: size, scale: scale, search: (q) => q.isEmpty ? [] : results);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.text, 'a');
      expect(
        find.descendant(of: find.byType(AlphaNumericKeyboard), matching: find.text('a')).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('CLEAR').hitTestable(), findsOneWidget);
      expect(tester.getRect(find.byType(AlphaNumericKeyboard)).bottom, lessThanOrEqualTo(size.height - 16));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      final last = find.text(results.last);
      bool lastFocused() => FocusManager.instance.primaryFocus!.rect.contains(tester.getCenter(last));
      for (var i = 0; i < results.length && !lastFocused(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(lastFocused(), isTrue);
      expect(tester.getRect(last).bottom, lessThan(tester.getRect(find.byType(AlphaNumericKeyboard)).top));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.text, results.last);
      expect(isKeyboardOpen.value, isFalse);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('a burst of remote keys requests only the final input and clearing cancels pending work', (tester) async {
    final calls = <String>[];
    final controller = await _open(tester, size: const Size(1280, 800), scale: 1, search: (query) {
      calls.add(query);
      return ['match $query'];
    });
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(controller.text, 'aaa');
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pumpAndSettle();
    expect(calls, ['aaa']);
    expect(find.text('match aaa'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('match aaa'), findsNothing);
    await tester.tap(find.text('CLEAR'));
    await tester.pump(const Duration(milliseconds: 260));
    expect(calls, ['aaa']);
  });

  testWidgets('errors are contained and the next key can still find suggestions', (tester) async {
    await _open(tester, size: const Size(1280, 800), scale: 1, search: (query) async {
      if (query == 'a') throw Exception('network');
      return ['recovered'];
    });
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pumpAndSettle();
    expect(find.text('recovered'), findsOneWidget);
  });

  testWidgets('backspace is safe on empty input and removes a whole character', (tester) async {
    final controller = await _open(tester, size: const Size(800, 500), scale: 1, search: (_) => [], initial: '🌊');
    final erase = find.byIcon(Icons.backspace_rounded);
    await tester.tap(erase);
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
    await tester.tap(erase);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets('older responses never replace the most recent search results', (tester) async {
    final pending = Completer<List<String>>();
    await _open(
      tester,
      size: const Size(1280, 800),
      scale: 1,
      initial: 'a',
      search: (query) => query == 'a' ? pending.future : ['new result'],
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('new result'), findsOneWidget);
    pending.complete(['old result']);
    await tester.pumpAndSettle();
    expect(find.text('old result'), findsNothing);
    expect(find.text('new result'), findsOneWidget);
    await tester.tap(find.text('CLEAR'));
    await tester.pumpAndSettle();
    expect(find.text('new result'), findsNothing);
  });

  testWidgets('closing the keyboard discards in-flight suggestions', (tester) async {
    final pending = Completer<List<String>>();
    await _open(tester, size: const Size(1280, 800), scale: 1, initial: 'a', search: (_) => pending.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlphaNumericKeyboard), findsNothing);
    pending.complete(['late result']);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
