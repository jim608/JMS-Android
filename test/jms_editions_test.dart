import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/screens/settings/widgets/settings_update_information.dart';
import 'package:jms/util/jms_edition.dart';
import 'package:jms/util/update_checker.dart';
import 'package:jms/util/update_controller.dart';

import 'jms_update_flow_test.dart' show FlowBridge, FlowChecker, flowRelease;

const _channel = MethodChannel('com.jim608.jms/editions');
const _select = ValueKey('jms-channel-select');
const _switch = ValueKey('jms-edition-switch');
const _confirm = ValueKey('jms-edition-confirm');

Future<UpdateController> _mount(WidgetTester tester, {required bool early, Future<bool> Function(Uri)? open}) async {
  final controller = UpdateController(
    checker: FlowChecker(const UpdateCheckResult(UpdateStatus.noRelease)),
    bridge: FlowBridge(),
    earlyEdition: early,
  );
  await controller.initialize();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [updateProvider.overrideWith((ref) => controller)],
      child: MaterialApp(
        locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(child: SettingsUpdateInformation(openExternalLink: open)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _tap(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<MethodCall> calls;
  String? answer;
  setUp(() {
    SharedPreferences.setMockInitialValues({'jms.update.auto': false, 'jms.update.prerelease': true});
    answer = 'opened';
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return answer;
    });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null),
  );

  test('early edition cannot restore, check, download or install from the regular app feed', () async {
    final bridge = FlowBridge()..restored = UpdateTransfer(flowRelease(), UpdateStatus.downloaded);
    final checker = FlowChecker(UpdateCheckResult(UpdateStatus.available, flowRelease()));
    final early = UpdateController(
      checker: checker,
      bridge: bridge,
      earlyEdition: true,
      preferences: () => throw StateError('Early access must not load regular updater state'),
    );
    addTearDown(early.dispose);
    await early.initialize();
    await early.check();
    await early.setPrerelease(true);
    early.setAutoDownloadAllowed(true);
    await early.download();
    await early.install();
    expect(early.edition, JmsEdition.early);
    expect(early.supported, isFalse);
    expect(early.hasVerifiedDownload, isFalse);
    expect(early.hasNewUpdate, isFalse);
    expect(early.latestRelease, isNull);
    expect([bridge.deviceCalls, checker.checks, bridge.downloads, bridge.installs], [0, 0, 0, 0]);
  });

  testWidgets('existing beta preference can switch to stable and back without installing anything', (tester) async {
    final controller = await _mount(tester, early: false);
    final preferences = await SharedPreferences.getInstance();
    expect(controller.edition, JmsEdition.beta);
    expect(find.text('測試版'), findsOneWidget);
    expect(find.text('早期測試版'), findsOneWidget);
    for (final choice in [JmsEdition.stable, JmsEdition.beta]) {
      await _tap(tester, _select);
      await _tap(tester, ValueKey('jms-channel-${choice.name}'));
      expect(controller.edition, choice);
      expect(preferences.getBool('jms.update.prerelease'), choice == JmsEdition.beta);
    }
    expect(calls, isEmpty);
  });

  for (final early in [false, true]) {
    testWidgets('confirm or cancel a sibling app launch without changing data, early=$early', (tester) async {
      final controller = await _mount(tester, early: early);
      final preferences = await SharedPreferences.getInstance();
      final initial = {for (final key in preferences.getKeys()) key: preferences.get(key)};
      expect(find.byKey(_select), early ? findsNothing : findsOneWidget);
      if (early) {
        expect(find.text('切回原版'), findsOneWidget);
        expect(find.text('檢查更新'), findsNothing);
      }
      await _tap(tester, _switch);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await _tap(tester, _switch);
      await _tap(tester, _confirm);
      expect(calls.single.method, 'openOtherEdition');
      expect(calls.single.arguments, isNull);
      expect(controller.edition, early ? JmsEdition.early : JmsEdition.beta);
      expect({for (final key in preferences.getKeys()) key: preferences.get(key)}, initial);
    });

    testWidgets('a missing sibling keeps the running edition, early=$early', (tester) async {
      answer = 'missing';
      final controller = await _mount(tester, early: early);
      await _tap(tester, _switch);
      await _tap(tester, _confirm);
      expect(find.textContaining(early ? '找不到原版' : '尚未安裝早期測試版'), findsOneWidget);
      expect(controller.edition, early ? JmsEdition.early : JmsEdition.beta);
      expect(calls, hasLength(1));
    });
  }

  testWidgets('a signing mismatch fails closed', (tester) async {
    answer = 'untrusted';
    await _mount(tester, early: true);
    await _tap(tester, _switch);
    await _tap(tester, _confirm);
    expect(find.textContaining('簽章不一致'), findsOneWidget);
    expect(calls, hasLength(1));
  });

  testWidgets('playback starting while confirmation is open prevents switching', (tester) async {
    final updates = await _mount(tester, early: true);
    await _tap(tester, _switch);
    updates.setPlayback(true);
    await tester.pump();
    await _tap(tester, _confirm);
    expect(calls, isEmpty);
  });

  testWidgets('a narrow layout opens only the public version archive', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final links = <Uri>[];
    await _mount(
      tester,
      early: true,
      open: (uri) async {
        links.add(uri);
        return true;
      },
    );
    await _tap(tester, const ValueKey('jms-edition-history'));
    expect(links.single.toString(), 'https://github.com/jim608/JMS-Android/releases');
    expect(tester.takeException(), isNull);
    expect(calls, isEmpty);
  });

  testWidgets('desktop uses the separate launcher, never an Android intent', (tester) async {
    await _mount(tester, early: true);
    await _tap(tester, _switch);
    expect(find.textContaining('原版捷徑'), findsOneWidget);
    await _tap(tester, _confirm);
    expect(calls, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
