import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/util/custom_color_themes.dart';
import 'package:jms/widgets/shared/adaptive_color.dart';
import 'package:jms/widgets/shared/theme_overwrite.dart';

void main() {
  Future<ProviderContainer> makeSettings([ColorThemes? tint]) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: prefs)),
        clientSettingsProvider.overrideWith(
          (ref) =>
              ClientSettingsNotifier(ref)
                ..applyRestoredSettings(ClientSettingsModel.defaultModel().copyWith(themeColor: tint)),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  testWidgets('unchanged preferences reuse both palettes while the contents stay live', (tester) async {
    final container = await makeSettings(ColorThemes.amber);
    late (ThemeData, ThemeData) themes;
    Widget view(String text) => UncontrolledProviderScope(
      container: container,
      child: AdaptiveColor(
        child: (dark, light) {
          themes = (dark, light);
          return Text(text, textDirection: TextDirection.ltr);
        },
      ),
    );
    await tester.pumpWidget(view('one'));
    await tester.pumpAndSettle();
    final first = themes;
    await tester.pumpWidget(view('two'));
    expect(find.text('two'), findsOneWidget);
    expect(themes.$1, same(first.$1));
    expect(themes.$2, same(first.$2));

    final settings = container.read(clientSettingsProvider.notifier);
    final initial = container.read(clientSettingsProvider);
    var previous = themes;
    for (final value in [
      initial.copyWith(themeColor: ColorThemes.blue),
      initial.copyWith(themeColor: ColorThemes.blue, schemeVariant: DynamicSchemeVariant.fidelity),
      initial.copyWith(
        themeColor: ColorThemes.blue,
        schemeVariant: DynamicSchemeVariant.fidelity,
        selectedLocale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      ),
      initial,
    ]) {
      settings.applyRestoredSettings(value);
      await tester.pumpAndSettle();
      expect(themes.$1, isNot(same(previous.$1)));
      expect(themes.$2, isNot(same(previous.$2)));
      previous = themes;
    }
    expect(themes.$1.colorScheme, first.$1.colorScheme);
    expect(themes.$2.colorScheme, first.$2.colorScheme);
  });

  testWidgets('system accents ignore old replies and pause while a fixed palette is selected', (tester) async {
    final accents = <Completer<int?>>[];
    var reads = 0;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(DynamicColorPlugin.channel, (call) async {
      reads++;
      if (call.method != DynamicColorPlugin.accentColorMethodName) return null;
      final reply = Completer<int?>();
      accents.add(reply);
      return reply.future;
    });
    final container = await makeSettings();
    late ThemeData light;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: AdaptiveColor(
          child: (dark, theme) {
            light = theme;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pump();
    final state = tester.state<AdaptiveColorState>(find.byType(AdaptiveColor));
    void resume() => state.didChangeAppLifecycleState(AppLifecycleState.resumed);
    resume();
    await tester.pump();
    expect(accents, hasLength(2));
    final initial = light;
    accents.last.complete(0xff117755);
    await tester.pumpAndSettle();
    final newest = light;
    expect(newest.colorScheme.primary, isNot(initial.colorScheme.primary));
    accents.first.complete(0xff770033);
    await tester.pumpAndSettle();
    expect(light, same(newest));

    final settings = container.read(clientSettingsProvider.notifier);
    final dynamicSettings = container.read(clientSettingsProvider);
    settings.applyRestoredSettings(dynamicSettings.copyWith(themeColor: ColorThemes.amber));
    await tester.pumpAndSettle();
    final fixed = light;
    final before = reads;
    resume();
    await tester.pump();
    expect(reads, before);
    expect(light, same(fixed));
    settings.applyRestoredSettings(dynamicSettings);
    await tester.pumpAndSettle();
    expect(accents, hasLength(3));
    accents.last.complete(0xff770033);
    await tester.pumpAndSettle();
    expect(light.colorScheme.primary, isNot(newest.colorScheme.primary));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('the interface choice updates the light, dark and cached artwork themes together', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: prefs)),
        clientSettingsProvider.overrideWith(
          (ref) => ClientSettingsNotifier(ref)
            ..applyRestoredSettings(
              ClientSettingsModel.defaultModel().copyWith(deriveColorsFromItem: true, amoledBlack: true),
            ),
        ),
      ],
    );
    addTearDown(container.dispose);

    late ThemeData light;
    late ThemeData dark;
    late ThemeData artwork;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: AdaptiveColor(
          child: (darkTheme, lightTheme) {
            dark = darkTheme;
            light = lightTheme;
            return MaterialApp(
              theme: light,
              darkTheme: dark,
              themeMode: ThemeMode.dark,
              home: ThemeOverwrite(
                color: Colors.teal,
                child: (context) {
                  artwork = Theme.of(context);
                  return const SizedBox.shrink();
                },
              ),
            );
          },
        ),
      ),
    );
    final settings = container.read(homeSettingsProvider.notifier);
    for (final classic in [false, true, false]) {
      settings.update((value) => value.copyWith(useClassicBannerStyle: classic));
      await tester.pumpAndSettle();
      for (final theme in [light, dark, artwork]) {
        expect(theme.cardTheme.elevation, classic ? 3 : 0);
        expect(theme.inputDecorationTheme.filled, !classic);
      }
      expect(artwork.colorScheme.surface, Colors.black);
      expect(artwork.colorScheme.primary, isNot(dark.colorScheme.primary));
    }
    expect(tester.takeException(), isNull);
  });
}
