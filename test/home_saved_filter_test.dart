import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/library_filter_model.dart';
import 'package:jms/models/library_filters_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/home_saved_filters_provider.dart';
import 'package:jms/providers/library_search_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _User extends User {
  _User(this.initial);
  final AccountModel initial;

  @override
  AccountModel? build() => initial;

  @override
  set userState(AccountModel? account) => state = account;
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;

  @override
  JellyService build() => service;
}

class _Service implements JellyService {
  final requests = <Map<Symbol, dynamic>>[];
  final replies = <Completer<Response<ServerQueryResult>>>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #usersUserIdViewsGet:
        return Future.value(Response(http.Response('', 200), const BaseItemDtoQueryResult()));
      case #itemsGet:
        requests.add(invocation.namedArguments);
        final reply = Completer<Response<ServerQueryResult>>();
        replies.add(reply);
        return reply.future;
      default:
        throw UnsupportedError('Unexpected operation ${invocation.memberName}');
    }
  }

  void respond(int index, List<String> ids, {int status = 200}) {
    replies[index].complete(Response(
      http.Response('', status),
      ServerQueryResult(
        items: [
          for (final id in ids) MovieModel.fromBaseDto(BaseItemDto(id: id, name: id), null),
        ],
      ),
    ));
  }
}

const _filter = LibraryFilterModel(
  itemFilters: {ItemFilter.isunplayed: true},
  officialRatings: {'PG': true},
  tags: {'Animation': true},
);

LibraryFiltersModel _preset({String id = 'animation', List<String> parents = const [], bool pinned = true}) =>
    LibraryFiltersModel(
      id: id,
      name: id,
      ids: parents,
      isFavourite: true,
      showInSideBar: true,
      showOnHome: pinned,
      filter: _filter,
    );

AccountModel _account(String id, List<LibraryFiltersModel> filters) => AccountModel(
      name: id,
      id: id,
      avatar: '',
      lastUsed: DateTime(2026),
      credentials: CredentialsModel(token: id, url: 'https://fixture.invalid'),
      libraryFilters: filters,
    );

ProviderContainer _container(_Service service, List<LibraryFiltersModel> presets) => ProviderContainer(overrides: [
      jellyApiProvider.overrideWith(() => _Api(service)),
      offlineStateProvider.overrideWithValue(false),
      serverUrlProvider.overrideWith((_) => 'https://fixture.invalid'),
      userProvider.overrideWith(() => _User(_account('account-a', presets))),
    ]);

Future<void> _nextTurn() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a saved filter persists its home pin separately from sidebar visibility', () {
    final legacy = <String, dynamic>{
      'id': 'synthetic-preset',
      'name': 'Unfinished animation',
      'isFavourite': true,
      'showInSideBar': true,
      'ids': ['animation'],
    };

    final pinned = LibraryFiltersModel.fromJson({...legacy, 'showOnHome': true});
    expect(pinned.toJson()['showOnHome'], isTrue);
    expect(pinned.showInSideBar, isTrue);
    expect(pinned.isFavourite, isTrue);
    expect(LibraryFiltersModel.fromJson(legacy).toJson()['showOnHome'], isFalse);
  });

  test('legacy local pins and server placements resolve together in the requested order', () {
    final legacy = _preset().copyWith(id: 'legacy', showInSideBar: true);
    final server = _preset(pinned: false).copyWith(
      id: 'server',
      showInSideBar: false,
      sortKeys: {FilterSortKey.dashboard: true},
    );
    final user = _account('account-a', [legacy]).copyWith(
      userSettings: UserSettings(
        libraryFilters: [server],
        filterSortOrder: {
          FilterSortKey.dashboard: ['legacy', 'server'],
        },
      ),
    );
    final filters = user.userSettings!.copyWith(libraryFilters: user.savedLibraryFilters);
    expect(filters.getFilterSortOrder(FilterSortKey.dashboard).map((item) => item.id), ['legacy', 'server']);
    expect(filters.getFilterSortOrder(FilterSortKey.sideBar).single.id, 'legacy');
    final unpinned = legacy.copyWith(sortKeys: {FilterSortKey.dashboard: false});
    expect(unpinned.placements[FilterSortKey.dashboard], isFalse);
    expect(unpinned.placements[FilterSortKey.sideBar], isTrue);
  });

  test('home preview keeps the saved predicates, parent, and display limit', () async {
    final service = _Service();
    final container = _container(service, [_preset(parents: ['saved-library'])]);
    addTearDown(container.dispose);
    final provider = homeSavedFilterPreviewProvider('animation');
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(subscription.close);

    final preview = container.read(provider.future);
    expect(service.requests.single[#parentId], 'saved-library');
    expect(service.requests.single[#limit], homeSavedFilterPreviewLimit);
    expect(service.requests.single[#enableTotalRecordCount], false);
    expect(service.requests.single[#officialRatings], ['PG']);
    expect(service.requests.single[#tags], ['Animation']);
    expect(service.requests.single[#filters], [ItemFilter.isunplayed]);
    service.respond(0, List.generate(20, (index) => 'movie-$index'));
    expect(await preview, hasLength(homeSavedFilterPreviewLimit));

    final user = container.read(userProvider.notifier);
    user.setFilterOnHome('animation', showOnHome: false);
    await container.pump();
    expect(await container.read(provider.future), isEmpty);
    expect(service.requests, hasLength(1));
    final saved = container.read(userProvider)!.libraryFilters.single;
    expect(saved.showInSideBar, isTrue);
    expect(saved.isFavourite, isTrue);
    expect(saved.filter, _filter);
  });

  test('an inaccessible parent does not widen the preview to all libraries', () async {
    final service = _Service();
    final container = _container(service, [_preset(parents: ['gone'])]);
    addTearDown(container.dispose);
    final provider = homeSavedFilterPreviewProvider('animation');
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(subscription.close);

    final preview = container.read(provider.future);
    final error = expectLater(preview, throwsStateError);
    service.respond(0, [], status: 403);
    await error;
    expect(service.requests.map((request) => request[#parentId]), ['gone']);
  });

  test('preview ignores an older response after an account switch', () async {
    final service = _Service();
    final container = _container(service, [_preset()]);
    addTearDown(container.dispose);
    final provider = homeSavedFilterPreviewProvider('animation');
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(subscription.close);
    final old = container.read(provider.future);
    unawaited(old.then<void>((_) {}, onError: (Object _) {}));

    (container.read(userProvider.notifier) as _User).userState = _account('account-b', [_preset()]);
    await container.pump();
    final newPreview = container.read(provider.future);
    service.respond(1, ['account-b-item']);
    expect((await newPreview).single.id, 'account-b-item');
    service.respond(0, ['account-a-item']);
    await _nextTurn();

    expect(container.read(provider).requireValue.single.id, 'account-b-item');
  });

  final parents = List.generate(20, (n) => 'library-${n.toString().padLeft(2, '0')}');

  final previewPin = homeSavedFilterPreviewProvider('animation');

  ProviderContainer mount(_Service service, List<LibraryFiltersModel> filters) {
    final container = _container(service, filters);
    addTearDown(container.dispose);
    container.listen(previewPin, (_, _) {});
    return container;
  }

  test('three equivalent home rows share reads and cap concurrent requests across libraries', () async {
    final service = _Service();
    final rows = [
      for (final id in ['first', 'copy', 'last'])
        _preset(
          id: id,
          parents: [...parents, parents.first],
        ).copyWith(filter: _filter.copyWith(tags: {..._filter.tags})),
    ];
    final container = _container(service, rows);
    addTearDown(container.dispose);
    final results = [
      for (final row in rows) container.listen(homeSavedFilterPreviewProvider(row.id).future, (_, _) {}).read(),
    ];
    int peak = 0;
    for (var i = 0; i < service.requests.length; i++) {
      final active = service.replies.where((r) => !r.isCompleted).length;
      if (active > peak) peak = active;
      final parent = service.requests[i][#parentId] as String;
      service.respond(i, [parent, parent]);
      await _nextTurn();
    }
    expect(peak, inInclusiveRange(2, 6));
    expect(service.requests.map((r) => r[#parentId]), unorderedEquals(parents));
    for (final result in results) {
      expect((await result).map((item) => item.id), orderedEquals(parents.take(homeSavedFilterPreviewLimit)));
    }
  });

  test('different queries and random rows do not change each other', () async {
    final service = _Service();
    final rows = [
      _preset(id: 'base'),
      _preset(id: 'other').copyWith(filter: _filter.copyWith(searchQuery: 'keyword')),
      for (final id in ['random1', 'random2'])
        _preset(id: id).copyWith(filter: _filter.copyWith(sortingOption: SortingOptions.random)),
    ];
    final container = _container(service, rows);
    addTearDown(container.dispose);
    final results = [
      for (final row in rows) container.listen(homeSavedFilterPreviewProvider(row.id).future, (_, _) {}).read(),
    ];
    expect(service.requests, hasLength(rows.length));
    expect(service.requests[1][#searchTerm], 'keyword');
    expect(service.requests.last[#sortBy], SortingOptions.random.toSortBy);
    for (var i = 0; i < rows.length; i++) {
      service.respond(i, [rows[i].id]);
      expect((await results[i]).single.id, rows[i].id);
    }
  });

  test('pending rows are abandoned when the last listener goes away', () async {
    final service = _Service();
    final container = _container(service, [_preset(parents: parents)]);
    addTearDown(container.dispose);
    final sub = container.listen(homeSavedFilterPreviewProvider('animation'), (_, _) {});
    sub.close();
    await container.pump();
    final sent = service.requests.length;
    for (var i = 0; i < sent; i++) {
      service.respond(i, ['late']);
    }
    await _nextTurn();
    expect(service.requests, hasLength(sent));
    expect(sent, inInclusiveRange(1, 6));
  });

  test('removing one of two equal pins keeps requests needed by the other', () async {
    final service = _Service();
    final container = _container(service, [_preset(parents: parents), _preset(id: 'copy', parents: parents)]);
    addTearDown(container.dispose);
    final first = container.listen(homeSavedFilterPreviewProvider('animation'), (_, _) {});
    final second = container.listen(homeSavedFilterPreviewProvider('copy').future, (_, _) {});
    first.close();
    await container.pump();
    for (var i = 0; i < service.requests.length; i++) {
      service.respond(i, ['same']);
      await _nextTurn();
    }
    expect(service.requests, hasLength(parents.length));
    expect((await second.read()).single.id, 'same');
  });

  test('replacement credentials get a fresh budget and never send queued old reads', () async {
    final service = _Service();
    final container = mount(service, [_preset(parents: parents)]);
    final oldCount = service.requests.length;
    final account = _account('account-a', [
      _preset(parents: [parents.first]),
    ]);
    (container.read(userProvider.notifier) as _User).userState = account.copyWith(
      credentials: account.credentials.copyWith(token: 'fixture-next'),
    );
    await container.pump();
    final fresh = container.read(previewPin.future);
    expect(service.requests, hasLength(oldCount + 1));
    service.respond(oldCount, ['new']);
    for (var i = 0; i < oldCount; i++) {
      service.respond(i, ['old']);
    }
    await _nextTurn();
    expect((await fresh).single.id, 'new');
    expect(service.requests, hasLength(oldCount + 1));
    expect(oldCount, inInclusiveRange(1, 6));
  });

  test('manual refresh supersedes a pending request even with matching filters', () async {
    final service = _Service();
    final container = mount(service, [_preset()]);
    final fresh = container.refresh(previewPin.future);
    expect(service.requests, hasLength(2));
    service.respond(1, ['new']);
    expect((await fresh).single.id, 'new');
    service.respond(0, ['old']);
    await _nextTurn();
    expect(container.read(previewPin).requireValue.single.id, 'new');
  });

  test('rows arriving during or after a refresh never rejoin the superseded read', () async {
    final service = _Service();
    final container = mount(service, [_preset(), _preset(id: 'copy'), _preset(id: 'later'), _preset(id: 'last')]);
    final copy = container.listen(homeSavedFilterPreviewProvider('copy').future, (_, _) {});
    expect(service.requests, hasLength(1));
    final fresh = container.refresh(previewPin.future);
    final later = container.listen(homeSavedFilterPreviewProvider('later').future, (_, _) {});
    expect(service.requests, hasLength(2));
    service.respond(1, ['new']);
    expect((await fresh).single.id, 'new');
    expect((await later.read()).single.id, 'new');

    final last = container.listen(homeSavedFilterPreviewProvider('last').future, (_, _) {});
    expect(service.requests, hasLength(3));
    service.respond(0, ['original']);
    service.respond(2, ['latest']);
    expect((await copy.read()).single.id, 'original');
    expect((await last.read()).single.id, 'latest');
  });

  test('connection exceptions are generic and stop the remaining requests in the failed row', () async {
    final service = _Service();
    final container = mount(service, [_preset(parents: parents)]);
    final sent = service.requests.length;
    final error = expectLater(
      container.read(previewPin.future),
      throwsA(isA<StateError>().having((e) => e.message, 'message', isNot(contains('sensitive')))),
    );
    service.replies.first.completeError(StateError('sensitive'));
    for (var i = 1; i < sent; i++) {
      service.respond(i, ['late']);
    }
    await error;
    await _nextTurn();
    expect(service.requests, hasLength(sent));
  });

  test('a changed folder policy discards the previous response before retrying', () async {
    final service = _Service();
    final filter = _preset(parents: ['library']);
    final container = mount(service, [filter]);
    (container.read(userProvider.notifier) as _User).userState = _account('account-a', [filter]).copyWith(
      policy: const UserPolicy(
        authenticationProviderId: 'fixture',
        passwordResetProviderId: 'fixture',
        enableAllFolders: false,
      ),
    );
    await container.pump();
    expect(service.requests, hasLength(2));
    final denied = expectLater(container.read(previewPin.future), throwsStateError);
    service.respond(1, [], status: 403);
    await denied;
    service.respond(0, ['inaccessible']);
    await _nextTurn();
    expect(container.read(previewPin).hasValue, isFalse);
  });

  test('a round trip between accounts discards old queued reads even before the next frame', () async {
    final service = _Service();
    final filter = _preset(parents: parents);
    final container = mount(service, [filter]);
    final sent = service.requests.length;
    final user = container.read(userProvider.notifier) as _User;
    user.userState = _account('account-b', [filter]);
    user.userState = _account('account-a', [filter]);
    for (var i = 0; i < sent; i++) {
      service.respond(i, ['late']);
    }
    await container.pump();
    expect(service.requests.length, sent * 2);
    expect(service.requests.skip(sent).map((r) => r[#parentId]), orderedEquals(parents.take(sent)));
    final fresh = container.read(previewPin.future);
    for (var i = sent; i < service.requests.length; i++) {
      service.respond(i, ['current']);
      await _nextTurn();
    }
    expect((await fresh).single.id, 'current');
    expect(service.requests.length, sent + parents.length);
  });

  test('logout abandons queued parents and returns no late posters', () async {
    final service = _Service();
    final container = mount(service, [_preset(parents: parents)]);
    final sent = service.requests.length;
    (container.read(userProvider.notifier) as _User).userState = null;
    for (var i = 0; i < sent; i++) {
      service.respond(i, ['private']);
    }
    await container.pump();
    expect(await container.read(previewPin.future), isEmpty);
    expect(service.requests, hasLength(sent));
  });

  test('one denied source leaves overlapping rows usable and never widens scope', () async {
    final service = _Service();
    final container = _container(service, [
      _preset(parents: ['restricted', 'shared']),
      _preset(id: 'other', parents: ['shared', 'separate']),
    ]);
    addTearDown(container.dispose);
    final denied = container.listen(homeSavedFilterPreviewProvider('animation').future, (_, _) {});
    final other = container.listen(homeSavedFilterPreviewProvider('other').future, (_, _) {});
    expect(service.requests.map((r) => r[#parentId]), ['restricted', 'shared', 'separate']);
    final error = expectLater(denied.read(), throwsStateError);
    service.respond(0, [], status: 403);
    await error;
    service.respond(1, ['a']);
    service.respond(2, ['b']);
    expect((await other.read()).map((item) => item.id), ['a', 'b']);
  });

  test('a forbidden parent fails a row without waiting for other parents or swallowing retry', () async {
    final service = _Service();
    final container = mount(service, [_preset(parents: parents)]);
    final error = expectLater(container.read(previewPin.future), throwsStateError);
    service.respond(0, [], status: 403);
    await _nextTurn();
    final failed = container.read(previewPin).hasError;
    final failedCount = service.requests.length;
    for (var i = 1; i < failedCount; i++) {
      service.respond(i, ['old']);
    }
    await error;
    expect(failed, isTrue);
    expect(service.requests, hasLength(failedCount));
    final retry = container.refresh(previewPin.future);
    for (var i = failedCount; i < service.requests.length; i++) {
      service.respond(i, ['fresh']);
      await _nextTurn();
    }
    expect((await retry).single.id, 'fresh');
    expect(service.requests.length, failedCount + parents.length);
  });

  test('opening a global saved filter preserves its rules with an empty keyword', () async {
    final service = _Service();
    final container = _container(service, [_preset()]);
    addTearDown(container.dispose);
    final provider = librarySearchProvider(const ValueKey('explicit-saved-filter'));
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(subscription.close);

    final load = container.read(provider.notifier).initRefresh(parentIds: [], filters: _filter, savedFilter: true);
    await _nextTurn();
    expect(service.requests.single[#parentId], isNull);
    expect(service.requests.single[#officialRatings], ['PG']);
    expect(service.requests.single[#tags], ['Animation']);
    expect(service.requests.single[#filters], [ItemFilter.isunplayed]);
    service.respond(0, ['matched']);
    await load;

    expect(container.read(provider).posters.single.id, 'matched');
  });
}
