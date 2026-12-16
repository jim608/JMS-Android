import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/providers/diagnostics_provider.dart';
import 'package:jms/screens/settings/widgets/settings_diagnostics_information.dart';
import 'package:jms/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/interface_typography_environment_stub.dart'
    if (dart.library.js_interop) 'helpers/interface_typography_environment_web.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final restoreFonts = useBundledTypographyFonts();
  tearDownAll(restoreFonts);
  setUpAll(() async {
    if (kIsWeb) return;
    final font = FontLoader('OpenSans')..addFont(rootBundle.load('assets/fonts/opensans/OpenSans.ttf'));
    await font.load();
  });

  Future<void> showSettings(
          WidgetTester tester, DiagnosticsSettings settings) =>
      tester.pumpWidget(ProviderScope(
          overrides: [
            diagnosticsProvider.overrideWith((ref) => settings),
          ],
          child: MaterialApp(
            theme: JmsTheme.theme(JmsTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: SingleChildScrollView(child: SettingsDiagnosticsInformation())),
          )));

  for (final (size, keyboard) in [(const Size(320, 568), 264.0), (const Size(568, 320), 160.0)]) {
    testWidgets('Endpoint stays editable with the touch keyboard at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final settings = DiagnosticsSettings(
        preferences: await SharedPreferences.getInstance(),
        version: '0.12.1-jms.70',
        buildId: 'JMS-test',
        platform: 'android',
      );
      const initial = 'https://a.example.org/api/jms/diagnostics/v1';
      const manual = 'https://b.example.org/api/jms/diagnostics/v1';
      await settings.activateServer('server-a', initial);
      await showSettings(tester, settings);
      final endpoint = find.text('Diagnostic endpoint');
      await tester.ensureVisible(endpoint);
      await tester.pumpAndSettle();
      await tester.tap(endpoint);
      await tester.pumpAndSettle();
      final field = find.byType(EditableText);
      await tester.showKeyboard(field);
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      expect(field.hitTestable(), findsOneWidget);
      expect(tester.getSize(field).height, greaterThan(0));
      expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(size.height - keyboard));
      await tester.enterText(field, manual);
      await tester.pumpAndSettle();
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(settings.endpointValue, manual);
      expect(settings.enabled, isFalse);
    });
  }

  testWidgets('extended reports need a second consent and support downgrade', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = DiagnosticsSettings(preferences: await SharedPreferences.getInstance(),
      version: '0.11.1-jms.28', buildId: 'JMS-0.11.1-jms.28-123456abcdef', platform:'android');
    await settings.activateServer('one','https://diagnostics.example.org/api/jms/diagnostics/v1');
    await showSettings(tester,settings);
    expect(find.text('Extended diagnostics'),findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agree and enable'));
    await tester.pumpAndSettle();
    expect(settings.extendedEnabled,isFalse);
    await tester.tap(find.text('Extended diagnostics'));
    await tester.pumpAndSettle();
    expect(find.textContaining('device category'),findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(settings.extendedEnabled,isFalse);
    await tester.tap(find.text('Extended diagnostics'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agree and enable'));
    await tester.pumpAndSettle();
    expect(settings.extendedEnabled,isTrue);
    await tester.tap(find.text('Extended diagnostics'));
    await tester.pumpAndSettle();
    expect(settings.enabled,isTrue);
    expect(settings.extendedEnabled,isFalse);
    await tester.tap(find.text('Extended diagnostics'));
    await tester.pumpAndSettle();
    await settings.activateServer('two','https://diagnostics.example.org/api/jms/diagnostics/v1');
    await tester.tap(find.text('Agree and enable'));
    await tester.pumpAndSettle();
    expect(settings.enabled,isFalse);
    expect(settings.extendedEnabled,isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'enabling requires explicit consent; cancelling and switching off persist safely',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = DiagnosticsSettings(
        preferences: prefs,
        version: '0.11.1-jms.25',
        buildId: 'JMS-0.11.1-jms.25-123456abcdef',
        platform: 'android',
        configuredEndpoint:
            'https://diagnostics.example.org/api/jms/diagnostics/v1');
    await settings.activateServer(null, null);
    await tester.pumpWidget(ProviderScope(
        overrides: [
          diagnosticsProvider.overrideWith((ref) => settings),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SettingsDiagnosticsInformation()),
        )));
    expect(settings.enabled, false);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(settings.enabled, false);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(settings.enabled, false);
    expect(prefs.getBool(DiagnosticsSettings.consentKey), isNull);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agree and enable'));
    await tester.pumpAndSettle();
    expect(settings.enabled, true);
    expect(prefs.getBool(DiagnosticsSettings.consentKey), true);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(settings.enabled, false);
    expect(prefs.getBool(DiagnosticsSettings.consentKey), false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'server receiver is visible and a stale consent dialog cannot enable another scope',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = DiagnosticsSettings(
      preferences: await SharedPreferences.getInstance(),
      version: '0.11.1-jms.28',
      buildId: 'JMS-0.11.1-jms.28-123456abcdef',
      platform: 'android',
    );
    const receiverA = 'https://a.example.org/api/jms/diagnostics/v1';
    const receiverB = 'https://b.example.org/api/jms/diagnostics/v1';
    await settings.activateServer('server-a', receiverA);
    await showSettings(tester, settings);
    expect(find.text(receiverA), findsOneWidget);
    expect(find.text('Server'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await settings.activateServer('server-b', receiverB);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agree and enable'));
    await tester.pumpAndSettle();
    expect(settings.endpointValue, receiverB);
    expect(settings.enabled, false);
    expect(find.text(receiverB), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'endpoint edits opened for one scope cannot overwrite another scope',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = DiagnosticsSettings(
      preferences: await SharedPreferences.getInstance(),
      version: '0.11.1-jms.28',
      buildId: 'JMS-0.11.1-jms.28-123456abcdef',
      platform: 'android',
    );
    const receiverA = 'https://a.example.org/api/jms/diagnostics/v1';
    const receiverB = 'https://b.example.org/api/jms/diagnostics/v1';
    await settings.activateServer('server-a', receiverA);
    await showSettings(tester, settings);
    await tester.tap(find.text('Diagnostic endpoint'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField),
        'https://manual.example.org/api/jms/diagnostics/v1');
    await settings.activateServer('server-b', receiverB);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(settings.endpointValue, receiverB);
    expect(settings.serverProvided, true);
    expect(settings.enabled, false);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
