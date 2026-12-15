import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/localization_delegates.dart';
import 'package:jms/models/settings/home_settings_model.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/screens/settings/client_sections/client_settings_theme.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/widgets/settings_list_group.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';

void main() {
  testWidgets('interface setting honors older preferences and stays available for every banner mode', (tester) async {
    SharedPreferences.setMockInitialValues({
      'homeSettings': '{"useClassicBannerStyle":true,"homeBanner":"hide","nextUp":"combined"}',
    });
    final prefs = await SharedPreferences.getInstance();
    final storage = SharedHelper(sharedPreferences: prefs);
    final legacy = storage.homeSettings;
    expect(HomeSettingsModel.fromJson({}).useClassicBannerStyle, isFalse);
    expect(legacy.useClassicBannerStyle, isTrue);
    expect(legacy.nextUp, HomeNextUp.combined);
    final container = ProviderContainer(
      overrides: [sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: prefs))],
    );
    addTearDown(container.dispose);
    final notifier = container.read(homeSettingsProvider.notifier);
    notifier.update((_) => legacy);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: FladderLocalizations.localizationsDelegates,
          home: AdaptiveLayout(
            data: const AdaptiveLayoutModel(
              viewSize: ViewSize.desktop,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.pointer,
              platform: TargetPlatform.windows,
              isDesktop: true,
              posterDefaults: PosterDefaults(size: 100, ratio: 0.7),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: Scaffold(
              body: Consumer(builder: (context, ref, _) => ListView(children: buildClientSettingsTheme(context, ref))),
            ),
          ),
        ),
      ),
    );
    final toggle = find.widgetWithText(SettingsListTileCheckbox, 'Use classic interface');
    final group = find.ancestor(of: toggle, matching: find.byType(SettingsListChild));
    final rowSurface = find.descendant(of: group, matching: find.byType(Material)).first;
    Radius rowTop() => tester.widget<Material>(rowSurface).borderRadius!.resolve(TextDirection.ltr).topLeft;
    expect(tester.widget<SettingsListTileCheckbox>(toggle).value, isTrue);
    expect(rowTop(), const Radius.circular(6));
    await tester.tapAt(tester.getCenter(toggle));
    await tester.pumpAndSettle();
    await prefs.reload();
    expect(storage.homeSettings.toJson(), legacy.copyWith(useClassicBannerStyle: false).toJson());
    expect(rowTop(), const Radius.circular(16));

    for (final banner in HomeBanner.values) {
      notifier.update((settings) => settings.copyWith(homeBanner: banner));
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget);
    }
    expect(tester.widget<SettingsListTileCheckbox>(toggle).value, isFalse);
    await tester.tapAt(tester.getCenter(toggle));
    await tester.pumpAndSettle();
    await prefs.reload();
    expect(storage.homeSettings.toJson(), legacy.copyWith(homeBanner: HomeBanner.values.last).toJson());
    expect(rowTop(), const Radius.circular(6));
  });
}
