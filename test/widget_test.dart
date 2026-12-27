import 'dart:convert';

import 'package:background_downloader/background_downloader.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/bootstrap/startup_settings.dart';
import 'package:jms/main.dart';
import 'package:jms/models/settings/arguments_model.dart';
import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/models/settings/home_settings_model.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/diagnostics_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/sync/background_download_provider.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/screens/login/login_screen.dart';
import 'package:jms/screens/login/login_screen_credentials.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/custom_color_themes.dart';
import 'package:jms/util/settings_backup.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/util/update_checker.dart';
import 'package:jms/util/update_controller.dart';
import 'package:jms/widgets/media_query_scaler.dart';

class _FileDownloader extends Fake implements FileDownloader {}

class _Downloader extends BackgroundDownloader {
  final locales = <Locale>[];

  @override
  FileDownloader build() => _FileDownloader();

  @override
  void updateTranslations(BuildContext context) => locales.add(Localizations.localeOf(context));
}

Future<ProviderContainer> _start(
  WidgetTester tester,
  SharedPreferences preferences, {
  List<Override> overrides = const [],
  VoidCallback? onColorProbe,
}) async {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/connectivity'), (call) async => ['wifi']);
  messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/connectivity_status'),
    (call) async => null,
  );
  messenger.setMockMethodCallHandler(DynamicColorPlugin.channel, (call) async {
    onColorProbe?.call();
    return null;
  });
  final container = ProviderContainer(
    overrides: [
      ...startupPreferences(preferences),
      argumentsStateProvider.overrideWith((ref) => ArgumentsModel(skipNotifications: true)),
      updateProvider.overrideWith(
        (ref) => UpdateController(checker: UpdateChecker(), bridge: AndroidUpdateBridge(), supported: false),
      ),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: AdaptiveLayoutBuilder(child: (context) => const Main()),
    ),
  );
  return container;
}

void main() {
  testWidgets('JMS startup without an account reaches server login without authenticating', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = await _start(tester, preferences);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(LoginScreenCredentials), findsOneWidget);
    MaterialApp currentApp() => tester.widget<MaterialApp>(find.byType(MaterialApp));
    final app = currentApp();
    expect(app.title, 'JMS');
    await container.read(diagnosticsProvider).setEnabled(false);
    await tester.pumpAndSettle();
    expect(currentApp(), same(app));
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [450.0, 1080.0, 450.0, 1080.0]) {
      tester.view.physicalSize = Size(width, 780) * tester.view.devicePixelRatio;
      await tester.pumpAndSettle();
      expect(
        AdaptiveLayout.layoutOf(tester.element(find.byType(MaterialApp))),
        width < 600 ? ViewSize.phone : ViewSize.tablet,
      );
      expect(currentApp(), same(app));
    }
    for (final enabled in [true, false]) {
      container
          .read(argumentsStateProvider.notifier)
          .update((value) => value.copyWith(leanBackMode: enabled, htpcMode: enabled));
      await tester.pumpAndSettle();
      expect(tester.widget<MediaQueryScaler>(find.byType(MediaQueryScaler)).enable, enabled);
    }
    expect(find.byType(ThemesData), findsOneWidget);
    expect(container.read(userProvider), isNull);
    expect(preferences.getStringList('loginCredentialsKey'), isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('activity tracking survives scope changes without replacing the app', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    var activationCount = 0;
    final container = await _start(
      tester,
      preferences,
      overrides: [
        backgroundDownloaderProvider.overrideWith(_Downloader.new),
        viewingActivityProvider.overrideWith((ref) => ViewingActivity(preferences, 'fixture.${activationCount++}')),
      ],
    );
    await tester.pumpAndSettle();
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    for (var i = 0; i < 4; i++) {
      container.invalidate(viewingActivityProvider);
      await tester.pumpAndSettle();
      expect(tester.widget<MaterialApp>(find.byType(MaterialApp)), same(app));
    }
    expect(activationCount, 5);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final source in ['fresh', 'legacy', 'bundle', 'damaged', 'empty layouts']) {
    testWidgets('first frame uses $source appearance without rewriting preferences', (tester) async {
      final custom = source == 'bundle' || source == 'legacy';
      final client = ClientSettingsModel.defaultModel().copyWith(
        themeColor: ColorThemes.amber,
        themeMode: ThemeMode.dark,
        selectedLocale: const Locale('fr'),
      );
      final home = HomeSettingsModel.defaultModel().copyWith(useClassicBannerStyle: true);
      final seed = <String, Object>{
        if (custom) 'homeSettings': jsonEncode(home.toJson()),
        if (source == 'legacy') 'clientSettings': jsonEncode(client.toJson()),
        if (source == 'bundle')
          SettingsBundleStore.key: jsonEncode({'schemaVersion': 1, 'client': client.toJson(), 'player': {}}),
        if (source == 'damaged') ...{'homeSettings': '{', 'clientSettings': '{'},
        if (source == 'empty layouts') 'homeSettings': '{"layoutStates":[],"screenLayouts":[]}',
      };
      SharedPreferences.setMockInitialValues(seed);
      final preferences = await SharedPreferences.getInstance();
      var probes = 0;
      final container = await _start(
        tester,
        preferences,
        overrides: [backgroundDownloaderProvider.overrideWith(_Downloader.new)],
        onColorProbe: () => probes++,
      );
      final first = tester.widget<MaterialApp>(find.byType(MaterialApp));
      await tester.pumpAndSettle();
      final settled = tester.widget<MaterialApp>(find.byType(MaterialApp));
      final locales = (container.read(backgroundDownloaderProvider.notifier) as _Downloader).locales;
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(EditableText).hitTestable(), findsOneWidget);
      if (source == 'empty layouts') {
        final layout = AdaptiveLayout.of(tester.element(find.byType(MaterialApp)));
        expect((layout.viewSize, layout.layoutMode), (ViewSize.tablet, LayoutMode.single));
      }
      expect(first.themeMode, custom ? ThemeMode.dark : ThemeMode.system);
      expect(container.read(homeSettingsProvider).useClassicBannerStyle, custom);
      if (custom) expect(first.locale, const Locale('fr'));
      expect(first, same(settled));
      expect(locales, hasLength(1));
      expect(probes, custom ? 0 : greaterThan(0));
      for (final entry in seed.entries) {
        expect(preferences.get(entry.key), entry.value);
      }
      if (custom) {
        container.read(clientSettingsProvider.notifier).setThemeMode(ThemeMode.light);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 2));
        expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode, ThemeMode.light);
        expect(container.read(sharedUtilityProvider).clientSettings.themeMode, ThemeMode.light);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
