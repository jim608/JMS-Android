import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show UserPolicy;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/connectivity_provider.dart' as network;
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/sync/smart_download_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/settings/client_sections/client_settings_download.dart';
import 'package:jms/screens/settings/client_sections/client_settings_theme.dart';
import 'package:jms/screens/settings/client_sections/client_settings_visual.dart';
import 'package:jms/screens/settings/player_settings_page.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/widgets/settings_list_group.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads(this.savePath) : super(SyncSettingsModel());

  @override
  final String? savePath;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

enum _Page { theme, visual, download, player }

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _Page page, {
  InputDevice device = InputDevice.touch,
  String? folder,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: prefs)),
      syncProvider.overrideWith((ref) => _Downloads(folder)),
      network.connectivityStatusProvider.overrideWithValue(network.ConnectionState.offline),
      userProvider.overrideWithValue(
        AccountModel(
          id: 'viewer',
          name: 'Viewer',
          avatar: '',
          lastUsed: DateTime.utc(2026),
          credentials: CredentialsModel(serverId: 'test'),
          policy: const UserPolicy(
            authenticationProviderId: 'fixture',
            passwordResetProviderId: 'fixture',
            enableContentDownloading: true,
          ),
          userSettings: UserSettings(),
        ),
      ),
    ],
  );
  final days = TextEditingController(), size = TextEditingController();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    days.dispose();
    size.dispose();
    container.dispose();
  });
  final body = page == _Page.player
      ? const PlayerSettingsPage()
      : Consumer(
          builder: (context, ref, _) {
            final section = switch (page) {
              _Page.theme => buildClientSettingsTheme(context, ref),
              _Page.visual => buildClientSettingsVisual(context, ref, days, size),
              _Page.download => buildClientSettingsDownload(context, ref),
              _Page.player => throw StateError('Separate player page'),
            };
            // Exercise the production controls without starting the unrelated disk storage scan.
            return Scaffold(
              body: ListView(
                children: [
                  for (final row in section.whereType<SettingsListChild>())
                    if (row.child case SettingsListTile(trailing: Switch()) || SettingsListTileCheckbox()) row,
                ],
              ),
            );
          },
        );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        home: AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: ViewSize.tablet,
            layoutMode: LayoutMode.single,
            inputDevice: device,
            controllerMode: device == InputDevice.dPad,
            platform: TargetPlatform.android,
            isDesktop: false,
            posterDefaults: const PosterDefaults(size: 100, ratio: 0.7),
            controller: const {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: ControllerNavigation(onBack: () {}, child: body),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Finder _row(String label) => find.widgetWithText(SettingsListTile, label);
Finder _toggle(String label) => find.descendant(of: _row(label), matching: find.byType(Switch));

Future<void> _press(WidgetTester tester, Finder child) async {
  await Scrollable.ensureVisible(tester.element(child), alignment: .5);
  await tester.pumpAndSettle();
  // SettingsListTile places its single interactive row over both label and trailing control.
  await tester.tapAt(tester.getCenter(child));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('tapping theme text and switch changes the same preference once per input', (tester) async {
    final scope = await _mount(tester, _Page.theme);
    const label = 'Amoled black';
    final changes = <bool>[];
    scope.listen(clientSettingsProvider.select((s) => s.amoledBlack), (_, value) => changes.add(value));
    final before = scope.read(clientSettingsProvider).amoledBlack;
    final toggle = _toggle(label);
    await _press(tester, find.text(label));
    expect(changes, [!before]);
    expect(tester.widget<Switch>(toggle).value, !before);
    await _press(tester, toggle);
    expect(changes, [!before, before]);
    tester.widget<Switch>(toggle).onChanged!(!before);
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pumpAndSettle();
    expect(changes, [!before, before, !before]);
    await scope.read(sharedPreferencesProvider).reload();
    expect(scope.read(sharedUtilityProvider).clientSettings.amoledBlack, !before);
  });

  testWidgets('D-pad select toggles only one visual setting per focused row', (tester) async {
    final scope = await _mount(tester, _Page.visual, device: InputDevice.dPad);
    final before = scope.read(clientSettingsProvider);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final first = scope.read(clientSettingsProvider);
    expect(first.blurPlaceHolders, !before.blurPlaceHolders);
    expect(first.enableBlurEffects, before.enableBlurEffects);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final second = scope.read(clientSettingsProvider);
    expect(second.blurPlaceHolders, first.blurPlaceHolders);
    expect(second.enableBlurEffects, !first.enableBlurEffects);
  });

  if (!kIsWeb) {
    testWidgets('smart downloads with no folder disable both the row and switch', (tester) async {
      final scope = await _mount(tester, _Page.download);
      const label = 'Smart downloads';
      expect(tester.widget<SettingsListTile>(_row(label)).onTap, isNull);
      expect(tester.widget<Switch>(_toggle(label)).onChanged, isNull);
      await _press(tester, find.text(label));
      await _press(tester, _toggle(label));
      expect(scope.read(smartDownloadProvider.notifier).revision, 0);
      expect(scope.read(smartDownloadProvider).enabled, isFalse);
      final wifi = scope.read(clientSettingsProvider).requireWifi;
      await _press(tester, _toggle('Require Wi-Fi'));
      expect(scope.read(clientSettingsProvider).requireWifi, !wifi);
    });

    testWidgets('enabled smart downloads change once and disabling clears cleanup', (tester) async {
      final scope = await _mount(tester, _Page.download, folder: 'test-downloads');
      final smart = scope.read(smartDownloadProvider.notifier);
      await _press(tester, find.text('Smart downloads'));
      expect(smart.revision, 1);
      await _press(tester, _toggle('Remove watched smart downloads'));
      expect(smart.revision, 2);
      expect(scope.read(smartDownloadProvider).cleanup, isTrue);
      await _press(tester, _toggle('Smart downloads'));
      expect(smart.revision, 3);
      expect(scope.read(smartDownloadProvider).cleanup, isFalse);
      expect(find.text('Remove watched smart downloads'), findsNothing);
    });
  }

  testWidgets('player gesture switch persists without changing the other gesture', (tester) async {
    final scope = await _mount(tester, _Page.player);
    final before = scope.read(videoPlayerSettingsProvider);
    const label = 'Enable speed boost';
    final scroll = find.descendant(of: find.byType(PlayerSettingsPage), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(_row(label), 260, scrollable: scroll);
    await _press(tester, _toggle(label));
    final settings = scope.read(videoPlayerSettingsProvider);
    expect(settings.enableSpeedBoost, !before.enableSpeedBoost);
    expect(settings.enableDoubleTapSeek, before.enableDoubleTapSeek);
    await scope.read(sharedPreferencesProvider).reload();
    expect(scope.read(sharedUtilityProvider).videoPlayerSettings.enableSpeedBoost, !before.enableSpeedBoost);
    await _press(tester, find.text(label));
    expect(scope.read(videoPlayerSettingsProvider).enableSpeedBoost, before.enableSpeedBoost);
  });
}
