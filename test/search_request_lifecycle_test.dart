import 'dart:async';
import 'package:auto_route/auto_route.dart';
import 'package:jms/screens/library_search/library_search_screen.dart';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/library_search_provider.dart';
import 'package:jms/providers/search_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';

import 'package:jms/screens/library_search/widgets/suggestion_search_bar.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/navigation_scaffold/components/cinema_navigation.dart';

const key = ValueKey('search-input');

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _Pending implements JellyService {
  final calls =
      <({String term, int? limit, bool? favourite, String? parent, Completer<Response<ServerQueryResult>> reply})>[];
  int filterCalls = 0;
  List<dto.BaseItemDto>? views;
  int peak = 0;
  int active = 0;
  Future<Response<T>> filter<T>(T value) async {
    filterCalls++;
    if (++active > peak) peak = active;
    await Future<void>.delayed(Duration.zero);
    active--;
    return Response(http.Response('', 200), value);
  }

  @override
  dynamic noSuchMethod(Invocation call) {
    switch (call.memberName) {
      case #usersUserIdViewsGet:
        return Future.value(
          Response(
            http.Response('', 200),
            dto.BaseItemDtoQueryResult(
              items: views ?? [
                for (int i = 0; i < 5; i++)
                  dto.BaseItemDto(id: 'v$i', name: 'Movie $i', collectionType: dto.CollectionType.movies),
              ],
            ),
          ),
        );
      case #itemsFilters2Get:
        return filter(const dto.QueryFilters(tags: ['Repeated', 'Repeated']));
      case #genresGet:
      case #studiosGet:
      case #yearsGet:
        return filter(const dto.BaseItemDtoQueryResult());
    }
    if (call.memberName != #itemsGet) return super.noSuchMethod(call);
    final a = call.namedArguments;
    final reply = Completer<Response<ServerQueryResult>>();
    calls.add((
      term: a[#searchTerm] as String? ?? '',
      limit: a[#limit] as int?,
      favourite: a[#isFavorite] as bool?,
      parent: a[#parentId] as String?,
      reply: reply,
    ));
    return reply.future;
  }

  void complete(int index, {String? label, int status = 200}) {
    final item = label ?? calls[index].term;
    calls[index].reply.complete(
      Response(
        http.Response('', status),
        ServerQueryResult(
          items: [MovieModel.fromBaseDto(dto.BaseItemDto(id: item, name: item), null)],
          totalRecordCount: 1,
        ),
      ),
    );
  }
}

AccountModel _account({String token = 'a', bool hidden = false}) => AccountModel(
  name: 'Example',
  id: 'one',
  avatar: '',
  lastUsed: DateTime.utc(2026),
  incognitoMode: hidden,
  credentials: CredentialsModel(serverId: 'home', url: 'https://fixture.invalid', token: token),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late _Pending service;
  late LibrarySearchNotifier search;
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    service = _Pending();
    container = ProviderContainer(
      overrides: [
        jellyApiProvider.overrideWith(() => _Api(service)),
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    container.read(userProvider.notifier).loginUser(_account());
    container.listen(librarySearchProvider(key), (_, _) {});
    search = container.read(librarySearchProvider(key).notifier);
  });
  tearDown(() => container.dispose());

  Widget layout(BuildContext context, Widget? child, {TargetPlatform platform = TargetPlatform.android}) => AdaptiveLayout(
    data: AdaptiveLayoutModel(
      viewSize: ViewSize.phone,
      layoutMode: LayoutMode.single,
      inputDevice: InputDevice.touch,
      platform: platform,
      isDesktop: false,
      posterDefaults: const PosterDefaults(size: 240, ratio: .55),
      controller: const {},
      sideBarWidth: 0,
      topBarHeight: 0,
      statusBarHeight: 0,
    ),
    child: child!,
  );
  testWidgets('leaving the library releases its scroll controller and delayed refresh', (tester) async {
    final router = RootStackRouter.build(
      routes: [NamedRouteDef(name: 'Browse', path: '/', builder: (context, _) => const LibrarySearchScreen())],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router.config(),
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          builder: layout,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = find.descendant(of: find.byType(LibrarySearchScreen), matching: find.byType(CustomScrollView));
    final controller = tester.widget<CustomScrollView>(scroll.first).controller!;
    expect(controller.hasClients, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(() => controller.addListener(() {}), throwsFlutterError);
    expect(tester.takeException(), isNull);
  });

  Future<void> openSeries(WidgetTester tester, {TransitionBuilder? builder}) async {
    service.views = const [dto.BaseItemDto(id: 'tv', name: 'SERIES', collectionType: dto.CollectionType.tvshows)];
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(name: 'Home', path: '/', builder: (context, _) => const SizedBox.shrink()),
        AutoRoute(page: LibrarySearchRoute.page, path: '/browse'),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router.config(),
          locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          builder: builder ?? layout,
        ),
      ),
    );
    await tester.pumpAndSettle();
    router.push(CinemaSection.series.route(['tv']));
    for (var i = 0; i < 20 && service.calls.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final (platform, size, insets, scale) in [
    (TargetPlatform.android, const Size(640, 360), const EdgeInsets.only(top: 24, bottom: 16), 2.0),
    (TargetPlatform.android, const Size(844, 390), const EdgeInsets.only(top: 24, bottom: 24), 1.3),
    (TargetPlatform.iOS, const Size(852, 393), const EdgeInsets.fromLTRB(59, 0, 59, 21), 1.3),
    (TargetPlatform.iOS, const Size(667, 375), const EdgeInsets.only(left: 44, bottom: 21), 2.0),
  ]) {
    testWidgets('landscape $platform $size lets a whole grid card and the last title scroll clear of controls', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await openSeries(
        tester,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: insets,
            viewPadding: insets,
            textScaler: TextScaler.linear(scale),
          ),
          child: layout(context, child, platform: platform),
        ),
      );
      final items = [
        for (var i = 0; i < 25; i++)
          ItemBaseModel.fromBaseDto(
            dto.BaseItemDto(id: 'show-$i', name: '長片名 測試 $i', type: dto.BaseItemKind.series, productionYear: 2026),
            null,
          ),
      ];
      service.calls.single.reply.complete(
        Response(http.Response('', 200), ServerQueryResult(items: items, totalRecordCount: items.length)),
      );
      await tester.pumpAndSettle();
      final grid = find.descendant(of: find.byType(LibrarySearchScreen), matching: find.byType(CustomScrollView)).first;
      final viewport = tester.getRect(grid);
      final card = tester.getRect(find.byKey(const Key('show-0')));
      expect(card.left, greaterThanOrEqualTo(insets.left));
      expect(card.height, lessThanOrEqualTo(size.height - insets.vertical - kMinInteractiveDimension));
      expect(viewport.height, greaterThanOrEqualTo(size.height - insets.vertical));
      final controller = tester.widget<CustomScrollView>(grid).controller!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final last = tester.getRect(find.byKey(const Key('show-24')));
      expect(last.bottom, lessThanOrEqualTo(tester.getTopLeft(find.byType(FloatingActionButton)).dy));
      final label = find.descendant(of: find.byKey(const Key('show-24')), matching: find.text('長片名 測試 24')).last;
      // Avoid a row of identical two-character prefixes when system text is large.
      expect(last.width, greaterThanOrEqualTo(4.5 * 14 * scale));
      expect(tester.widget<Text>(label).maxLines, 2);
      expect(tester.getRect(label).bottom, lessThanOrEqualTo(last.bottom));
      expect(tester.getRect(label).top, greaterThanOrEqualTo(insets.top));
      // The search controls must not float back over the title at the lower scroll limit.
      expect(find.byType(LibraryAppBar).hitTestable(), findsNothing);
      expect(tester.getRect(label).overlaps(tester.getRect(find.byType(FloatingActionButton))), isFalse);
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.byType(LibraryAppBar).hitTestable(), findsOneWidget);
      // Let the scrollbar finish its one-second thumb countdown.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('series opens a localized category without searching for the library name', (tester) async {
    await openSeries(tester);
    expect(service.calls.single.parent, 'tv');
    expect(service.calls.single.term, isEmpty);
    service.calls.single.reply.complete(
      Response(http.Response('', 200), ServerQueryResult(items: [], totalRecordCount: 0)),
    );
    await tester.pumpAndSettle();
    expect(find.text('影集'), findsOneWidget);
    expect(find.text('搜尋'), findsNothing);
    expect(tester.widget<SuggestionSearchBar>(find.byType(SuggestionSearchBar)).title, '搜尋影集…');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);

    final bar = tester.widget<LibraryAppBar>(find.byType(LibraryAppBar));
    bar.libraryProvider.setTypes({FladderItemType.movie: true});
    await tester.pump();
    expect(find.text('影集'), findsNothing);
    expect(find.text('搜尋'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> openField(WidgetTester tester, {ValueChanged<String>? changed}) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          builder: layout,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: IntrinsicHeight(
                child: SuggestionSearchBar(key: key, onChanged: changed),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
  }

  Future<void> debounce(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  testWidgets('an unfinished IME composition sends nothing, committing the same text searches exactly once', (
    tester,
  ) async {
    final changes = <String>[];
    await openField(tester, changed: changes.add);
    const value = TextEditingValue(
      text: '海',
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange(start: 0, end: 1),
    );
    tester.testTextInput.updateEditingValue(value);
    await debounce(tester);
    expect(service.calls, isEmpty);
    tester.testTextInput.updateEditingValue(value.copyWith(composing: TextRange.empty));
    await debounce(tester);
    expect(service.calls.map((e) => e.term), ['海']);
    service.complete(0, label: '海岸線');
    await tester.pumpAndSettle();
    expect(find.text('海岸線'), findsOneWidget);
    expect(changes, ['海']);
  });

  testWidgets('the last input is not blocked by a hanging older request, and a new session clears the overlay', (
    tester,
  ) async {
    await openField(tester);
    await tester.enterText(find.byType(TextField), 'first');
    await debounce(tester);
    expect(service.calls, hasLength(1));
    await tester.enterText(find.byType(TextField), 'second');
    await debounce(tester);
    expect(service.calls, hasLength(2));
    service.complete(1, label: 'Second match');
    await tester.pumpAndSettle();
    expect(find.text('Second match'), findsOneWidget);
    service.complete(0, label: 'Stale match');
    await tester.pumpAndSettle();
    expect(find.text('Stale match'), findsNothing);
    container.read(userProvider.notifier).loginUser(_account(token: 'changed'));
    await tester.pumpAndSettle();
    expect(find.text('Second match'), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
  });
  testWidgets('failed suggestions show a safe retry action instead of raw network errors', (tester) async {
    await openField(tester);
    await tester.enterText(find.byType(TextField), 'sky');
    await debounce(tester);
    service.calls.single.reply.completeError(Exception('https://fixture.invalid/secret-error'));
    await tester.pumpAndSettle();
    expect(find.textContaining('secret-error'), findsNothing);
    final local = AppLocalizations.of(tester.element(find.byType(TextField)));
    await tester.tap(find.text(local.jmsSearchError));
    await tester.pump();
    expect(service.calls, hasLength(2));
    service.complete(1, label: 'Blue sky');
    await tester.pumpAndSettle();
    expect(find.text('Blue sky'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'new');
    await tester.pump();
    expect(find.text('Blue sky'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 400));
    expect(service.calls, hasLength(2));
  });

  test('12 equivalent simultaneous suggestions share one call, settled results are not cached', () async {
    final work = List.generate(12, (i) => search.fetchSuggestions(i.isEven ? '  海  ' : '海'));
    expect(service.calls, hasLength(1));
    expect(service.calls.single.term, '海');
    service.complete(0);
    final replies = await Future.wait(work);
    expect(replies.every((result) => result.single.name == '海'), isTrue);
    final again = search.fetchSuggestions('海');
    expect(service.calls, hasLength(2));
    service.complete(1);
    await again;
  });

  test('empty suggestions, limits, changing filters, errors and an explicit retry remain separate', () async {
    final blank = search.fetchSuggestions('   ');
    expect(service.calls, isEmpty);
    expect(await blank, isEmpty);
    final small = search.fetchSuggestions('film', limit: 5);
    final large = search.fetchSuggestions('film');
    search.setFavourites(true);
    final fresh = search.fetchSuggestions('film');
    expect(service.calls.map((e) => e.limit), [5, 25, 25]);
    expect(service.calls.last.favourite, true);
    service.complete(0);
    service.complete(1);
    service.complete(2);
    expect(await small, isEmpty);
    expect(await large, isEmpty);
    expect((await fresh).single.id, 'film');
    final failed = search.fetchSuggestions('retry');
    final duplicate = search.fetchSuggestions('retry');
    final errors = Future.wait([
      expectLater(failed, throwsA(isA<Exception>())),
      expectLater(duplicate, throwsA(isA<Exception>())),
    ]);
    expect(service.calls, hasLength(4));
    service.complete(3, status: 503);
    await errors;
    final retry = search.fetchSuggestions('retry');
    service.complete(4);
    expect((await retry).single.id, 'retry');
  });

  test('five libraries bound metadata traffic, keep tags unique and never send unbounded pages for size 2', () async {
    final client = container.read(clientSettingsProvider);
    container.read(clientSettingsProvider.notifier).applyRestoredSettings(client.copyWith(libraryPageSize: 2));
    final init = search.initRefresh(parentIds: [for (var i = 0; i < 5; i++) 'v$i']);
    for (int i = 0; i < 60 && service.calls.length < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(service.calls, hasLength(5));
    for (var i = 0; i < 5; i++) {
      service.complete(i, label: 'film $i');
    }
    await init;
    expect(service.filterCalls, 20);
    expect(service.peak, lessThanOrEqualTo(6));
    expect(service.calls.map((e) => e.limit), everyElement(1));
    final state = container.read(librarySearchProvider(key));
    expect(state.posters, hasLength(5));
    expect(state.filters.tags.keys, ['Repeated']);
    expect(state.allDoneFetching, isTrue);
  });

  for (final size in [0, 1]) {
    test('missing totals support paging until empty, with an explicit opt-out size $size', () async {
      final client = container.read(clientSettingsProvider);
      container.read(clientSettingsProvider.notifier).applyRestoredSettings(client.copyWith(libraryPageSize: size));
      final root = MovieModel.fromBaseDto(const dto.BaseItemDto(id: 'folder', name: 'Root'), null);
      search.setFolderOverwrite({root: true});
      final first = search.loadMore();
      expect(service.calls.single.limit, size == 0 ? isNull : equals(1));
      service.calls.first.reply.complete(Response(http.Response('', 200), ServerQueryResult(items: [root])));
      await first;
      bool done() => container.read(librarySearchProvider(key)).allDoneFetching;
      expect(done(), size == 0);
      final more = search.loadMore();
      if (size != 0) {
        expect(service.calls, hasLength(2));
        service.calls.last.reply.complete(
          Response(http.Response('', 200), ServerQueryResult(items: [], totalRecordCount: 50)),
        );
      }
      await more;
      expect(done(), isTrue);
      expect(service.calls, hasLength(size == 0 ? 1 : 2));
    });
  }

  test('returning to the same term cannot revive an old suggestion response', () async {
    final old = search.fetchSuggestions('a');
    final middle = search.fetchSuggestions('b');
    final latest = search.fetchSuggestions('a');
    for (var i = 0; i < 3; i++) {
      service.complete(i, label: 'v$i');
    }
    expect(await old, isEmpty);
    expect(await middle, isEmpty);
    expect((await latest).single.id, 'v2');
  });

  test('session invalidation drops in-flight values even for the same user and host', () async {
    final response = search.fetchSuggestions('old');
    final simple = container.read(searchProvider.notifier)..setQuery('old');
    final old = simple.searchQuery();
    container.read(userProvider.notifier).loginUser(_account(token: 'b'));
    await container.pump();
    service.complete(0);
    service.complete(1);
    expect(await response, isEmpty);
    await old;
    expect(container.read(searchProvider).results, isEmpty);
    expect(container.read(searchProvider).searchQuery, isEmpty);
  });

  test('incognito queries never enter account history and explicit removal keeps unrelated terms', () async {
    final user = container.read(userProvider.notifier);
    final account = _account(hidden: true).copyWith(searchQueryHistory: ['retained']);
    await container.read(sharedUtilityProvider).saveAccounts([account]);
    user.loginUser(account);
    user.addSearchQuery('sensitive');
    await container.pump();
    expect(container.read(userProvider)!.searchQueryHistory, ['retained']);
    expect(prefs.getStringList('loginCredentialsKey')!.join(), isNot(contains('sensitive')));
    user.loginUser(account.copyWith(incognitoMode: false));
    user.addSearchQuery('  海岸 ');
    user.addSearchQuery('  ');
    user.addSearchQuery('海岸');
    expect(container.read(userProvider)!.searchQueryHistory, ['retained', '海岸']);
    user.removeSearchQuery('retained');
    await container.pump();
    expect(container.read(userProvider)!.searchQueryHistory, ['海岸']);
    expect(container.read(sharedUtilityProvider).getAccounts().single.searchQueryHistory, ['海岸']);
  });
}
