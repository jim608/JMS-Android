import 'package:jms/widgets/navigation_scaffold/components/cinema_navigation.dart';
import 'package:jms/widgets/navigation_scaffold/components/settings_user_icon.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/semantics.dart';
import 'package:auto_route/auto_route.dart';
import 'package:chopper/chopper.dart' show Response;
import 'package:http/http.dart' as http;
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as jellyfin;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/models/settings/home_settings_model.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/models/views_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/dashboard_mode_provider.dart';
import 'package:jms/providers/dashboard_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/music_dashboard_provider.dart';
import 'package:jms/providers/playlist_provider.dart';
import 'package:jms/providers/remote_control_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/syncplay_room_list_provider.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/views_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/dashboard/dashboard_screen.dart';
import 'package:jms/screens/dashboard/music_dashboard_screen.dart';
import 'package:jms/screens/home_screen.dart';
import 'package:jms/screens/shared/media/components/media_play_button.dart';
import 'package:jms/screens/shared/media/components/poster_image.dart';
import 'package:jms/screens/shared/media/poster_row.dart';
import 'package:jms/screens/shared/user_icon.dart';
import 'package:jms/screens/video_player/components/syncplay_dialog.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:jms/services/remote_control/remote_receiver.dart';
import 'package:jms/widgets/shared/remote_control_entry.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/string_extensions.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/widgets/navigation_scaffold/components/collapse_button.dart';
import 'package:jms/widgets/navigation_scaffold/components/adaptive_fab.dart';
import 'package:jms/widgets/navigation_scaffold/components/destination_model.dart';
import 'package:jms/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:jms/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:jms/widgets/navigation_scaffold/components/syncplay_navigation_button.dart';
import 'package:jms/widgets/navigation_scaffold/components/top_navigation_bar.dart';
import 'package:jms/widgets/navigation_scaffold/navigation_scaffold.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';
import 'package:jms/widgets/shared/syncplay_home_entry.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _account = AccountModel(
  name: 'Synthetic navigation fixture',
  id: '44444444444444444444444444444444',
  avatar: '',
  lastUsed: DateTime.utc(2026),
  credentials: CredentialsModel(
    url: 'https://fixture.example.invalid',
    token: 'synthetic-only',
    serverId: '55555555555555555555555555555555',
    deviceId: 'synthetic-device',
  ),
  policy: const jellyfin.UserPolicy(
    authenticationProviderId: 'fixture',
    passwordResetProviderId: 'fixture',
    syncPlayAccess: jellyfin.SyncPlayUserAccessType.joingroups,
  ),
);

class _User extends User {
  _User(this.signedIn);
  final bool signedIn;
  @override
  AccountModel? build() => signedIn ? _account : null;
  @override
  Future<Response<AccountModel>?> updateInformation() async => null;
}

class _HomeEditorUser extends _User {
  _HomeEditorUser() : super(true);

  @override
  AccountModel build() => _account.copyWith(userSettings: UserSettings());

  @override
  Future<Response<dynamic>> updateCustomConfig(UserSettings settings) async =>
      Response(http.Response('', 200), null);
}

class _Views extends ViewsNotifier {
  _Views(super.ref);

  static const longSeries = 'A long series title that wraps onto another line';

  void loadCovers() {
    final views = [
      for (final (type, kind) in [
        (jellyfin.CollectionType.music, jellyfin.BaseItemKind.musicalbum),
        (jellyfin.CollectionType.books, jellyfin.BaseItemKind.book),
      ])
        ViewModel.fromBodyDto(
          jellyfin.BaseItemDto(id: type.name, name: type.name, collectionType: type),
          ref,
        ).copyWith(recentlyAdded: [
          for (var i = 0; i < 16; i++)
            ItemBaseModel.fromBaseDto(
              jellyfin.BaseItemDto(id: '${type.name}-$i', name: 'Cover $i', type: kind),
              null,
            ),
        ]),
    ];
    state = ViewsModel(views: views, dashboardViews: views);
  }

  void loadRecentVideos() {
    final views = [
      for (final type in [jellyfin.CollectionType.tvshows, jellyfin.CollectionType.movies])
        ViewModel.fromBodyDto(
          jellyfin.BaseItemDto(id: type.name, name: type.name, collectionType: type),
          ref,
        ).copyWith(recentlyAdded: [
          for (var i = 0; i < 8; i++)
            if (type == jellyfin.CollectionType.tvshows)
              EpisodeModel.fromBaseDto(
                jellyfin.BaseItemDto(
                  id: 'tvshows-$i',
                  seriesName: i == 0 ? longSeries : 'Series $i',
                  name: 'Episode $i',
                  parentIndexNumber: 1,
                  indexNumber: i + 1,
                ),
                null,
              )
            else
              MovieModel.fromBaseDto(jellyfin.BaseItemDto(id: 'movies-$i', name: 'Movie $i'), null),
        ]),
    ];
    state = ViewsModel(views: views, dashboardViews: views);
  }

  @override
  Future<ViewsModel?> fetchViews() async => state;
}

class _Dashboard extends DashboardNotifier {
  _Dashboard(super.ref);

  void loadMovies() {
    final films = List.generate(5, (i) => MovieModel.fromBaseDto(
      jellyfin.BaseItemDto(id: '$i', name: 'Film $i', userData: const jellyfin.UserItemDataDto(playedPercentage: 38)),
      null,
    ));
    state = state.copyWith(resumeVideo: films, nextUp: films, loadedSections: DashboardSorting.values.toSet());
  }
  @override
  Future<void> fetchNextUpAndResume() async {}

  @override
  Future<void> refreshDashboard() async {}
}

class _Music extends MusicDashboardNotifier {
  _Music(super.ref);
  @override
  Future<void> fetchMusicHome({bool silent = false}) async {}
}

class _Playlist extends PlaylistNotifier {
  _Playlist(super.ref);
  @override
  Future<void> setItems(List<ItemBaseModel> items) async {}
}

class _Client extends ClientSettingsNotifier {
  _Client(super.ref, bool expanded, bool television) {
    applyRestoredSettings(state.copyWith(
      expandSideBar: expanded,
      useTVExpandedLayout: television,
      backgroundImage: BackgroundType.disabled,
      enableBlurEffects: false,
    ));
  }
  @override
  void update(Function(ClientSettingsModel current) value) =>
      applyRestoredSettings(value(state));
}

class _Room extends SyncPlayNotifier {
  _Room(super.ref, this.signedIn);
  final bool signedIn;
  int permissionReads = 0;
  int joins = 0, cancels = 0;
  int? ticket;
  Completer<void>? cancelGate;
  @override
  Future<void> refreshPermission() async {
    permissionReads++;
  }

  @override
  bool get permissionKnown => true;
  @override
  bool get canJoinFromHome => signedIn;
  @override
  int? beginHomeJoin(String code) {
    ticket = ++joins;
    state = const SyncPlayViewState(busy: true, preparingPlayback: true);
    return ticket;
  }

  @override
  Future<void> cancelHomeJoin(int expected) async {
    if (ticket != expected) return;
    cancels++;
    ticket = null;
    await cancelGate?.future;
    state = const SyncPlayViewState();
  }

  void lateReady(int expected) {
    state = SyncPlayViewState(
      readyHomeJoin: expected,
      room: SyncPlayControllerState(
        status: SyncPlayStatus.joined,
        group: SyncPlayGroup(
          groupId: '11111111111111111111111111111111',
          groupName: 'JMS-123456',
          participants: const ['Fixture'],
          lastUpdatedAt: DateTime.utc(2026),
        ),
      ),
    );
  }
}

class _HomeRemote extends RemoteControlNotifier {
  _HomeRemote(super.ref);
  @override
  Future<void> startController() async {}
  @override
  Future<void> stopController() async {}
  @override
  Future<void> setReceiving(bool value) async {
    state = state.copyWith(
      receivingEnabled: value,
      receiverStatus: value ? RemoteReceiverState.enabled : RemoteReceiverState.disabled,
      deviceCode: value ? '810473' : null,
    );
  }
}

void main() {
  // The browser key map has no gamepad buttons. Exercise the equivalent
  // keyboard activation and return events there, including held keys.
  const activate = kIsWeb ? LogicalKeyboardKey.enter : LogicalKeyboardKey.gameButtonA;
  const back = kIsWeb ? LogicalKeyboardKey.escape : LogicalKeyboardKey.gameButtonB;
  const keyPlatform = kIsWeb ? 'web' : 'android';

  Future<ProviderContainer> dashboard(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
    bool expanded = false,
    bool music = false,
    bool rtl = false,
    bool phone = false,
    bool television = false,
    bool controller = false,
    FocusNode? contentFocus,
    bool signedIn = true,
    bool editing = false,
    bool? classic,
    bool withSearch = false,
    bool deck = false,
    bool remote = false,
    bool tablet = false,
    bool browser = false,
    TargetPlatform? platform,
    EdgeInsets? safeArea,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('window_manager'),
        (call) async => call.method.startsWith('is') ? false : null);
    addTearDown(() => messenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'), null));
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
      if (classic != null) classicInterfaceProvider.overrideWithValue(classic),
      userProvider.overrideWith(() => editing ? _HomeEditorUser() : _User(signedIn)),
      jellyfinWebSocketProvider.overrideWith((_) => const Stream.empty()),
      viewsProvider.overrideWith((ref) => _Views(ref)),
      dashboardProvider.overrideWith((ref) => _Dashboard(ref)),
      musicDashboardProvider.overrideWith((ref) => _Music(ref)),
      musicDashboardModeProvider.overrideWith((ref) => music),
      playlistProvider.overrideWith((ref) => _Playlist(ref)),
      clientSettingsProvider
          .overrideWith((ref) => _Client(ref, expanded, television)),
      offlineStateProvider.overrideWithValue(false),
      if (remote) remoteControlProvider.overrideWith(_HomeRemote.new),
      hasNewUpdateProvider.overrideWithValue(false),
      syncPlayProvider.overrideWith((ref) => _Room(ref, signedIn)),
      syncPlayRoomListProvider.overrideWith((ref) async => const []),
      jellyApiProvider.overrideWith(
          () => throw StateError('No HTTP in navigation fixture')),
      videoPlayerProvider.overrideWith((ref) =>
          throw StateError('Home navigation must not initialize a player')),
    ]);
    final controllers = {
      for (final tab in HomeTabs.values) tab: ScrollController()
    };
    List<DestinationModel> destinations(BuildContext context) => [
      for (final tab in HomeTabs.values)
        DestinationModel(
          label: tab.name,
          route: switch(tab){
            HomeTabs.dashboard=>const DashboardRoute(),
            HomeTabs.favorites=>const FavouritesRoute(),
            HomeTabs.library=>const LibraryRoute(),
            HomeTabs.seerr=>const SeerrRoute(),
            HomeTabs.sync=>const SyncedRoute(),
          },
          icon: Icon(tab.icon),
          selectedIcon: Icon(tab.selectedIcon),
          action: () {},
          floatingActionButton: withSearch && tab == HomeTabs.dashboard
              ? AdaptiveFab(
                  context: context,
                  title: 'Search',
                  onPressed: () => context.router.navigate(LibrarySearchRoute()),
                  child: const Icon(IconsaxPlusLinear.search_normal_1),
                )
              : null,
        ),
    ];
    final observer = ControllerFocusObserver(enabled: () => true);
    final router = RootStackRouter.build(routes: [
      NamedRouteDef(
        name: DashboardRoute.name,
        path: '/',
        builder: (context, data) => NavigationScaffold(
          currentRouteName: DashboardRoute.name,
          destinations: destinations(context),
            nestedChild: contentFocus == null
                ? const DashboardScreen()
                : Focus(focusNode: contentFocus, child: const DashboardScreen()),
        ),
      ),
      if (withSearch)
        NamedRouteDef(
          name: LibrarySearchRoute.name,
          path: '/search',
          builder: (_, _) => const Scaffold(body: Text('Search route fixture')),
        ),
      for (final name in [SettingsRoute.name, ClientSettingsRoute.name])
        NamedRouteDef(
          name: name,
          path: '/settings-$name',
          builder: (_, _) => const Scaffold(body: Text('Settings route fixture')),
        ),
    ]);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      router.dispose();
      container.dispose();
      for (final scroll in controllers.values) {
        scroll.dispose();
      }
    });
    final target = platform ?? (phone || tablet ? TargetPlatform.android : deck ? TargetPlatform.linux : TargetPlatform.windows);
    final insets = safeArea ?? EdgeInsets.only(top: phone ? 24 : 35);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router.config(navigatorObservers: () => [observer]),
        theme: platform == null ? null : ThemeData(platform: target),
        locale: locale,
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            padding: insets,
            viewPadding: insets,
          ),
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: AdaptiveLayout(
              data: AdaptiveLayoutModel(
              viewSize: television
                  ? ViewSize.television
                  : phone
                      ? ViewSize.phone
                      : size.width >= 1920 ? ViewSize.desktop : ViewSize.tablet,
                layoutMode: phone || deck || size.width < 960
                    ? LayoutMode.single
                    : LayoutMode.dual,
                inputDevice: controller
                    ? InputDevice.dPad
                    : phone || tablet
                        ? InputDevice.touch
                        : InputDevice.pointer,
                controllerMode: controller,
                platform: target,
                isDesktop: !phone && !tablet && !browser,
                posterDefaults: const PosterDefaults(size: 240, ratio: 0.55),
                controller: controllers,
                sideBarWidth: 0,
                topBarHeight: 0,
                statusBarHeight: 0,
              ),
              child: ControllerNavigation(
                onBack: () => router.maybePopTop(),
                child: deck ? ThemesData(light: Theme.of(context), dark: Theme.of(context), child: child!) : child!,
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(MusicDashboardScreen),
        music ? findsOneWidget : findsNothing);
    return container;
  }

  Finder entry() => find.byType(SyncPlayNavigationButton).hitTestable();

  FocusNode headerTab(WidgetTester tester) =>tester.widget<CinemaHeader>(find.byType(CinemaHeader)).homeFocus;

  group('remote home', () {
    for (final (label, size, classic, zh) in [
      ('phone', const Size(360, 740), false, true),
      ('phone', const Size(844, 390), false, false),
      ('tablet', const Size(820, 1180), false, false),
      ('desktop', const Size(1920, 1080), false, false),
      ('phone', const Size(390, 844), true, false),
      ('desktop', const Size(1280, 800), true, false),
    ]) {
      testWidgets('$label at ${size.width} with classic=$classic enables and disables receiving before playback',
          (tester) async {
        final phone = label == 'phone';
        final container = await dashboard(
          tester,
          size: size,
          phone: phone,
          tablet: label == 'tablet',
          remote: true,
          classic: classic,
          withSearch: true,
          locale: zh ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant') : const Locale('en'),
        );
        if (classic) {
          if (phone) {
            await tester.tap(find.byIcon(IconsaxPlusLinear.menu));
            await tester.pumpAndSettle();
          }
          final entry = find.byType(RemoteControlEntry).first;
          await tester.ensureVisible(entry);
          await tester.pumpAndSettle();
          await tester.tap(entry);
        } else {
          final more = zh ? '更多' : 'More';
          await tester.tap(phone ? find.text(more) : find.byTooltip(more));
          await tester.pumpAndSettle();
          final entry = find.text(zh ? '遠端遙控' : 'Remote control');
          await tester.ensureVisible(entry);
          await tester.pumpAndSettle();
          await tester.tap(entry);
        }
        await tester.pumpAndSettle();
        expect(find.byType(RemoteControlDialog), findsOneWidget);
        expect(container.read(playBackModel), isNull);
        final toggle = find.byType(SwitchListTile);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(container.read(remoteControlProvider).receivingEnabled, isTrue);
        expect(find.textContaining('810473'), findsOneWidget);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(container.read(remoteControlProvider).receivingEnabled, isFalse);
        expect(find.textContaining('810473'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
        kIsWeb
            ? 'compact web can enable receiving and return using arrows and Enter/Escape'
            : 'Steam Deck can enable receiving and return using the directional pad and A/B', (tester) async {
      final container = await dashboard(tester, size: const Size(853, 533), remote: true,
          controller: true, deck: true, classic: false, withSearch: true);
      Future<void> key(LogicalKeyboardKey value) async {
        await tester.sendKeyEvent(value, platform: keyPlatform);
        await tester.pumpAndSettle();
      }
      bool focused(Finder finder) {
        final element = finder.evaluate().single;
        final current = FocusManager.instance.primaryFocus?.context;
        var found = identical(current, element);
        current?.visitAncestorElements((ancestor) {
          if (identical(ancestor, element)) found = true;
          return !found;
        });
        return found;
      }
      headerTab(tester).requestFocus();
      await tester.pumpAndSettle();
      final more = find.widgetWithIcon(IconButton, Icons.more_horiz_rounded);
      for (var i = 0; i < 10 && !focused(more); i++) {
        await key(LogicalKeyboardKey.arrowRight);
      }
      expect(focused(more), isTrue);
      await key(activate);
      final remote = find.widgetWithText(ListTile, 'Remote control');
      for (var i = 0; i < 8 && !focused(remote); i++) {
        await key(LogicalKeyboardKey.arrowDown);
      }
      expect(focused(remote), isTrue);
      await key(activate);
      final toggle = find.byType(SwitchListTile);
      if (!focused(toggle)) await key(LogicalKeyboardKey.arrowDown);
      expect(focused(toggle), isTrue);
      await key(activate);
      expect(container.read(remoteControlProvider).receivingEnabled, isTrue);
      await key(back);
      expect(find.byType(RemoteControlDialog), findsNothing);
      expect(container.read(remoteControlProvider).receivingEnabled, isTrue);
      expect(focused(more), isTrue);
    });
  });

  for (final scale in [1.25, 2.0]) {
    testWidgets('short landscape phone keeps play above the dock at $scale text scale', (tester) async {
      final container = await dashboard(
        tester,
        size: const Size(568, 320),
        phone: true,
        classic: false,
        withSearch: true,
        textScale: scale,
      );
      (container.read(dashboardProvider.notifier) as _Dashboard).loadMovies();
      await tester.pumpAndSettle();
      final play = find.byType(MediaPlayButton).first;
      final dock = tester.getRect(find.byType(CinemaDock));
      final title = tester.getRect(find.text('Film 0').first);
      expect(title.top, greaterThanOrEqualTo(tester.getRect(find.byType(CinemaWordmark)).bottom));
      expect(title.height, greaterThan(0));
      expect(title.bottom, lessThanOrEqualTo(tester.getRect(play).top));
      expect(tester.getRect(play).bottom, lessThanOrEqualTo(dock.top));
      expect(play.hitTestable(), findsOneWidget);
      expect(find.byTooltip('Search').hitTestable(), findsOneWidget);
    });
  }

  testWidgets('home settings has an independent accessible target above the carousel', (tester) async {
    final container = await dashboard(tester, size: const Size(1920, 1080), classic: false, withSearch: true);
    (container.read(dashboardProvider.notifier) as _Dashboard).loadMovies();
    await tester.pumpAndSettle();

    final avatar = find.byType(SettingsUserIcon).hitTestable();
    expect(avatar, findsOneWidget);
    final button = tester.getSemantics(avatar);
    expect(button.rect.size, tester.getSize(avatar));
    expect(button.label, 'Settings');
    expect(button.flagsCollection.isButton, isTrue);
    expect(button.getSemanticsData().hasAction(SemanticsAction.longPress), isTrue);
    expect(button.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    button.owner!.performAction(button.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(find.text('Settings route fixture'), findsOneWidget);
  });

  for (final (size, deck) in [
    (const Size(2560, 1392), false),
    (const Size(1024, 768), false),
    (const Size(844, 390), false),
    (const Size(853, 533), true),
  ]) {
    testWidgets('cinema header stays above the interactive home banner at $size', (tester) async {
      final container = await dashboard(
        tester,
        size: size,
        classic: false,
        controller: deck,
        deck: deck,
        withSearch: true,
      );
      (container.read(dashboardProvider.notifier) as _Dashboard).loadMovies();
      await tester.pumpAndSettle();

      final header = find.byType(CinemaHeader);
      final search = find.byTooltip('Search');
      final play = find.byType(MediaPlayButton).first;
      final wordmark = find.byType(CinemaWordmark);
      final bounds = tester.getRect(header);
      double backdropOpacity() =>
          tester.widget<ColoredBox>(find.byKey(const Key('home-header-background'))).color.a;
      expect(backdropOpacity(), 0);
      expect(bounds.bottom, lessThanOrEqualTo(tester.getRect(play).top));
      expect(tester.getRect(wordmark).top, greaterThanOrEqualTo(35));
      expect(tester.getCenter(search).dy, closeTo(tester.getCenter(wordmark).dy, 1));
      expect(play.hitTestable(), findsOneWidget);
      expect(wordmark.hitTestable(), findsOneWidget);

      final feed = find.descendant(of: find.byType(DashboardScreen), matching: find.byType(CustomScrollView)).first;
      await tester.dragFrom(Offset(size.width / 2, size.height * .8), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(tester.widget<CustomScrollView>(feed).controller!.offset, greaterThan(0));
      expect(backdropOpacity(), 1);
      expect(tester.getRect(header), bounds);
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(find.text('Search route fixture'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.getRect(header), bounds);
      expect(search.hitTestable(), findsOneWidget);
      tester.widget<CustomScrollView>(feed).controller!.jumpTo(0);
      await tester.pumpAndSettle();
      expect(backdropOpacity(), 0);
    });
  }

  for (final (size, columns, browser, platform) in [
    for (final desktop in [TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux])
      for (final web in [false, true]) ...[
        (const Size(2560, 1392), 6, web, desktop),
        (const Size(1920, 1080), 5, web, desktop),
      ],
  ]) {
    testWidgets('desktop home keeps recent episodes and movies aligned with resume at $size, $platform, web=$browser', (tester) async {
      final container = await dashboard(tester, size: size, classic: false, withSearch: true, browser: browser, platform: platform);
      (container.read(dashboardProvider.notifier) as _Dashboard).loadMovies();
      (container.read(viewsProvider.notifier) as _Views).loadRecentVideos();
      await tester.pumpAndSettle();
      final feed = find.descendant(of: find.byType(DashboardScreen), matching: find.byType(CustomScrollView)).first;
      final scroll = tester.widget<CustomScrollView>(feed).controller!;
      final resume = tester.getRect(find.byType(PosterImage).first);
      expect(resume.width, lessThanOrEqualTo(400));
      expect(resume.top, lessThan(size.height * .5 + 95));
      expect(resume.size.aspectRatio, closeTo(16 / 9, .001));
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      Rect art(String id) => tester.getRect(
        find.descendant(of: find.byKey(Key(id)), matching: find.byType(PosterImage)),
      );
      for (final prefix in ['tvshows', 'movies']) {
        final first = art('$prefix-0');
        expect(first.left, closeTo(resume.left, .1), reason: prefix);
        expect(first.width, closeTo(resume.width, .1), reason: prefix);
        expect(first.height, closeTo(resume.height, .1), reason: prefix);
        final last = art('$prefix-${columns - 1}');
        expect(last.right, closeTo(size.width - resume.left, .1), reason: prefix);
      }
      final card = find.byKey(const Key('tvshows-0'));
      final title = tester.getRect(find.descendant(of: card, matching: find.text(_Views.longSeries)));
      final episode = tester.getRect(find.descendant(of: card, matching: find.text('Episode 0')));
      expect(title.top, greaterThan(art('tvshows-0').bottom));
      expect(title.height, greaterThan(28));
      expect(episode.top, greaterThanOrEqualTo(title.bottom));
      expect(episode.bottom, lessThan(tester.getRect(card).bottom));
      expect(tester.takeException(), isNull);
    });
  }

  for (final (platform, size, insets, scale) in [
    (TargetPlatform.iOS, const Size(393, 852), const EdgeInsets.only(top: 59, bottom: 34), 1.35),
    (TargetPlatform.iOS, const Size(852, 393), const EdgeInsets.fromLTRB(59, 0, 59, 21), 1.25),
    (TargetPlatform.iOS, const Size(844, 390), const EdgeInsets.fromLTRB(52, 0, 16, 21), 1.25),
    (TargetPlatform.iOS, const Size(820, 1180), const EdgeInsets.only(top: 24, bottom: 20), 1.5),
    (TargetPlatform.iOS, const Size(1366, 1024), const EdgeInsets.only(top: 24, bottom: 20), 1.0),
    (TargetPlatform.android, const Size(360, 800), const EdgeInsets.only(top: 32, bottom: 24), 2.0),
    (TargetPlatform.android, const Size(800, 360), const EdgeInsets.fromLTRB(28, 0, 0, 24), 1.25),
    (TargetPlatform.android, const Size(1280, 800), const EdgeInsets.only(top: 24, bottom: 24), 1.25),
  ]) {
    testWidgets('touch dashboard keeps controls and lower video rows accessible at $size on $platform', (tester) async {
      final phone = size.width < 600;
      final container = await dashboard(
        tester,
        size: size,
        classic: false,
        withSearch: true,
        phone: phone,
        tablet: !phone,
        platform: platform,
        safeArea: insets,
        textScale: scale,
        locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      );
      (container.read(dashboardProvider.notifier) as _Dashboard).loadMovies();
      (container.read(viewsProvider.notifier) as _Views).loadRecentVideos();
      await tester.pumpAndSettle();
      final play = find.byType(MediaPlayButton).first;
      expect(play.hitTestable(), findsOneWidget);
      final title = tester.getRect(find.text('Film 0').first);
      final button = tester.getRect(play);
      expect(title.height, greaterThan(0));
      expect(title.bottom, lessThanOrEqualTo(button.top));
      expect(button.bottom, lessThanOrEqualTo(size.height - insets.bottom));
      final search = find.byTooltip(phone ? '搜尋' : 'Search').hitTestable();
      expect(search, findsOneWidget);
      expect(tester.getRect(search).right, lessThanOrEqualTo(size.width - insets.right + .1));
      expect(tester.getRect(find.byType(CinemaWordmark)).left, greaterThanOrEqualTo(insets.left - .1));
      final feed = find.descendant(of: find.byType(DashboardScreen), matching: find.byType(CustomScrollView)).first;
      final scroll = tester.widget<CustomScrollView>(feed).controller!;
      for (var i = 0; i < 8 && find.byType(PosterImage).evaluate().isEmpty; i++) {
        scroll.jumpTo((scroll.offset + 140).clamp(0, scroll.position.maxScrollExtent));
        await tester.pumpAndSettle();
      }
      final resume = tester.getSize(find.byType(PosterImage).first);
      for (final section in ['tvshows', 'movies']) {
        final first = find.byKey(Key('$section-0'));
        for (var i = 0; i < 16 && first.evaluate().isEmpty; i++) {
          scroll.jumpTo((scroll.offset + 180).clamp(0, scroll.position.maxScrollExtent));
          await tester.pumpAndSettle();
        }
        expect(first, findsOneWidget);
        await Scrollable.ensureVisible(tester.element(first), alignment: .5);
        await tester.pumpAndSettle();
        final art = tester.getRect(find.descendant(of: first, matching: find.byType(PosterImage)));
        expect(art.width, closeTo(resume.width, .1), reason: section);
        expect(art.height, closeTo(resume.height, .1), reason: section);
        expect(art.left, greaterThanOrEqualTo(insets.left + 15.9));
        expect(art.right, lessThanOrEqualTo(size.width - insets.right + .1));
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in [const Size(1920, 1080), const Size(2560, 1392)]) {
    testWidgets('desktop music and book covers preserve shape and end at the inset on $size', (tester) async {
      final container = await dashboard(tester, size: size, classic: false);
      (container.read(dashboardProvider.notifier) as _Dashboard).loadMovies();
      (container.read(viewsProvider.notifier) as _Views).loadCovers();
      await tester.pumpAndSettle();
      final feed = find.descendant(of: find.byType(DashboardScreen), matching: find.byType(CustomScrollView)).first;
      final scroll = tester.widget<CustomScrollView>(feed).controller!;
      final inset = tester.getTopLeft(find.byType(PosterImage).first).dx;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();

      for (final (prefix, ratio) in [('music', 1.0), ('books', 2 / 3)]) {
        final visible = <Rect>[];
        for (var i = 0; i < 16; i++) {
          final image = find.descendant(of: find.byKey(Key('$prefix-$i')), matching: find.byType(PosterImage));
          if (image.evaluate().isEmpty) break;
          final rect = tester.getRect(image);
          if (rect.left >= size.width - inset) break;
          visible.add(rect);
        }
        expect(visible.length, greaterThan(5));
        expect(visible.first.left, closeTo(inset, .1), reason: prefix);
        expect(visible.last.right, closeTo(size.width - inset, .1), reason: prefix);
        expect(visible.first.size.aspectRatio, closeTo(ratio, .001), reason: prefix);
        expect(visible.first.height, lessThanOrEqualTo(320));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('loading recommendations does not steal focus from the Deck header', (tester) async {
    final container = await dashboard(tester, deck: true, controller: true);
    headerTab(tester).requestFocus();
    await tester.pumpAndSettle();
    (container.read(dashboardProvider.notifier) as _Dashboard).loadMovies();
    await tester.pumpAndSettle();
    expect(headerTab(tester).hasPrimaryFocus, isTrue);
  });

  testWidgets('Deck returns from the header to the same card and reveals the full feature on Up', (tester) async {
    final container = await dashboard(tester, deck: true, controller: true, withSearch: true);
    (container.read(dashboardProvider.notifier) as _Dashboard).loadMovies();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('jms-window-maximize')), findsNothing);
    FocusNode active() => FocusManager.instance.primaryFocus!;
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
    expect(active().context!.findAncestorWidgetOfExactType<MediaPlayButton>(), isNotNull);
    final page = tester.widget<CustomScrollView>(
      find.descendant(of: find.byType(DashboardScreen), matching: find.byType(CustomScrollView)).first,
    ).controller!;
    await press(LogicalKeyboardKey.arrowDown);
    final card = active();
    expect(card.context!.findAncestorWidgetOfExactType<PosterRow>(), isNotNull);
    expect(page.offset, greaterThan(0));
    await press(LogicalKeyboardKey.arrowLeft);
    expect(headerTab(tester).hasFocus, isTrue);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.escape);
    expect(active(), same(card));
    await press(LogicalKeyboardKey.arrowUp);
    expect(page.offset, 0);
    expect(active().context!.findAncestorWidgetOfExactType<MediaPlayButton>(), isNotNull);
  });

  for (final classic in [false, true]) {
    testWidgets('phone has one usable search entry with classic=$classic', (tester) async {
      await dashboard(tester, phone: true, size: const Size(390, 844), classic: classic, withSearch: true);
      final search = find.byTooltip('Search').hitTestable();
      expect(search, findsOneWidget);
      final center = tester.getCenter(search);
      expect(center.dy, classic ? greaterThan(420) : lessThan(160));
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(find.text('Search route fixture'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(search, findsOneWidget);
    });
  }

  for (final classic in [false, true]) {
    for (final phone in [false, true]) {
      testWidgets('selected destination uses the chosen style: classic=$classic, drawer=$phone', (tester) async {
        await dashboard(tester, classic: classic, expanded: true, phone: phone,
            size: phone ? const Size(390, 844) : const Size(1280, 800));
        if (phone || !classic) {
          await tester.tap(classic ? find.byIcon(IconsaxPlusLinear.menu):find.byType(CinemaWordmark));
          await tester.pumpAndSettle();
        }
        final active = find.byWidgetPredicate((widget) =>
            widget is NavigationButton && widget.selected && widget.label == HomeTabs.dashboard.name).hitTestable();
        expect(active, findsOneWidget);
        final scheme = Theme.of(tester.element(active)).colorScheme;
        final tile = tester.widget<AnimatedContainer>(
          find.descendant(of: active, matching: find.byType(AnimatedContainer)).first,
        );
        expect((tile.decoration! as BoxDecoration).color, classic ? scheme.primary : scheme.onSurface);
        final label = find.descendant(of: active, matching: find.text(HomeTabs.dashboard.name));
        expect(DefaultTextStyle.of(tester.element(label)).style.color,
            classic ? scheme.onPrimary : scheme.surface);
        final avatars = find.byType(UserIcon);
        expect(find.descendant(of: avatars, matching: find.byType(CachedNetworkImage)), findsNothing);
        expect(find.descendant(of: avatars, matching: find.text(_account.name.getInitials())), findsWidgets);
      });
    }
  }
  testWidgets('a narrow touch screen can reorder and hide home rows without losing the editor', (tester) async {
    final container = await dashboard(tester,
        phone: true, size: const Size(320, 640), classic: false, editing: true, textScale: 1.3);
    await tester.tap(find.text('Customize Home').hitTestable());
    await tester.pumpAndSettle();
    final live = find.byKey(const ValueKey(DashboardSorting.liveTV));
    final down = find.descendant(of: live, matching: find.byTooltip('Move down'));
    await tester.tap(down.hitTestable());
    await tester.pumpAndSettle();
    Map<DashboardSorting, bool> rows() => container.read(userProvider)!.userSettings!.dashboardSorting;
    expect(rows().keys.toList()[1], DashboardSorting.liveTV);
    final check = find.descendant(of: live, matching: find.byType(Checkbox));
    await tester.tap(check.hitTestable());
    await tester.pumpAndSettle();
    expect(rows()[DashboardSorting.liveTV], isFalse);
    expect(rows().keys.toList()[1], DashboardSorting.liveTV);
    await tester.tap(find.text('Done').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Customize Home'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow phone keeps each labeled tab below the scrollable content', (tester) async {
    await dashboard(tester, phone: true, size: const Size(320, 640), classic: false, withSearch: true);
    final viewport = tester.getRect(
      find.descendant(of: find.byType(DashboardScreen), matching: find.byType(CustomScrollView)).first,
    );
    for (final tab in ['dashboard','library','favorites','Watch together','More']) {
      final label = find.text(tab).hitTestable();
      expect(label, findsOneWidget);
      final button = find.ancestor(of: label, matching: find.byType(NavigationButton));
      expect(tester.getRect(button).top, greaterThanOrEqualTo(viewport.bottom));
      expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('handheld search opens from the header without covering the shelf', (tester) async {
    await dashboard(tester, size: const Size(853, 533), classic: false, controller: true, withSearch: true);
    final search = find.byTooltip('Search').hitTestable();
    expect(search, findsOneWidget);
    expect(tester.getRect(find.byType(CinemaHeader)).contains(tester.getCenter(search)), isTrue);
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(find.text('Search route fixture'), findsOneWidget);
  });

  Finder entryInk() =>
      find.descendant(of: entry(), matching: find.byType(InkWell)).first;

  for (final rtl in [false, true]) {
    testWidgets('TV top navigation opens one watch room and restores D-pad focus, rtl=$rtl', (tester) async {
      final contentFocus = FocusNode();
      addTearDown(contentFocus.dispose);
      await dashboard(tester,
          television: true,
          controller: true,
          rtl: rtl,
          size: const Size(1920, 1080),
          contentFocus: contentFocus);
      final bar = find.byType(TopNavigationBar);
      expect(find.descendant(of: bar, matching: find.byType(SyncPlayNavigationButton)).hitTestable(), findsOneWidget);
      expect(find.byType(SyncPlayHomeEntry).hitTestable(), findsOneWidget);
      contentFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(topBarNode.hasFocus, isTrue);
      final lastTab = find.descendant(of: bar, matching: find.text(HomeTabs.values.last.name));
      final tabCenter = tester.getCenter(lastTab);
      final tabFocus = topBarNode.traversalDescendants
          .singleWhere((node) => node.rect.contains(tabCenter));
      tabFocus.requestFocus();
      await tester.pump();
      final forward = rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight;
      final backward = rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft;
      await tester.sendKeyEvent(forward);
      await tester.pump();
      final opener = FocusManager.instance.primaryFocus!;
      expect(opener.context!.findAncestorWidgetOfExactType<SyncPlayNavigationButton>(), isNotNull);
      await tester.sendKeyEvent(backward);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(tabFocus));
      await tester.sendKeyEvent(forward);
      await tester.pump();
      await tester.sendKeyDownEvent(activate, platform: keyPlatform);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(activate, platform: keyPlatform);
      await tester.pump();
      expect(find.byType(SyncPlayDialog, skipOffstage: false), findsOneWidget);
      await tester.sendKeyUpEvent(activate, platform: keyPlatform);
      await tester.sendKeyEvent(back, platform: keyPlatform);
      await tester.pumpAndSettle();
      expect(find.byType(SyncPlayDialog), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(opener));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(contentFocus.hasPrimaryFocus, isTrue);
    }, variant: const TargetPlatformVariant({TargetPlatform.windows}));
  }

  void expectSideNavigationGeometry(WidgetTester tester) {
    expect(entry(), findsOneWidget);
    final action = tester.getRect(entryInk());
    final rail = tester.getRect(find.byKey(const Key('navigation_rail')));
    expect(action.left, greaterThanOrEqualTo(rail.left));
    expect(action.right, lessThanOrEqualTo(rail.right));
    expect(action.height, greaterThanOrEqualTo(48));
    for (final menu in find.byType(CollapseButton).evaluate()) {
      expect(
          action.overlaps(tester.getRect(find.byWidget(menu.widget))), isFalse);
    }
    expect(
        find.descendant(
            of: find.byType(DashboardScreen),
            matching: find.byType(SyncPlayNavigationButton)),
        findsNothing);
    expect(
        find.descendant(
            of: find.byType(DashboardScreen),
            matching: find.byType(SyncPlayHomeEntry)),
        findsNothing);
  }

  for (final size in [
    const Size(1280, 800),
    const Size(1024, 520),
    const Size(1920, 1080),
    const Size(853, 533),
    const Size(640, 400)
  ]) {
    for (final expanded in [false, true]) {
      testWidgets(
          'classic Dashboard side navigation ${size.width} expanded=$expanded remains clickable',
          (tester) async {
        final container =
            await dashboard(tester, size: size, expanded: expanded, classic:true);
        await tester.ensureVisible(find.byType(SyncPlayNavigationButton));
        await tester.pumpAndSettle();
        expectSideNavigationGeometry(tester);
        await tester.tap(entryInk());
        await tester.pumpAndSettle();
        expect(find.byType(SyncPlayDialog), findsOneWidget);
        expect(container.read(syncPlayProvider.notifier), isA<_Room>());
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(SyncPlayDialog), findsNothing);
      }, variant: const TargetPlatformVariant({TargetPlatform.windows}));
    }
  }


  for(final size in [const Size(640,400),const Size(853,533),const Size(1280,800),const Size(1920,1080)]){
    testWidgets('cinema header opens one room at ${size.width} and protects the search target',(tester)async{
      await dashboard(tester,size:size,withSearch:true,rtl:size.width==853,music:size.width==1280);
      final room=find.descendant(of:find.byType(CinemaHeader),matching:find.byType(SyncPlayHomeEntry));
      await tester.ensureVisible(room);
      await tester.pumpAndSettle();
      expect(room.hitTestable(),findsOneWidget);
      expect(tester.getRect(room).overlaps(tester.getRect(find.byTooltip('Search'))),isFalse);
      await tester.tap(room);
      await tester.pumpAndSettle();
      expect(find.byType(SyncPlayDialog),findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(SyncPlayDialog), findsNothing);
    });
  }

  testWidgets('phone dock opens a room directly and keeps service routes in More',(tester)async{
    await dashboard(tester,phone:true,size:const Size(390,844));
    await tester.tap(find.text('Watch together'));
    await tester.pumpAndSettle();
    expect(find.byType(SyncPlayDialog),findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('seerr').hitTestable(),findsOneWidget);
    expect(find.text('sync').hitTestable(),findsOneWidget);
    expect(find.text('Settings').hitTestable(),findsOneWidget);
  });
  testWidgets('music Dashboard and RTL share the actual side navigation action',
      (tester) async {
    await dashboard(tester, music: true, rtl: true, expanded: true,classic:true);
    expectSideNavigationGeometry(tester);
    await tester.tap(entryInk());
    await tester.pumpAndSettle();
    expect(find.byType(SyncPlayDialog), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets(
      'Tab Enter and held controller A open one dialog and B returns focus',
      (tester) async {
    await dashboard(tester, controller: true);
    headerTab(tester).requestFocus();
    await tester.pump();
    for (var index = 0; index < 12; index++) {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context?.findAncestorWidgetOfExactType<SyncPlayHomeEntry>() !=
          null) {
        break;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    final opener = FocusManager.instance.primaryFocus!;
    expect(
        opener.context!
            .findAncestorWidgetOfExactType<SyncPlayHomeEntry>(),
        isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(SyncPlayDialog), findsOneWidget);
    await tester.sendKeyEvent(back, platform: keyPlatform);
    await tester.pumpAndSettle();
    expect(find.byType(SyncPlayDialog), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(opener));
    await tester.sendKeyDownEvent(activate, platform: keyPlatform);
    await tester.pumpAndSettle();
    await tester.sendKeyRepeatEvent(activate, platform: keyPlatform);
    await tester.pump();
    expect(find.byType(SyncPlayDialog), findsOneWidget);
    await tester.sendKeyEvent(back, platform: keyPlatform);
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(activate, platform: keyPlatform);
    await tester.pumpAndSettle();
    expect(find.byType(SyncPlayDialog), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(opener));
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets(
      'phone home opens the shared navigation drawer before joining a room',
      (tester) async {
    await dashboard(tester,
        phone: true, size: const Size(390, 844), signedIn: false);
    expect(entry(), findsNothing);
    await tester.tap(find.byType(CinemaWordmark));
    await tester.pumpAndSettle();
    expect(entry(), findsOneWidget);
    await tester.tap(entryInk());
    await tester.pumpAndSettle();
    expect(find.byType(SyncPlayDialog), findsOneWidget);
    expect(find.text('Sign in to Jellyfin before entering a room code.'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets(
      'signed-in phone drawer cancels pending join and ignores late ready without a disposed ref',
      (tester) async {
    final container =
        await dashboard(tester, phone: true, size: const Size(390, 844));
    await tester.tap(find.byType(CinemaWordmark));
    await tester.pumpAndSettle();
    navBarNode.requestFocus();
    await tester.pump();
    for (var index = 0; index < 12; index++) {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context?.findAncestorWidgetOfExactType<SyncPlayNavigationButton>() !=
          null) {
        break;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    final opener = FocusManager.instance.primaryFocus!;
    expect(
        opener.context!
            .findAncestorWidgetOfExactType<SyncPlayNavigationButton>(),
        isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pump();
    await tester.ensureVisible(find.text('Join room'));
    await tester.tap(find.text('Join room'));
    await tester.pump();
    final room = container.read(syncPlayProvider.notifier) as _Room;
    final ticket = room.ticket!;
    room.cancelGate = Completer<void>();
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(room.cancels, 1);
    expect(room.ticket, isNull);
    room.lateReady(ticket);
    await tester.pump();
    expect(container.read(videoPlayerProvider.exists), isFalse);
    room.cancelGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(SyncPlayDialog), findsNothing);
    room.lateReady(ticket);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerProvider.exists), isFalse);
    expect(entry(), findsOneWidget);
    expect(opener.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(SyncPlayDialog), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
