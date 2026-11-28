import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:auto_route/auto_route.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fladder/localization_delegates.dart';
import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart'
    show offlineStateProvider;
import 'package:fladder/providers/seerr_link_provider.dart';
import 'package:fladder/providers/seerr_api_provider.dart';
import 'package:fladder/screens/seerr/widgets/seerr_request_popup.dart';
import 'package:fladder/seerr/seerr_models.dart';
import 'package:fladder/util/custom_cache_manager.dart';
import 'package:fladder/screens/seerr/seerr_records_screen.dart';
import 'package:fladder/screens/seerr/seerr_report_dialog.dart';
import 'package:fladder/screens/seerr/seerr_search_screen.dart';
import 'package:fladder/screens/seerr/seerr_details_screen.dart';
import 'package:fladder/screens/settings/widgets/seerr_connection_dialog.dart';
import 'package:fladder/screens/shared/fladder_notification_overlay.dart';
import 'package:fladder/screens/home_screen.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/util/focus_provider.dart';
import 'fixtures/seerr_test_scope.dart';
import 'package:fladder/models/seerr_credentials_model.dart';
import 'package:fladder/providers/user_provider.dart';

class _ArtworkCacheProbe extends Fake implements CacheManager {
  final calls = <Symbol>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation.memberName);
    return super.noSuchMethod(invocation);
  }
}

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;
  late SeerrFixture fixture;
  late ProviderContainer container;
  late _ArtworkCacheProbe artworkCache;
  final boundary = GlobalKey();
  final scroll = ScrollController();

  setUp(() async {
    // Assign before the first read so these artwork-free fixtures never open the disk cache.
    artworkCache = _ArtworkCacheProbe();
    CustomCacheManager.instance = artworkCache;
    fixture = SeerrFixture()
      ..requested = true
      ..reported = true;
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'), (call) async => null);
    container = ProviderContainer(overrides: [
      ...fixture.overrides(),
      offlineStateProvider.overrideWithValue(false),
      sharedPreferencesProvider.overrideWith((ref) => preferences)
    ]);
    await container
        .read(seerrLinkProvider.notifier)
        .ensure(username: 'fixture', password: 'TEST_ONLY');
    final font = FontLoader('JmsProofCjk')
      ..addFont(File('assets/subtitle_fonts/NotoSansCJKtc-Regular.otf')
          .readAsBytes()
          .then((bytes) => ByteData.sublistView(bytes)));
    await font.load();
    final fonts = jsonDecode(await rootBundle.loadString('FontManifest.json'))
        as List<dynamic>;
    for (final entry in fonts) {
      final loader = FontLoader(entry['family'] as String);
      for (final asset in entry['fonts'] as List<dynamic>) {
        loader.addFont(rootBundle.load(asset['asset'] as String));
      }
      await loader.load();
    }
  });
  tearDown(() {
    container.dispose();
    fixture.dispose();
    expect(artworkCache.calls, isEmpty,
        reason: 'These screens have no artwork to cache.');
  });

  Future<void> show(WidgetTester tester, Widget child,
      {bool dark = true,
      double scale = 1,
      Size size = const Size(432, 960)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scheme = ColorScheme.fromSeed(
        seedColor: Colors.teal,
        brightness: dark ? Brightness.dark : Brightness.light);
    final theme = FladderTheme.theme(scheme, DynamicSchemeVariant.tonalSpot);
    final router = RootStackRouter.build(routes: [
      NamedRouteDef(
          name: 'SeerrProof', path: '/', builder: (context, data) => child)
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router.config(),
          locale:
              const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
          localizationsDelegates: FladderLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: theme.copyWith(
              textTheme: theme.textTheme.apply(fontFamily: 'JmsProofCjk')),
          builder: (context, body) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: AdaptiveLayout(
                  data: AdaptiveLayoutModel(
                      viewSize:
                          size.width >= 600 ? ViewSize.desktop : ViewSize.phone,
                      layoutMode: LayoutMode.single,
                      inputDevice: size.width >= 600
                          ? InputDevice.pointer
                          : InputDevice.touch,
                      platform: size.width >= 600
                          ? TargetPlatform.windows
                          : TargetPlatform.android,
                      isDesktop: size.width >= 600,
                      posterDefaults:
                          const PosterDefaults(size: 160, ratio: 0.67),
                      controller: {
                        for (final tab in HomeTabs.values) tab: scroll
                      },
                      sideBarWidth: 0,
                      topBarHeight: 0,
                      statusBarHeight: 0),
                  child: RepaintBoundary(key: boundary, child: body!))),
        )));
    await tester.pumpAndSettle();
  }

  Future<void> capture(WidgetTester tester, String name,
      {String folder = 'm14/ui'}) async {
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('artifacts/checks/$folder/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets(
      'connection displays the effective saved source rather than build default',
      (tester) async {
    final account = container.read(userProvider)!;
    container.read(userProvider.notifier).userState = account.copyWith(
        seerrCredentials: SeerrCredentialsModel(
            serverUrl: 'https://saved-service.example.invalid',
            linkedServerId: account.credentials.serverId));
    await container.pump();
    await show(tester, const Scaffold(body: SeerrConnectionDialog()),
        size: const Size(1280, 720));
    expect(find.textContaining('https://saved-service.example.invalid'),
        findsOneWidget);
    expect(find.text('登出點片服務'), findsOneWidget);
    final verify = find.widgetWithText(FilledButton, '重新驗證');
    expect(verify, findsOneWidget, reason: container.read(seerrLinkProvider));
    expect(tester.widget<FilledButton>(verify).onPressed, isNull);
    await tester.enterText(find.byType(TextField).first, 'TEST_ONLY');
    await tester.pump();
    expect(tester.widget<FilledButton>(verify).onPressed, isNotNull);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump();
    expect(tester.widget<FilledButton>(verify).onPressed, isNull);
    await capture(tester, 'connection-desktop', folder: 'm26/ui');
  });

  testWidgets('refresh keeps known request titles and retries only missing titles', (tester) async {
    var includeSeries = false;
    var seriesAvailable = false;
    fixture.respond = (call) {
      switch (call.url.path) {
        case '/api/v1/user/1/requests':
          return fixture.json({
            'results': [
              fixture.request,
              if (includeSeries)
                {...fixture.request, 'id': 11, 'media': {...fixture.media, 'mediaType': 'tv'}},
            ],
            'pageInfo': {'pages': 1}
          });
        case '/api/v1/movie/42':
          return fixture.json({'id': 42, 'title': 'Fixture movie'});
        case '/api/v1/tv/42':
          return seriesAvailable
              ? fixture.json({'id': 42, 'name': 'Fixture series'})
              : fixture.json({}, status: 503);
      }
      return null;
    };
    int lookups(String kind) => fixture.calls.where((call) => call.url.path == '/api/v1/$kind/42').length;
    Future<void> refresh() async {
      await tester.tap(find.byIcon(Icons.refresh).first);
      await tester.pumpAndSettle();
    }

    await show(tester, const SeerrRecordsScreen());
    expect(find.text('Fixture movie'), findsOneWidget);
    final initialLookups = lookups('movie');
    expect(initialLookups, greaterThan(0));

    includeSeries = true;
    await refresh();
    expect(find.text('Fixture movie'), findsOneWidget);
    expect(lookups('movie'), initialLookups);
    expect(lookups('tv'), 1);

    seriesAvailable = true;
    await refresh();
    expect(find.text('Fixture series'), findsOneWidget);
    expect(lookups('tv'), 2);
    expect(lookups('movie'), initialLookups);
  });

  testWidgets('request titles follow the current language', (tester) async {
    final locale = ValueNotifier(const Locale('en'));
    addTearDown(locale.dispose);
    fixture.respond = (call) => call.url.path == '/api/v1/movie/42'
        ? fixture.json({'id': 42, 'title': 'Title ${call.url.queryParameters['language']}'})
        : null;
    await show(tester, ValueListenableBuilder<Locale>(
      valueListenable: locale,
      builder: (context, value, _) => Localizations.override(
          context: context, locale: value, child: const SeerrRecordsScreen()),
    ));
    expect(find.text('Title en'), findsOneWidget);
    locale.value = const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
    await tester.pumpAndSettle();
    expect(find.text('Title zh-Hant'), findsOneWidget);
    expect(find.text('Title en'), findsNothing);
  });

  testWidgets('record status uses real line breaks', (tester) async {
    await show(tester, const SeerrRecordsScreen(), size: const Size(1280, 720));
    expect(find.textContaining('已批准（不代表已可播放）'), findsOneWidget);
    expect(find.textContaining(r'\n'), findsNothing);
    await capture(tester, 'records-desktop', folder: 'm26/ui');
  });

  testWidgets('connection remains usable in short window with large text',
      (tester) async {
    await show(tester, const Scaffold(body: SeerrConnectionDialog()),
        size: const Size(640, 360), scale: 2, dark: false);
    expect(tester.takeException(), isNull);
    expect(find.text('關閉').hitTestable(), findsOneWidget);
    await capture(tester, 'connection-large-text', folder: 'm26/ui');
  });

  testWidgets(
      'connection dialog shows the current Jellyfin session without local login',
      (tester) async {
    await show(tester, const Scaffold(body: SeerrConnectionDialog()));
    expect(find.text('Jellyseerr'), findsOneWidget);
    expect(find.textContaining('帳號：測試使用者'), findsOneWidget);
    expect(find.textContaining('狀態：已連接'), findsOneWidget);
    expect(find.textContaining('Local'), findsNothing);
    expect(find.textContaining('Email'), findsNothing);
    expect(find.textContaining('API Key'), findsNothing);
    await tester.tap(find.byKey(const Key('seerr-advanced-settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('seerr-maintenance-api-key')), findsOneWidget);
  });

  testWidgets(
      'records wait for identity instead of sending unauthenticated requests',
      (tester) async {
    container.dispose();
    fixture.statusStatus = 403;
    fixture.store.values.clear();
    fixture.store.jars.clear();
    container = ProviderContainer(overrides: [
      ...fixture.overrides(),
      offlineStateProvider.overrideWithValue(false),
    ]);
    await container
        .read(seerrLinkProvider.notifier)
        .ensure(username: 'fixture', password: 'TEST_ONLY');
    fixture.calls.clear();
    await show(tester, const SeerrRecordsScreen());
    expect(fixture.calls, isEmpty);
    expect(find.text('1 / 1'), findsNothing);
    expect(find.text('複製連線診斷'), findsOneWidget);
    await capture(tester, 'records-connection-failed', folder: 'm15/ui');
  });

  testWidgets(
      'native records distinguish approved from playable and show issue history',
      (tester) async {
    await show(tester, const SeerrRecordsScreen());
    expect(find.textContaining('已批准（不代表已可播放）'), findsOneWidget);
    await capture(tester, 'records-dark');
    await tester.tap(find.text('我的回報'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未解決'), findsOneWidget);
    await capture(tester, 'issues-dark');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'native report form has preview and cancellation at enlarged text scale',
      (tester) async {
    fixture.reported = false;
    await show(
        tester,
        Builder(
            builder: (context) => Scaffold(
                body: Center(
                    child: FilledButton(
                        onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => const SeerrReportDialog(
                                tmdbId: 42,
                                position: Duration(minutes: 12, seconds: 34))),
                        child: const Text('開啟測試回報'))))),
        dark: false,
        scale: 1.2);
    await tester.tap(find.text('開啟測試回報'));
    await tester.pumpAndSettle();
    expect(find.text('預覽並送出'), findsOneWidget);
    expect(find.text('00:12:34'), findsOneWidget);
    await capture(tester, 'report-light-large-text');
    await tester.enterText(find.byType(TextField).last, '字幕動畫未顯示，這是本機合成測試。');
    await tester.tap(find.text('預覽並送出'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不代表已判定根因'), findsOneWidget);
    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();
    expect(
        fixture.calls.where((call) =>
            call.url.path == '/api/v1/issue' && call.method == 'POST'),
        isEmpty);
    await tester.tap(find.text('預覽並送出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認送出'));
    await tester.pumpAndSettle();
    expect(fixture.reported, isTrue);
    expect(fixture.calls.last.url.path, '/api/v1/issue/91');
    expect(find.byType(SeerrReportDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('actual native request search and details render',
      (tester) async {
    addTearDown(FladderSnack().clearAll);
    await show(tester, const Scaffold(body: SeerrSearchScreen()));
    await tester.enterText(find.byType(TextField).first, '測試');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('測試影片'), findsWidgets);
    await capture(tester, 'request-search-dark');
    await tester.pumpWidget(const SizedBox.shrink());
    await show(
        tester,
        const Scaffold(
            body: SeerrDetailsScreen(mediaType: 'movie', tmdbId: 42)),
        dark: false);
    await capture(tester, 'request-details-light');
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.requested = false;
    final poster = await container
        .read(seerrApiProvider)
        .fetchDashboardPosterFromIds(
            tmdbId: 42, mediaType: SeerrMediaType.tvshow);
    await show(
        tester,
        Scaffold(
            body: Builder(
                builder: (context) => FilledButton(
                    onPressed: () => showDialog<void>(
                        context: context,
                        builder: (context) => Dialog(
                            child: SeerrRequestPopup(requestModel: poster!))),
                    child: const Text('開啟選季測試')))));
    await tester.tap(find.text('開啟選季測試'));
    await tester.pumpAndSettle();
    final season =
        find.ancestor(of: find.text('季 1'), matching: find.byType(FocusButton));
    await tester
        .tap(find.descendant(of: season, matching: find.byType(InkWell)).first);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isTrue);
    await capture(tester, 'request-seasons-dark');
    await tester.tap(find.text('送出請求'));
    await tester.pumpAndSettle();
    final submitted = fixture.calls
        .where((call) =>
            call.method == 'POST' && call.url.path == '/api/v1/request')
        .single;
    expect(jsonDecode(submitted.body)['mediaId'], 42);
    expect(jsonDecode(submitted.body)['seasons'], [1]);
    expect(find.byType(SeerrRequestPopup), findsNothing,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .join(' / '));
    expect(
        fixture.calls
            .where((call) => call.url.path.startsWith('/api/v1/service/')),
        isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
