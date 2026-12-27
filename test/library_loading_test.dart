import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:jms/fake/fake_jellyfin_open_api.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/library_filter_model.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/dashboard_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/library_screen_provider.dart';
import 'package:jms/providers/library_search_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/views_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

Response<T> _ok<T>(T body) => Response(http.Response('', 200), body);

MovieModel _movie(String id, [String? name]) =>
    MovieModel.fromBaseDto(BaseItemDto(id: id, name: name ?? id, type: BaseItemKind.movie), null);

class _Api extends JellyApi {
  _Api(this.create);

  final JellyService Function(Ref) create;

  @override
  JellyService build() => create(ref);
}

class _SignedIn extends User {
  @override
  AccountModel build() => AccountModel(
        name: 'Account',
        id: 'account',
        avatar: '',
        lastUsed: DateTime.utc(2026),
        credentials: CredentialsModel(),
      );
}

class _Service implements JellyService {
  final queries = <({int? limit, int? offset, String? query, bool? favourite})>[];
  final requests = <Completer<Response<ServerQueryResult>>>[];
  final sortFields = <List<ItemSortBy>?>[];
  final libraryContent = <({Symbol operation, String? view})>[];
  int viewRequests = 0;
  int latestRequests = 0;
  Completer<Response<BaseItemDtoQueryResult>>? heldViews;
  Completer<Response<BaseItemDtoQueryResult>>? heldResume;
  Completer<Response<List<BaseItemDto>>>? heldLatest;
  Future<Response<List<BaseItemDto>>> Function(String)? latest;

  @override
  dynamic noSuchMethod(Invocation call) {
    final args = call.namedArguments;
    final request = call.memberName;
    switch (request) {
      case #usersUserIdViewsGet:
        viewRequests++;
        if (heldViews != null) return heldViews!.future;
        return Future.value(_ok(const BaseItemDtoQueryResult(items: [
          BaseItemDto(id: 'movies', name: 'Movies', collectionType: CollectionType.movies),
          BaseItemDto(id: 'shows', name: 'Shows', collectionType: CollectionType.tvshows),
        ])));
      case #usersUserIdItemsLatestGet:
        latestRequests++;
        if (heldLatest != null) return heldLatest!.future;
        if (latest != null) return latest!(args[#parentId] as String);
        return Future.value(_ok(<BaseItemDto>[]));
      case #usersUserIdItemsResumeGet:
      case #showsNextUpGet:
      case #usersUserIdItemsGet:
        libraryContent.add((operation: request, view: args[#parentId] as String?));
        if (request == #usersUserIdItemsResumeGet && heldResume != null) return heldResume!.future;
        return Future.value(_ok(const BaseItemDtoQueryResult()));
      case #moviesRecommendationsGet:
        libraryContent.add((operation: request, view: args[#parentId] as String?));
        return Future.value(_ok(<RecommendationDto>[]));
      case #itemsGet:
        if (args[#parentId] != null && args[#isFavorite] == true) {
          libraryContent.add((operation: request, view: args[#parentId] as String?));
          return Future.value(_ok(ServerQueryResult(items: [])));
        }
        sortFields.add(args[#sortBy] as List<ItemSortBy>?);
        queries.add((
          limit: args[#limit] as int?,
          offset: args[#startIndex] as int?,
          query: args[#searchTerm] as String?,
          favourite: args[#isFavorite] as bool?,
        ));
        final requestFuture = Completer<Response<ServerQueryResult>>();
        requests.add(requestFuture);
        return requestFuture.future;
      default:
        throw UnsupportedError('Unexpected operation ${call.memberName}');
    }
  }

  void complete(int index, String id, int? total) {
    requests[index].complete(_ok(ServerQueryResult(items: [_movie(id)], totalRecordCount: total)));
  }
}

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads(List<SyncedItem> items) : super(SyncSettingsModel(items: items));

  @override
  Future<List<SyncedItem>> getOfflineLibrary(List<SyncedItem> items) async => items;

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => state.items.first.id == id ? state.items.first : null;

  @override
  Future<List<SyncedItem>> getNestedChildren(SyncedItem? item) async => item == null ? [] : state.items.skip(1).toList();

  @override
  dynamic noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

const _search = ValueKey('synthetic-library-search');
Future<void> _nextTurn() => Future<void>.delayed(Duration.zero);

ProviderContainer _libraryContainer(_Service api) {
  final container = ProviderContainer(overrides: [
    jellyApiProvider.overrideWith(() => _Api((_) => api)),
    jellyfinWebSocketProvider.overrideWith((_) => const Stream.empty()),
    userProvider.overrideWith(_SignedIn.new),
  ]);
  addTearDown(container.dispose);
  return container;
}

Response<List<BaseItemDto>> _row(String id) =>
    _ok([BaseItemDto(id: id, name: id, type: BaseItemKind.movie)]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final favourite in [false, true]) {
    test('global ${favourite ? 'favourites' : 'search'} loads bounded pages and stops at the total', () async {
      final api = _Service();
      final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api((_) => api))]);
      addTearDown(container.dispose);
      final provider = librarySearchProvider(_search);
      container.listen(provider, (_, _) {});
      final notifier = container.read(provider.notifier);

      final first = notifier.initRefresh(
        parentIds: [],
        filters: LibraryFilterModel(searchQuery: favourite ? '' : 'test', favourites: favourite ? true : null),
      );
      await _nextTurn();
      expect(api.queries.single,
          (limit: 500, offset: 0, query: favourite ? null : 'test', favourite: favourite ? true : null));
      api.complete(0, 'a', 2);
      await first;

      final second = notifier.loadMore();
      expect(api.queries.last.offset, 1);
      api.complete(1, 'b', 2);
      await second;
      expect(container.read(provider).posters.map((item) => item.id), ['a', 'b']);
      expect(container.read(provider).totalItemCount, 2);
      await notifier.loadMore();
      expect(api.queries, hasLength(2));
    });
  }

  test('an old global search result cannot replace a newer search', () async {
    final api = _Service();
    final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api((_) => api))]);
    addTearDown(container.dispose);
    final provider = librarySearchProvider(_search);
    container.listen(provider, (_, _) {});
    final notifier = container.read(provider.notifier);
    final older = notifier.initRefresh(parentIds: [], filters: const LibraryFilterModel(searchQuery: 'old'));
    await _nextTurn();
    notifier.setSearch('new');
    final newer = notifier.initRefresh(parentIds: []);
    await _nextTurn();
    api.complete(1, 'new', 1);
    await newer;
    api.complete(0, 'old', 1);
    await older;
    expect(container.read(provider).posters.single.id, 'new');
  });

  (LibrarySearchNotifier, LibrarySearchModel Function()) randomBrowse(_Service api, int size) {
    final container = _libraryContainer(api);
    final provider = librarySearchProvider(_search);
    container.listen(provider, (_, _) {});
    final search = container.read(provider.notifier);
    final client = container.read(clientSettingsProvider);
    container.read(clientSettingsProvider.notifier).applyRestoredSettings(client.copyWith(libraryPageSize: size));
    search.setSortBy(SortingOptions.random);
    return (search, () => container.read(provider));
  }

  for (final folder in [false, true]) {
    test('Random visits every item once and preserves prior pages, folder=$folder', () async {
      final api = _Service();
      final (search, read) = randomBrowse(api, 2);
      if (folder) {
        search.setFolderOverwrite({_movie('folder'): true});
      } else {
        search.setViews(await search.loadViews(['movies']));
      }

      final first = search.loadMore();
      api.requests.single.complete(_ok(ServerQueryResult(items: [_movie('a'), _movie('b')], totalRecordCount: 4)));
      await first;
      final visible = read().posters.toList();
      final second = search.loadMore();
      // A server allowed to reshuffle can return CDAB at offset two, repeating AB.
      final repeated = api.sortFields.last?.contains(ItemSortBy.random) ?? false;
      api.requests.last.complete(
        _ok(
          ServerQueryResult(
            items: repeated ? [_movie('a'), _movie('b')] : [_movie('c'), _movie('d')],
            totalRecordCount: 4,
          ),
        ),
      );
      await second;
      await search.loadMore();
      final state = read();
      expect(state.posters.map((item) => item.id), unorderedEquals(['a', 'b', 'c', 'd']));
      expect(state.posters.take(2), orderedEquals(visible));
      expect(state.allDoneFetching, isTrue);
      expect(api.queries.map((query) => query.offset), [null, 2]);
      expect(api.queries.map((query) => query.limit), [2, 2]);
      expect(api.sortFields, everyElement(isNot(contains(ItemSortBy.random))));
    });
  }

  test('Random with a one-item page rotates once and wraps without repeating the first entry', () async {
    final api = _Service();
    final (search, read) = randomBrowse(api, 1);
    search.setFolderOverwrite({_movie('folder'): true});

    final first = search.loadMore();
    expect(api.queries.single.limit, 0);
    api.requests.single.complete(_ok(ServerQueryResult(items: [], totalRecordCount: 4)));
    await _nextTurn();
    for (var i = 0; i < 4; i++) {
      final pending = i == 0 ? first : search.loadMore();
      expect(api.queries.last.limit, 1);
      api.complete(i + 1, 'item-${api.queries.last.offset}', 4);
      await pending;
    }
    await search.loadMore();
    expect(api.queries, hasLength(5));
    expect(api.sortFields, everyElement(isNot(contains(ItemSortBy.random))));
    expect(read().posters.map((item) => item.id), unorderedEquals(['item-0', 'item-1', 'item-2', 'item-3']));
  });

  test('a changed sort discards the pending Random count before requesting any media', () async {
    final api = _Service();
    final (search, read) = randomBrowse(api, 1);
    search.setFolderOverwrite({_movie('folder'): true});

    final first = search.loadMore();
    expect(api.queries.single.limit, 0);
    search.setSortBy(SortingOptions.sortName);
    api.requests.single.complete(_ok(ServerQueryResult(items: [], totalRecordCount: 5)));
    await first;
    expect(api.queries, hasLength(1));
    expect(read().posters, isEmpty);
  });

  test('Random skips disabled folders even when only one item fits and the server omits totals', () async {
    final api = _Service();
    final (search, read) = randomBrowse(api, 1);
    search.setFolderOverwrite({_movie('a'): true, _movie('b'): false});

    final first = search.loadMore();
    expect(api.queries.single.limit, 0);
    api.requests.single.complete(_ok(ServerQueryResult(items: [])));
    await _nextTurn();
    api.complete(1, 'one', null);
    await first;
    final more = search.loadMore();
    api.complete(2, 'two', null);
    await more;
    final end = search.loadMore();
    api.requests.last.complete(_ok(ServerQueryResult(items: [])));
    await end;
    expect(api.queries.map((q) => q.limit), [0, 1, 1, 1]);
    expect(api.queries.skip(1).map((q) => q.offset), [null, 1, 2]);
    expect(read().posters.map((item) => item.id), ['one', 'two']);
    expect(read().allDoneFetching, isTrue);
  });

  test('Random keeps separate offsets across unequal libraries with no per-source count probes', () async {
    final api = _Service();
    final (search, read) = randomBrowse(api, 2);
    search.setViews(await search.loadViews(['movies', 'shows']));

    final first = search.loadMore();
    api.complete(1, 'show', 1);
    api.complete(0, 'movie-1', 2);
    await first;
    final more = search.loadMore();
    api.complete(2, 'movie-2', 2);
    await more;
    await search.loadMore();
    expect(api.queries.map((q) => q.limit), [1, 1, 1]);
    expect(api.queries.map((q) => q.offset), [null, null, 1]);
    expect(api.sortFields, everyElement(isNot(contains(ItemSortBy.random))));
    expect(read().posters.map((item) => item.id), unorderedEquals(['movie-1', 'movie-2', 'show']));
  });

  test('an unpaged random library still delegates its single shuffle to the server', () async {
    final api = _Service();
    final (search, read) = randomBrowse(api, 0);
    search.setViews(await search.loadViews(['movies']));

    final first = search.loadMore();
    expect(api.queries.single.limit, isNull);
    expect(api.sortFields.single?.first, ItemSortBy.random);
    api.requests.single.complete(_ok(ServerQueryResult(items: [_movie('b'), _movie('a')])));
    await first;
    await search.loadMore();
    expect(api.queries, hasLength(1));
    expect(read().posters.map((item) => item.id), ['b', 'a']);
  });

  test('global Random advances through stable server pages and keeps every item', () async {
    final api = _Service();
    final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api((_) => api))]);
    addTearDown(container.dispose);
    final provider = librarySearchProvider(_search);
    container.listen(provider, (_, _) {});
    final notifier = container.read(provider.notifier);
    final first = notifier.initRefresh(
      parentIds: [],
      filters: const LibraryFilterModel(searchQuery: 'test', sortingOption: SortingOptions.random),
    );
    await _nextTurn();
    api.requests.first.complete(_ok(ServerQueryResult(items: [_movie('a'), _movie('b')], totalRecordCount: 4)));
    await first;
    final second = notifier.loadMore();
    api.requests.last.complete(_ok(ServerQueryResult(items: [_movie('c'), _movie('d')], totalRecordCount: 4)));
    await second;
    expect(api.sortFields, List.filled(2, [ItemSortBy.sortname, ItemSortBy.datecreated]));
    expect(api.queries.map((query) => query.offset), [0, 2]);
    expect(container.read(provider).posters.map((item) => item.id), unorderedEquals(['a', 'b', 'c', 'd']));
  });

  test('offline playlist paging counts only usable entries and respects the requested slice', () async {
    final items = [
      SyncedItem(id: 'p', userId: 'u', itemModel: _movie('p')),
      SyncedItem(id: 'a', userId: 'u', itemModel: _movie('a')),
      SyncedItem(id: 'damaged', userId: 'u'),
      SyncedItem(id: 'b', userId: 'u', itemModel: _movie('b')),
      SyncedItem(id: 'c', userId: 'u', itemModel: _movie('c')),
    ];
    final container = ProviderContainer(
      overrides: [
        offlineStateProvider.overrideWithValue(true),
        syncProvider.overrideWith((_) => _Downloads(items)),
        jellyApiProvider.overrideWith(() => _Api((ref) => JellyService(ref, FakeJellyfinOpenApi()))),
      ],
    );
    addTearDown(container.dispose);
    final service = container.read(jellyApiProvider);
    final page = await service.playlistsPlaylistIdItemsGet(playlistId: 'p', limit: 1, startIndex: 1);
    expect(page.body!.items.map((v) => v.id), ['b']);
    expect(page.body!.totalRecordCount, 3);
    expect(page.body!.startIndex, 1);
    expect((await service.playlistsPlaylistIdItemsGet(playlistId: 'p', startIndex: 3, limit: 1)).body!.items, isEmpty);
    expect((await service.playlistsPlaylistIdItemsGet(playlistId: 'p', limit: 0)).body!.items, isEmpty);
    expect((await service.playlistsPlaylistIdItemsGet(playlistId: 'p')).body!.items.map((v) => v.id), ['a', 'b', 'c']);
    expect((await service.playlistsPlaylistIdItemsGet(playlistId: 'other')).body!.items, isEmpty);
  });

  test('offline search matches the keyword, then slices the results with the full filtered total', () async {
    final downloads = [
      SyncedItem(id: 'a', userId: 'u', itemModel: _movie('a', 'Alpha One')),
      SyncedItem(id: 'b', userId: 'u', itemModel: _movie('b', 'Alpha Two')),
      SyncedItem(id: 'c', userId: 'u', itemModel: _movie('c', 'Beta')),
    ];
    final container = ProviderContainer(overrides: [
      offlineStateProvider.overrideWithValue(true),
      syncProvider.overrideWith((_) => _Downloads(downloads)),
      jellyApiProvider.overrideWith(() => _Api((ref) => JellyService(ref, FakeJellyfinOpenApi()))),
    ]);
    addTearDown(container.dispose);
    final api = container.read(jellyApiProvider);

    final result = (await api.itemsGet(searchTerm: ' ALPHA ', startIndex: 1, limit: 1)).body!;
    expect(result.items, hasLength(1));
    expect(result.items.single.name, startsWith('Alpha'));
    expect(result.startIndex, 1);
    expect(result.totalRecordCount, 2);
    final filtered = (await api.itemsGet(excludeItemIds: ['c', 'b', 'b'], isPlayed: false)).body!;
    expect(filtered.items.map((entry) => entry.id), ['a']);
    expect(filtered.totalRecordCount, 1);
    final empty = (await api.itemsGet(searchTerm: 'CHANGING KEYWORD')).body!;
    expect(empty.items, isEmpty);
    expect(empty.totalRecordCount, 0);
  });

  test('navigation, dashboard and the picker join a pending library listing without retaining stale views', () async {
    final gate = Completer<Response<BaseItemDtoQueryResult>>();
    final api = _Service()..heldViews = gate;
    final container = _libraryContainer(api);
    final views = container.read(viewsProvider.notifier);
    final jobs = List.generate(12, (_) => views.fetchLibraryList());
    gate.complete(
      _ok(
        const BaseItemDtoQueryResult(
          items: [BaseItemDto(id: 'films', name: 'Films', collectionType: CollectionType.movies)],
        ),
      ),
    );
    final lists = await Future.wait(jobs);
    expect(api.viewRequests, 1);
    expect(lists.every((items) => items?.single.id == 'films'), isTrue);
    api.heldViews = null;
    await views.fetchViews();
    expect(api.viewRequests, 2);
    expect(container.read(viewsProvider).views, hasLength(2));
  });

  test('initial home rows start independently and keep recent items when resume is slow', () async {
    final api = _Service()
      ..heldResume = Completer()
      ..latest = (id) async => _row('recent-$id');
    final container = _libraryContainer(api);
    final home = container.read(dashboardProvider.notifier);
    final loading = home.refreshDashboard();
    await _nextTurn();
    await _nextTurn();
    final launched = api.latestRequests;
    final next = api.libraryContent.where((c) => c.operation == #showsNextUpGet).length;
    api.heldResume!.complete(_ok(const BaseItemDtoQueryResult()));
    await loading;
    expect(launched, 2);
    expect(next, 1);
    expect(container.read(dashboardProvider).loading, isFalse);
    expect(container.read(viewsProvider).dashboardViews.expand((v) => v.recentlyAdded).map((i) => i.id), [
      'recent-movies',
      'recent-shows',
    ]);
  });

  test('rotating a session clears home and library data before old views return', () async {
    final api = _Service();
    final container = _libraryContainer(api);
    final home = container.read(dashboardProvider.notifier);
    final library = container.read(libraryScreenProvider.notifier);
    final views = container.read(viewsProvider.notifier);
    await home.refreshDashboard();
    await library.fetchAllLibraries();
    expect(container.read(dashboardProvider).loadedSections, isNotEmpty);
    expect(container.read(libraryScreenProvider).views, isNotEmpty);
    api.heldViews = Completer();
    final pending = views.fetchLibraryList();
    final current = container.read(userProvider)!;
    container
        .read(userProvider.notifier)
        .loginUser(current.copyWith(credentials: current.credentials.copyWith(token: 'two')));
    await container.pump();
    api.heldViews!.complete(
      _ok(
        const BaseItemDtoQueryResult(
          items: [BaseItemDto(id: 'stale', name: 'Old', collectionType: CollectionType.movies)],
        ),
      ),
    );
    expect(await pending, isNull);
    expect(container.read(viewsProvider).views, isEmpty);
    expect(container.read(dashboardProvider).loadedSections, isEmpty);
    expect(container.read(libraryScreenProvider).views, isEmpty);
  });

  test('library entry reuses already loaded views, and switching fetches only the selected library', () async {
    final api = _Service();
    final container = ProviderContainer(overrides: [
      jellyApiProvider.overrideWith(() => _Api((_) => api)),
      jellyfinWebSocketProvider.overrideWith((_) => const Stream.empty()),
    ]);
    addTearDown(container.dispose);
    await container.read(viewsProvider.notifier).fetchViews();

    final library = container.read(libraryScreenProvider.notifier);
    await library.fetchAllLibraries();
    final shows = container.read(libraryScreenProvider).views.last;
    api.libraryContent.clear();
    await library.selectLibrary(shows);

    expect(api.viewRequests, 1);
    expect(api.latestRequests, 0);
    expect(api.libraryContent.map((entry) => entry.view), List.filled(4, 'shows'));

    await library.fetchAllLibraries(refreshViews: true);
    expect(api.viewRequests, 2);
    expect(api.latestRequests, 0);
    expect(container.read(libraryScreenProvider).selectedViewModel?.id, 'shows');
  });

  test('switching libraries invalidates an unfinished load before it can request more rows', () async {
    final resume = Completer<Response<BaseItemDtoQueryResult>>();
    final api = _Service()..heldResume = resume;
    final container = _libraryContainer(api);
    await container.read(viewsProvider.notifier).fetchViews();
    final library = container.read(libraryScreenProvider.notifier);
    final original = library.fetchAllLibraries();
    await _nextTurn();
    expect(api.libraryContent.single.view, 'movies');
    api.heldResume = null;
    await library.selectLibrary(container.read(libraryScreenProvider).views.last);
    resume.complete(_ok(const BaseItemDtoQueryResult()));
    await original;
    expect(container.read(libraryScreenProvider).selectedViewModel?.id, 'shows');
    expect(api.libraryContent.skip(1).map((entry) => entry.view), List.filled(4, 'shows'));
  });

  testWidgets('recent rows arrive in batches while slow and failed libraries keep their previous rows', (tester) async {
    const ids = ['slow', 'first', 'second', 'http', 'exception', 'empty'];
    final api = _Service()
      ..heldViews = (Completer<Response<BaseItemDtoQueryResult>>()
        ..complete(_ok(BaseItemDtoQueryResult(items: [
          for (final id in ids) BaseItemDto(id: id, name: id, collectionType: CollectionType.movies),
        ]))))
      ..latest = (id) async => _row('old-$id');
    final container = _libraryContainer(api);
    final views = container.read(viewsProvider.notifier);
    await views.fetchViews();
    await views.fetchRecentlyAdded();

    final pending = <String, Completer<Response<List<BaseItemDto>>>>{};
    api.latest = (id) => (pending[id] = Completer<Response<List<BaseItemDto>>>()).future;
    var batches = 0;
    container.listen(viewsProvider, (_, _) => batches++);
    final refresh = views.fetchRecentlyAdded();
    expect(pending.keys, ids.take(4));
    pending['first']!.complete(_row('new-first'));
    pending['second']!.complete(_row('new-second'));
    await tester.pump();
    expect(pending.keys, ids);
    pending['http']!.complete(Response(http.Response('', 503), null));
    pending['exception']!.completeError(TimeoutException('synthetic timeout'));
    pending['empty']!.complete(_ok([]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(batches, 1);
    final current = container.read(viewsProvider);
    for (final rows in [current.views, current.dashboardViews]) {
      expect(rows.map((row) => row.id), ids);
      expect(rows.expand((row) => row.recentlyAdded).map((item) => item.id),
          ['old-slow', 'new-first', 'new-second', 'old-http', 'old-exception']);
    }
    pending['slow']!.complete(_row('new-slow'));
    await refresh;
    expect(batches, 2);
    expect(container.read(viewsProvider).dashboardViews.first.recentlyAdded.single.id, 'new-slow');
  });

  test('targeted refresh supersedes both buffered and in-flight recent rows', () async {
    final slow = Completer<Response<List<BaseItemDto>>>();
    final api = _Service()..latest = (id) async => id == 'movies' ? _row('old-movie') : await slow.future;
    final container = _libraryContainer(api);
    final views = container.read(viewsProvider.notifier);
    await views.fetchViews();
    final original = views.fetchRecentlyAdded();
    await _nextTurn();
    api.latest = (id) async => _row('new-$id');
    await views.fetchRecentlyAdded(libraryIds: {'movies'});
    await views.fetchRecentlyAdded(libraryIds: {'shows'});
    slow.complete(_row('old-show'));
    await original;
    final rows = container.read(viewsProvider).dashboardViews;
    expect(rows.map((row) => row.recentlyAdded.single.id), ['new-movies', 'new-shows']);
  });

  test('pending dashboard and library metadata cannot publish after signing out', () async {
    final api = _Service()..heldLatest = Completer();
    final container = _libraryContainer(api);
    final views = container.read(viewsProvider.notifier);
    final library = container.read(libraryScreenProvider.notifier);
    await views.fetchViews();
    final dashboard = views.fetchRecentlyAdded();
    await _nextTurn();
    expect(api.latestRequests, 2);
    api.heldViews = Completer();
    final picker = library.fetchAllLibraries(refreshViews: true);
    views.clear();
    library.clear();

    api.heldLatest!.complete(_ok(const [
      BaseItemDto(id: 'old-latest', name: 'Old account latest', type: BaseItemKind.movie),
    ]));
    api.heldViews!.complete(_ok(const BaseItemDtoQueryResult(items: [
      BaseItemDto(id: 'old', name: 'Old account', collectionType: CollectionType.movies),
    ])));
    await dashboard;
    await picker;
    expect(container.read(viewsProvider).views, isEmpty);
    expect(container.read(libraryScreenProvider).views, isEmpty);
    expect(api.libraryContent, isEmpty);
  });
}
