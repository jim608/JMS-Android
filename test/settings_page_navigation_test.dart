import 'dart:ui' show Tristate;

import 'package:auto_route/auto_route.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' hide MediaSegmentType;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/connectivity_provider.dart' as network;
import 'package:jms/providers/cultures_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/update_notifications_provider.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/settings/about_settings_page.dart';
import 'package:jms/screens/settings/client_settings_page.dart';
import 'package:jms/screens/settings/player_settings_page.dart';
import 'package:jms/screens/settings/profile_settings_page.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/settings_scaffold.dart';
import 'package:jms/screens/shared/user_icon.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/simple_duration_picker.dart';
import 'package:jms/util/update_checker.dart';
import 'package:jms/util/update_controller.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Offline extends network.ConnectivityStatus {
  @override
  network.ConnectionState build() => network.ConnectionState.offline;
}

class _Cultures extends Cultures {
  @override
  List<CultureDto> build() => const [];
}

class _Downloads extends StateNotifier<SyncSettingsModel>
    implements SyncNotifier {
  _Downloads() : super(SyncSettingsModel());

  @override
  String? get savePath => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Viewer extends User {
  _Viewer(this.preferences);
  final UserSettings? preferences;
  @override
  AccountModel build() => AccountModel(
    name: '觀影者',
    id: 'viewer',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(
      url: 'https://fixture.example.invalid',
      token: '',
      serverId: 'server',
      deviceId: 'device',
    ),
    userSettings: preferences,
  );
}

Future<RootStackRouter> _mount(
  WidgetTester tester, {
  required bool phone,
  bool classic = false,
  double scale = 1,
  bool preferencesLoaded = true,
  bool allCategories = false,
  bool startAtHome = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = phone ? const Size(320, 700) : const Size(1280, 800);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
  final theme = JmsTheme.theme(
    JmsTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    locale: locale,
    useClassicInterface: classic,
  );
  final router = RootStackRouter.build(
    routes: [
      if (startAtHome)
        AutoRoute(
          page: PageInfo('TestHome', builder: (_) => const SizedBox.shrink()),
          path: '/',
        ),
      AutoRoute(
        page: SettingsRoute.page,
        path: startAtHome ? '/settings' : '/',
        children: [
          AutoRoute(page: SettingsSelectionRoute.page, path: '', initial: true),
          if (allCategories) AutoRoute(page: ClientSettingsRoute.page, path: 'client', maintainState: false),
          if (allCategories) AutoRoute(page: ProfileSettingsRoute.page, path: 'security', maintainState: false),
          AutoRoute(page: PlayerSettingsRoute.page, path: 'player', maintainState: !allCategories),
          if (allCategories) AutoRoute(page: AboutSettingsRoute.page, path: 'about'),
        ],
      ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    router.dispose();
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: prefs)),
        if (!allCategories) classicInterfaceProvider.overrideWithValue(classic),
        syncProvider.overrideWith((ref) => _Downloads()),
        culturesProvider.overrideWith(_Cultures.new),
        supportsNotificationsProvider.overrideWithValue(false),
        network.connectivityStatusProvider.overrideWith(_Offline.new),
        userProvider.overrideWith(() => _Viewer(preferencesLoaded ? UserSettings() : null)),
        updateProvider.overrideWith(
          (ref) => UpdateController(checker: UpdateChecker(), bridge: TestProfileUpdateBridge(), supported: false),
        ),
      ],
      child: MaterialApp.router(
        locale: locale,
        theme: theme,
        supportedLocales: const [locale],
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        routerConfig: router.config(),
        builder: (context, child) => AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: phone ? ViewSize.phone : ViewSize.desktop,
            layoutMode: phone ? LayoutMode.single : LayoutMode.dual,
            inputDevice: phone ? InputDevice.touch : InputDevice.pointer,
            platform: phone ? TargetPlatform.android : TargetPlatform.windows,
            isDesktop: !phone,
            posterDefaults: const PosterDefaults(size: 240, ratio: 0.55),
            controller: const {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('the focused time remains above a landscape software keyboard at ${scale}x', (tester) async {
      await _mount(tester, phone: true, scale: scale);
      final context = tester.element(find.byType(SettingsScaffold).first);
      final dialog = showSimpleDurationPicker(context: context, initialValue: const Duration(seconds: 30));
      await tester.pumpAndSettle();
      final fields = find.descendant(of: find.byType(SimpleDurationPicker), matching: find.byType(EditableText));
      await tester.ensureVisible(fields.last);
      await tester.enterText(fields.last, '75');
      tester.view.viewPadding = tester.view.padding = const FakeViewPadding(top: 56);
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      for (final (size, keyboard) in [(const Size(640, 360), 186.0), (const Size(568, 320), 176.0)]) {
        tester.view.physicalSize = size;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        final editor = tester.widget<EditableText>(fields.last);
        expect(editor.focusNode.hasFocus, isTrue);
        expect(editor.controller.text, '75');
        final bounds = tester.getRect(fields.last);
        expect(bounds.top, greaterThanOrEqualTo(56));
        expect(bounds.bottom, lessThanOrEqualTo(size.height - keyboard));
        expect(fields.last.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      expect(await dialog, isNull);
    });

    testWidgets('time picker keeps edits across keyboard and size changes at ${scale}x', (tester) async {
      await _mount(tester, phone: true, scale: scale);
      final context = tester.element(find.byType(SettingsScaffold).first);
      final strings = context.localized;
      Future<Duration?> open({bool never = true}) => showSimpleDurationPicker(
        context: context,
        initialValue: const Duration(seconds: 30),
        showNever: never,
      );
      final picked = open();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final fields = find.descendant(of: find.byType(SimpleDurationPicker), matching: find.byType(EditableText));
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.first, '12');
      await tester.enterText(fields.last, '75');
      tester.view.physicalSize = const Size(568, 320);
      tester.view.viewInsets = const FakeViewPadding(bottom: 142);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.widget<EditableText>(fields.first).controller.text, '12');
      expect(tester.widget<EditableText>(fields.last).controller.text, '75');
      expect(tester.widget<EditableText>(fields.last).focusNode.hasFocus, isTrue);
      final set = find.widgetWithText(FilledButton, strings.set);
      await tester.ensureVisible(set);
      await tester.pumpAndSettle();
      await tester.tap(set);
      await tester.pumpAndSettle();
      expect(await picked, const Duration(minutes: 13, seconds: 15));
      tester.view.viewInsets = FakeViewPadding.zero;
      tester.view.physicalSize = const Size(320, 568);
      final cancelled = open(never: false);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextButton, strings.never), findsNothing);
      final cancel = find.widgetWithText(TextButton, strings.cancel);
      await tester.ensureVisible(cancel);
      await tester.pumpAndSettle();
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(await cancelled, isNull);
      final disabled = open();
      await tester.pumpAndSettle();
      final never = find.widgetWithText(TextButton, strings.never);
      await tester.ensureVisible(never);
      await tester.pumpAndSettle();
      await tester.tap(never);
      await tester.pumpAndSettle();
      expect(await disabled, Duration.zero);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a single-pane detail hides the menu from taps, focus and assistive tools until back', (tester) async {
    await _mount(tester, phone: true, allCategories: true);
    final strings = tester.element(find.byType(SettingsScaffold).first).localized;
    final open = find.widgetWithText(SettingsListTile, strings.general);
    final player = find.widgetWithText(SettingsListTile, strings.settingsPlayerTitle);
    final focusTarget = find.descendant(of: player, matching: find.byType(InkWell)).first;
    final hit = tester.getRect(player).centerLeft + const Offset(7, 0);
    final accessiblePlayer = find.semantics.byLabel(RegExp('^${RegExp.escape(strings.settingsPlayerTitle)}'));
    expect(accessiblePlayer, findsAtLeast(1));
    await tester.tap(find.descendant(of: open, matching: find.byType(InkWell)).first);
    await tester.pumpAndSettle();
    expect(find.byType(ClientSettingsPage), findsOneWidget);
    expect(accessiblePlayer, findsNothing);
    final label = find.descendant(of: player, matching: find.text(strings.settingsPlayerTitle));
    expect(Focus.of(tester.element(label)).canRequestFocus, isFalse);
    final target = tester.renderObject(focusTarget);
    expect(tester.hitTestOnBinding(hit).path.any((entry) => entry.target == target), isFalse);
    expect(find.byType(ClientSettingsPage), findsOneWidget);
    expect(find.byType(PlayerSettingsPage), findsNothing);
    await tester.tap(find.descendant(of: find.byType(ClientSettingsPage), matching: find.byType(BackButton)));
    await tester.pumpAndSettle();
    expect(accessiblePlayer, findsAtLeast(1));
    expect(focusTarget.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final phone in [true, false]) {
    final layout = phone ? 'phone' : 'desktop';
    testWidgets('all settings categories open from the $layout menu', (
      tester,
    ) async {
      await _mount(tester, phone: phone, allCategories: true);
      final strings = tester
          .element(find.byType(SettingsScaffold).first)
          .localized;
      expect(find.text('觀影者'), findsOneWidget);
      final category = find.widgetWithText(SettingsListTile, strings.settingsPlayerTitle);
      expect(tester.getSize(category).height, greaterThanOrEqualTo(64));
      if (!phone) expect(find.byType(ClientSettingsPage), findsOneWidget);
      for (final (label, pageType) in [
        (strings.general, ClientSettingsPage),
        (strings.settingsProfileTitle, ProfileSettingsPage),
        (strings.settingsPlayerTitle, PlayerSettingsPage),
        (strings.about, AboutSettingsPage),
      ]) {
        final entry = find.widgetWithText(SettingsListTile, label).first;
        await tester.ensureVisible(entry);
        await tester.tap(
          find.descendant(of: entry, matching: find.byType(InkWell)).first,
        );
        await tester.pumpAndSettle();
        final page = find.byType(pageType);
        expect(page, findsOneWidget);
        expect(
          find.descendant(of: page, matching: find.text(label)).hitTestable(),
          findsWidgets,
        );
        if (phone) {
          await tester.tap(
            find.descendant(of: page, matching: find.byType(BackButton)),
          );
          await tester.pumpAndSettle();
          expect(entry.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('an explicit settings tab opens first and re-entering uses the desktop default', (tester) async {
    final router = await _mount(tester, phone: false, allCategories: true, startAtHome: true);

    router.push(const SettingsRoute(children: [ProfileSettingsRoute()]));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileSettingsPage), findsOneWidget);
    expect(find.byType(ClientSettingsPage), findsNothing);

    await router.maybePop();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScaffold), findsNothing);

    router.push(const ClientSettingsRoute());
    await tester.pumpAndSettle();
    expect(find.byType(ClientSettingsPage), findsOneWidget);
    expect(find.byType(ProfileSettingsPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching to classic and back saves the interface preference', (
    tester,
  ) async {
    await _mount(tester, phone: false, allCategories: true);
    final page = find.byType(ClientSettingsPage);
    final context = tester.element(page);
    final strings = context.localized;
    final storage = ProviderScope.containerOf(
      context,
    ).read(sharedUtilityProvider);
    final preference = find.widgetWithText(
      SettingsListTileCheckbox,
      strings.useClassicInterface,
    );
    final scrollable = find
        .descendant(of: page, matching: find.byType(Scrollable))
        .first;

    for (final classic in [true, false]) {
      await tester.scrollUntilVisible(preference, 300, scrollable: scrollable);
      final toggle = find.descendant(
        of: preference,
        matching: find.byType(Switch),
      );
      final action = find.descendant(of: preference, matching: find.byType(InkWell));
      await Scrollable.ensureVisible(tester.element(action), alignment: 0.5);
      await tester.tap(action.hitTestable());
      await tester.pumpAndSettle();
      expect(storage.homeSettings.useClassicBannerStyle, classic);
      expect(tester.widget<Switch>(toggle).value, classic);
      expect(
        find.byType(PinnedHeaderSliver),
        classic ? findsNothing : findsNWidgets(2),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('phone OP controls persist all three modes independently of ED', (tester) async {
    await _mount(tester, phone: true, allCategories: true);
    final context = tester.element(find.byType(SettingsScaffold));
    final strings = context.localized;
    final storage = ProviderScope.containerOf(context).read(sharedUtilityProvider);
    final entry = find.widgetWithText(SettingsListTile, strings.settingsPlayerTitle);
    await tester.tap(find.descendant(of: entry, matching: find.byType(InkWell)));
    await tester.pumpAndSettle();
    final scrollable = find.descendant(of: find.byType(PlayerSettingsPage), matching: find.byType(Scrollable)).first;
    final opening = find.widgetWithText(SettingsListTileEnum, strings.mediaSegmentIntro);
    await tester.scrollUntilVisible(opening, 240, scrollable: scrollable);
    await Scrollable.ensureVisible(tester.element(opening), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(find.text(strings.segmentMetadataHint), findsOneWidget);
    final ending = storage.videoPlayerSettings.segmentSkipSettings[MediaSegmentType.outro];
    for (final (label, mode) in [
      (strings.segmentActionOff, SegmentSkip.none),
      (strings.segmentActionAutoSkip, SegmentSkip.skipOnce),
      (strings.segmentActionPromptOnly, SegmentSkip.askToSkip),
    ]) {
      final arrow = find.descendant(of: opening, matching: find.byIcon(Icons.keyboard_arrow_down));
      await tester.tapAt(tester.getCenter(arrow));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).hitTestable().last);
      await tester.pumpAndSettle();
      expect(storage.videoPlayerSettings.segmentSkipSettings[MediaSegmentType.intro], mode);
      expect(storage.videoPlayerSettings.segmentSkipSettings[MediaSegmentType.outro], ending);
      expect(find.descendant(of: opening, matching: find.text(label)), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('phone double-tap seeking switch saves its value', (
    tester,
  ) async {
    await _mount(tester, phone: true, allCategories: true);
    final context = tester.element(find.byType(SettingsScaffold));
    final strings = context.localized;
    final storage = ProviderScope.containerOf(
      context,
    ).read(sharedUtilityProvider);
    final entry = find.widgetWithText(
      SettingsListTile,
      strings.settingsPlayerTitle,
    );
    await tester.tap(
      find.descendant(of: entry, matching: find.byType(InkWell)),
    );
    await tester.pumpAndSettle();

    final page = find.byType(PlayerSettingsPage);
    final scrollable = find
        .descendant(of: page, matching: find.byType(Scrollable))
        .first;
    final seekTile = find.widgetWithText(
      SettingsListTile,
      strings.enableDoubleTapSeekTitle,
    );
    await tester.scrollUntilVisible(seekTile, 300, scrollable: scrollable);
    final toggle = find.descendant(of: seekTile, matching: find.byType(Switch));
    final action = find.descendant(of: seekTile, matching: find.byType(InkWell));
    await Scrollable.ensureVisible(tester.element(action), alignment: 0.5);
    // A jump marks the scrollable dirty. Hit-test the new layout, including
    // when the preceding hints wrap onto additional lines on narrow phones.
    await tester.pumpAndSettle();
    final previous = storage.videoPlayerSettings.enableDoubleTapSeek;
    await tester.tap(action.hitTestable());
    await tester.pumpAndSettle();
    expect(storage.videoPlayerSettings.enableDoubleTapSeek, !previous);
    expect(tester.widget<Switch>(toggle).value, !previous);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings categories explain their contents and the selected pane names the category', (tester) async {
    await _mount(tester, phone: false);
    final strings = tester.element(find.byType(SettingsScaffold).first).localized;
    final selected = find.widgetWithText(SettingsListTile, strings.settingsPlayerTitle);
    final general = find.widgetWithText(SettingsListTile, strings.general).first;
    expect(find.descendant(of: selected, matching: find.byIcon(Icons.check_rounded)), findsOneWidget);
    expect(find.descendant(of: general, matching: find.byIcon(Icons.chevron_right)), findsOneWidget);
    expect(find.text(strings.settingsClientDesc), findsOneWidget);
    expect(find.text(strings.settingsPlayerDesc), findsOneWidget);
    expect(find.text(strings.settingsPlayerTitle), findsNWidgets(2));
    expect(find.byType(PinnedHeaderSliver), findsNWidgets(2));
    final panes = find.byType(SettingsScaffold);
    expect(tester.getSize(panes.first).width, lessThan(400));
    expect(tester.getTopRight(panes.first).dx, lessThan(tester.getTopLeft(panes.last).dx));
    final playerCategory = tester.semantics
        .simulatedAccessibilityTraversal()
        .where(
          (node) => node.label.contains(strings.settingsPlayerTitle) && node.label.contains(strings.settingsPlayerDesc),
        )
        .single;
    expect(playerCategory.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(playerCategory.flagsCollection.isSelected, Tristate.isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('classic settings keep their original category list and desktop header', (tester) async {
    await _mount(tester, phone: false, classic: true);
    final strings = tester.element(find.byType(SettingsScaffold).first).localized;
    final category = find.widgetWithText(SettingsListTile, strings.settingsPlayerTitle);
    expect(find.descendant(of: category, matching: find.byIcon(Icons.check_rounded)), findsNothing);
    expect(find.text(strings.settingsClientDesc), findsNothing);
    expect(find.text(strings.settingsPlayerTitle), findsOneWidget);
    expect(find.byType(PinnedHeaderSliver), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player settings open while the account preferences are unavailable', (tester) async {
    await _mount(tester, phone: false, preferencesLoaded: false);
    final strings = tester.element(find.byType(SettingsScaffold).first).localized;
    expect(find.text(strings.jmsPlaybackDiagnostics), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text on a small phone keeps the player title and back action after scrolling', (tester) async {
    await _mount(tester, phone: true, scale: 2);
    final avatar = find.byType(UserIcon).first;
    final initial = tester.renderObject<RenderParagraph>(find.descendant(of: avatar, matching: find.text('觀')));
    final ink = initial.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1)).single.toRect();
    final bounds = tester.getRect(avatar);
    expect(initial.localToGlobal(ink.bottomRight).dy, lessThanOrEqualTo(bounds.bottom));
    final strings = tester.element(find.byType(SettingsScaffold).first).localized;
    final entry = find.widgetWithText(SettingsListTile, strings.settingsPlayerTitle);
    await tester.ensureVisible(entry);
    final indicator = find.descendant(of: entry, matching: find.byIcon(Icons.chevron_right));
    expect(tester.getRect(entry).contains(tester.getCenter(indicator)), isTrue);
    await tester.tap(find.descendant(of: entry, matching: find.byType(InkWell)));
    await tester.pumpAndSettle();
    final page = find.byType(SettingsScaffold).last;
    final title = find.descendant(of: page, matching: find.text(strings.settingsPlayerTitle));
    final back = find.descendant(of: page, matching: find.byType(BackButton));
    final scroll = find.descendant(of: page, matching: find.byType(CustomScrollView));
    final start = tester.getTopLeft(title);
    await tester.drag(scroll, const Offset(0, -430));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(title), start);
    expect(back.hitTestable(), findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.descendant(of: entry, matching: find.byType(InkWell)).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
