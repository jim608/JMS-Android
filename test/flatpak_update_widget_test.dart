import 'dart:async';

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/localization_delegates.dart';
import 'package:fladder/providers/update_provider.dart';
import 'package:fladder/screens/settings/widgets/settings_update_information.dart';
import 'package:fladder/services/flatpak_update_portal.dart';
import 'package:fladder/util/flatpak_update_capability.dart';
import 'package:fladder/util/flatpak_update_controller.dart';
import 'package:fladder/util/linux_update_bridge_io.dart';
import 'package:fladder/util/update_checker.dart';
import 'package:fladder/util/update_controller.dart';

class _Portal implements FlatpakUpdatePortal {
  _Portal({this.sendSnapshot = true, this.hasUpdate = true});
  final bool sendSnapshot;
  final bool hasUpdate;
  final updateEvents =
      StreamController<FlatpakPortalUpdate>.broadcast(sync: true);
  final progressEvents =
      StreamController<FlatpakPortalProgress>.broadcast(sync: true);
  int requests = 0;
  @override
  Stream<FlatpakPortalUpdate> get updates => updateEvents.stream;
  @override
  Stream<FlatpakPortalProgress> get progress => progressEvents.stream;
  @override
  Future<void> open() async {
    if (sendSnapshot) {
      updateEvents.add(FlatpakPortalUpdate(
          runningCommit: 'a' * 64,
          localCommit: 'a' * 64,
          remoteCommit: (hasUpdate ? 'b' : 'a') * 64));
    }
  }

  @override
  Future<void> requestUpdate({String parentWindow = ''}) async => requests++;
  @override
  Future<void> close() async {}
}

Future<void> _mount(WidgetTester tester, FlatpakUpdateController portal,
    {Locale locale = const Locale('en'),
    FlatpakBranch? branch,
    Future<bool> Function(Uri)? openExternalLink}) async {
  final native = UpdateController(
      checker: UpdateChecker(), bridge: FlatpakUpdateBridge(branch: branch));
  await native.initialize();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      updateProvider.overrideWith((ref) => native),
      flatpakUpdateProvider.overrideWith((ref) => portal),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: FladderLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(visualDensity: VisualDensity.compact),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SettingsUpdateInformation(
              openExternalLink: openExternalLink ?? (_) async => true),
        ),
      ),
    ),
  ));
}

void main() {
  for (final (running, target, locale, confirm) in [
    (
      FlatpakBranch.stable,
      FlatpakBranch.beta,
      const Locale('en'),
      'Open the Beta installer?',
    ),
    (
      FlatpakBranch.beta,
      FlatpakBranch.stable,
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      '開啟正式版安裝程式？',
    ),
    (null, FlatpakBranch.beta, const Locale('zh'), '打开预发布版安装程序？'),
  ]) {
    testWidgets('explicit host setup from $running to $target in $locale', (
      tester,
    ) async {
      final portal = _Portal();
      final controller = FlatpakUpdateController(portalFactory: () => portal);
      final opened = <Uri>[];
      await _mount(
        tester,
        controller,
        locale: locale,
        branch: running,
        openExternalLink: (uri) async {
          opened.add(uri);
          return true;
        },
      );
      final button = find.byKey(ValueKey('flatpak-branch-${target.name}'));
      expect(
          find.text(switch (running) {
            FlatpakBranch.stable => 'Switch to Beta…',
            FlatpakBranch.beta => '切換至正式版…',
            null => '切换至预发布版…',
          }),
          findsOneWidget);
      final status = find.byKey(const ValueKey('flatpak-running-branch'));
      final before = tester.widget<Text>(status).data;
      if (running == null) {
        expect(before, '无法识别运行中的 Flatpak 分支。');
        expect(
          find.byKey(const ValueKey('flatpak-branch-stable')),
          findsOneWidget,
        );
      } else {
        expect(
            before,
            running == FlatpakBranch.stable
                ? 'Running branch · Stable'
                : '執行中分支 · 預發行版');
        if (running == FlatpakBranch.stable) {
          expect(find.textContaining('Older test bundles'), findsOneWidget);
        }
        expect(
          find.byKey(ValueKey('flatpak-branch-${running.name}')),
          findsNothing,
        );
      }
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text(confirm), findsOneWidget);
      expect(opened, isEmpty);
      await tester.tap(find.byKey(const ValueKey('flatpak-branch-cancel')));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('flatpak-branch-open')));
      await tester.pumpAndSettle();
      expect(opened, [target.installer]);
      expect(tester.widget<Text>(status).data, before);
      expect(find.byType(AlertDialog), findsNothing);
      expect(portal.requests, 0);
    });
  }

  testWidgets('failed installer launch retains both per-user command options', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add(call.arguments['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final controller = FlatpakUpdateController(portalFactory: _Portal.new);
    await _mount(
      tester,
      controller,
      branch: FlatpakBranch.stable,
      openExternalLink: (uri) async => false,
    );
    final button = find.byKey(const ValueKey('flatpak-branch-beta'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('flatpak-branch-open')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not open the installer'), findsOneWidget);
    expect(copied, isEmpty);
    for (final key in ['flatpak-copy-install', 'flatpak-copy-default']) {
      final copy = find.byKey(ValueKey(key));
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      await tester.tap(copy);
      await tester.pumpAndSettle();
    }
    expect(copied, [
      'flatpak install --user https://jim608.github.io/JMS-Linux/JMS-beta.flatpakref',
      'flatpak make-current --user com.jim608.jms beta',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'playback or a room starting during confirmation disables switching',
    (tester) async {
      final opened = <Uri>[];
      final controller = FlatpakUpdateController(portalFactory: _Portal.new);
      await _mount(
        tester,
        controller,
        branch: FlatpakBranch.beta,
        openExternalLink: (uri) async {
          opened.add(uri);
          return true;
        },
      );
      final button = find.byKey(const ValueKey('flatpak-branch-stable'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      final open = find.byKey(const ValueKey('flatpak-branch-open'));
      for (final playing in [true, false]) {
        controller.setActivity(playback: playing, syncPlay: !playing);
        await tester.pumpAndSettle();
        expect(tester.widget<TextButton>(open).onPressed, isNull);
        expect(tester.widget<TextButton>(button).onPressed, isNull);
        expect(opened, isEmpty);
      }
      controller.setActivity(playback: false, syncPlay: false);
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(open).onPressed, isNotNull);
    },
  );

  for (final (locale, status, link, hint) in [
    (
      const Locale('en'),
      'No update is available from your configured Flatpak source.',
      'View prereleases on GitHub',
      'For a manual install, download the file for your architecture whose name ends in -signed.flatpak.',
    ),
    (
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      '目前設定的 Flatpak 來源沒有更新。',
      '到 GitHub 查看預發行版',
      '手動安裝時，請下載符合裝置架構且檔名以 -signed.flatpak 結尾的檔案。',
    ),
    (
      const Locale('zh'),
      '当前设置的 Flatpak 源没有更新。',
      '到 GitHub 查看预发布版',
      '手动安装时，请下载符合设备架构且文件名以 -signed.flatpak 结尾的文件。',
    ),
  ]) {
    testWidgets('current source and manual prereleases stay separate in $locale',
        (tester) async {
      final portal = _Portal(hasUpdate: false);
      final controller = FlatpakUpdateController(portalFactory: () => portal);
      final opened = <Uri>[];
      await _mount(tester, controller, locale: locale,
          openExternalLink: (uri) async {
        opened.add(uri);
        return true;
      });
      await tester.tap(find.byKey(const ValueKey('flatpak-check-update')));
      await tester.pumpAndSettle();
      expect(find.text(status), findsOneWidget);
      expect(find.text(hint), findsOneWidget);
      expect(find.byKey(const ValueKey('flatpak-confirm-update')), findsNothing);
      await tester.ensureVisible(find.text(link));
      await tester.tap(find.text(link));
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('https://github.com/jim608/JMS-Linux/releases')]);
      expect(portal.requests, 0);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await portal.updateEvents.close();
      await portal.progressEvents.close();
    });
  }

  testWidgets(
      'portal update needs confirmation and never restarts active playback',
      (tester) async {
    final portal = _Portal();
    final controller = FlatpakUpdateController(portalFactory: () => portal);
    controller.setActivity(playback: true, syncPlay: true);
    await _mount(tester, controller);
    expect(portal.requests, 0);
    await tester.tap(find.byKey(const ValueKey('flatpak-check-update')));
    await tester.pumpAndSettle();
    final update = find.byKey(const ValueKey('flatpak-confirm-update'));
    expect(update, findsOneWidget);
    expect(portal.requests, 0);
    await tester.tap(update);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    final cancel =
        find.byKey(const ValueKey('flatpak-update-cancel-confirmation'));
    expect(tester.getSize(cancel).height, greaterThanOrEqualTo(48));
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(portal.requests, 0);
    await tester.tap(update);
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('flatpak-update-accept-confirmation')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(portal.requests, 1);
    expect(controller.canChangeBranch, isFalse);
    portal.progressEvents.add(
        const FlatpakPortalProgress(status: FlatpakPortalProgressStatus.done));
    await tester.pumpAndSettle();
    expect(controller.restartRequired, isTrue);
    expect(controller.restartDeferred, isTrue);
    expect(find.textContaining('after playback and the watch room have ended'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('update-primary-install')), findsNothing);
    expect(portal.requests, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await portal.updateEvents.close();
    await portal.progressEvents.close();
  });

  testWidgets(
      'quiet open monitor shows waiting without false manual instructions',
      (tester) async {
    final portal = _Portal(sendSnapshot: false);
    final controller = FlatpakUpdateController(
        portalFactory: () => portal, checkTimeout: const Duration(seconds: 1));
    await _mount(tester, controller);
    await tester.tap(find.byKey(const ValueKey('flatpak-check-update')));
    await tester.pump();
    expect(find.byKey(const ValueKey('flatpak-update-instructions')), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.byKey(const ValueKey('flatpak-update-remoteUnverified')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('flatpak-confirm-update')), findsNothing);
    expect(find.byKey(const ValueKey('flatpak-open-releases')), findsOneWidget);
    expect(find.byKey(const ValueKey('flatpak-phase-monitoring')), findsOneWidget);
    expect(find.text('Waiting for update information'), findsOneWidget);
    expect(find.textContaining('Flatpak has not reported a result yet'),
        findsOneWidget);
    expect(controller.canChangeBranch, isTrue);
    expect(find.byKey(const ValueKey('flatpak-update-instructions')), findsNothing);
    expect(find.textContaining('update source has not been confirmed'), findsNothing);
    expect(find.byKey(const ValueKey('flatpak-phase-current')), findsNothing);
    expect(controller.canRequestUpdate, isFalse);
    expect(portal.requests, 0);
    portal.updateEvents.add(FlatpakPortalUpdate(
        runningCommit: 'a' * 64,
        localCommit: 'a' * 64,
        remoteCommit: 'b' * 64));
    await tester.pump();
    expect(find.byKey(const ValueKey('flatpak-confirm-update')), findsOneWidget);
    expect(find.byKey(const ValueKey('flatpak-phase-monitoring')), findsNothing);
    expect(portal.requests, 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await portal.updateEvents.close();
    await portal.progressEvents.close();
  });
}
