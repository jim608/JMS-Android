import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/home_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/library_filters_model.dart';
import 'package:jms/models/settings/home_settings_model.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/models/views_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/dashboard_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/pending_items_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/views_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _PendingService implements JellyService {
  final resumes = <Completer<Response<BaseItemDtoQueryResult>>>[];
  final next = <Completer<Response<BaseItemDtoQueryResult>>>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final List<Completer<Response<BaseItemDtoQueryResult>>> queue;
    switch (invocation.memberName) {
      case #usersUserIdItemsResumeGet:
        queue = resumes;
      case #showsNextUpGet:
        queue = next;
      default:
        throw UnsupportedError('Unexpected service operation ${invocation.memberName}');
    }
    final request = Completer<Response<BaseItemDtoQueryResult>>();
    queue.add(request);
    return request.future;
  }
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;

  @override
  JellyService build() => service;
}

class _Views extends ViewsNotifier {
  _Views(super.ref) {
    final movies = ViewModel(
      name: 'Synthetic movies',
      id: 'movies',
      serverId: 'synthetic-server',
      dateCreated: DateTime.utc(2026),
      canDelete: false,
      canDownload: false,
      parentId: '',
      collectionType: CollectionType.movies,
      playAccess: PlayAccess.full,
      recentlyAdded: [_item('first'), _item('old-video'), _item('last')],
      imageData: null,
      childCount: 0,
      path: null,
    );
    final hidden = movies.copyWith(id: 'hidden', playAccess: PlayAccess.none, recentlyAdded: [_item('hidden-item')]);
    state = ViewsModel(views: [hidden, movies], dashboardViews: [movies]);
  }
}

class _SeededDashboard extends DashboardNotifier {
  _SeededDashboard(super.ref, HomeModel initial) {
    state = initial;
  }
}

MovieModel _item(String id) => MovieModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.movie), null);

Response<BaseItemDtoQueryResult> _response(String id) => Response(
      http.Response('', 200),
      BaseItemDtoQueryResult(items: [BaseItemDto(id: id, name: id, type: BaseItemKind.movie)]),
    );

Future<void> _nextTurn() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _PendingService service;
  late ProviderContainer container;
  late HomeModel initial;
  late StreamController<JellyfinWebSocketEvent> events;

  setUp(() {
    service = _PendingService();
    events = StreamController.broadcast(sync: true);
    addTearDown(events.close);
    initial = HomeModel(
      resumeVideo: [_item('old-video')],
      resumeAudio: [_item('old-audio')],
      resumeBooks: [_item('old-book')],
      activePrograms: [_item('old-program')],
      nextUp: [_item('old-next')],
      dashboardFilters: [
        DashboardFilterModel(
          filter: LibraryFiltersModel(id: 'saved', name: 'Saved', isFavourite: false),
          items: [_item('first'), _item('old-video'), _item('old-video'), _item('last')],
        ),
      ],
    );
    container = ProviderContainer(overrides: [
      jellyApiProvider.overrideWith(() => _Api(service)),
      jellyfinWebSocketProvider.overrideWith((_) => events.stream),
      viewsProvider.overrideWith((ref) => _Views(ref)),
      dashboardProvider.overrideWith((ref) => _SeededDashboard(ref, initial)),
    ]);
    addTearDown(container.dispose);
  });

  test('unrelated changes and progress from another user publish no dashboard or library rows', () async {
    var writes = 0;
    container.listen(viewsProvider, (_, _) => writes++);
    container.listen(dashboardProvider, (_, _) => writes++);
    events.add(JellyfinUserDataChanged(userId: 'other', items: const [UserItemDataDto(itemId: 'old-video')]));
    events.add(JellyfinUserDataChanged(userId: null, items: const [UserItemDataDto(itemId: 'unknown')]));
    events.add(JellyfinLibraryChanged(addedIds: {}, updatedIds: {'unknown'}, removedIds: {'other'}));
    await _nextTurn();
    expect(writes, 0);
    expect(container.read(dashboardProvider), same(initial));
  });

  test('only visible updates are requested once, in event order, after applying removals', () async {
    final requested = <String>[];
    container.listen(dashboardProvider, (_, _) {});
    container.listen(pendingItemsProvider, (_, ids) => requested.addAll(ids));
    final views = container.read(viewsProvider);
    events.add(JellyfinLibraryChanged(
      addedIds: {},
      updatedIds: {'hidden-item', 'old-next', 'last', 'old-video', 'unknown'},
      removedIds: {'old-next'},
    ));
    await _nextTurn();
    expect(requested, ['last', 'old-video']);
    expect(container.read(dashboardProvider).nextUp, isEmpty);
    expect(container.read(viewsProvider), same(views));
  });

  test('removing from a hidden library retains access and leaves visible views untouched', () async {
    container.listen(dashboardProvider, (_, _) {});
    final views = container.read(viewsProvider);
    events.add(JellyfinLibraryChanged(addedIds: {}, updatedIds: {}, removedIds: {'hidden-item'}));
    await _nextTurn();
    final remaining = container.read(viewsProvider);
    expect(remaining.views.first.recentlyAdded, isEmpty);
    expect(remaining.views.first.playAccess, PlayAccess.none);
    expect(remaining.dashboardViews, same(views.dashboardViews));
    expect(container.read(dashboardProvider), same(initial));
  });

  test('progress and removal touch only matching rows, retaining duplicates, order and exclusions', () async {
    container.listen(dashboardProvider, (_, _) {});
    final views = container.read(viewsProvider);
    events
        .add(JellyfinUserDataChanged(userId: null, items: const [UserItemDataDto(itemId: 'old-video', played: true)]));
    await _nextTurn();
    final updated = container.read(dashboardProvider);
    expect(updated.resumeVideo.single.userData.played, isTrue);
    expect(updated.resumeAudio, same(initial.resumeAudio));
    expect(updated.dashboardFilters.single.items.map((item) => item.userData.played), [false, true, true, false]);
    final recents = container.read(viewsProvider);
    expect(recents.views.first, same(views.views.first));
    expect(recents.views.last, same(recents.dashboardViews.single));
    expect(recents.dashboardViews.single.recentlyAdded[1].userData.played, isTrue);
    expect(recents.views.last.recentlyAdded[1].userData.played, isTrue);

    events.add(JellyfinLibraryChanged(addedIds: {}, updatedIds: {}, removedIds: {'old-video', 'old-program'}));
    await _nextTurn();
    final removed = container.read(dashboardProvider);
    expect(removed.resumeVideo, isEmpty);
    expect(removed.activePrograms, isEmpty);
    expect(removed.resumeBooks, same(initial.resumeBooks));
    expect(removed.nextUp, same(initial.nextUp));
    expect(removed.dashboardFilters.single.items.map((item) => item.id), ['first', 'last']);
    final remaining = container.read(viewsProvider);
    expect(remaining.views.first, same(views.views.first));
    expect(remaining.dashboardViews.single.recentlyAdded.map((item) => item.id), ['first', 'last']);
    expect(remaining.views.last.recentlyAdded.map((item) => item.id), ['first', 'last']);
  });

  testWidgets('progress outside the current rows still schedules the debounced resume refresh', (tester) async {
    initial = initial.copyWith(loadedSections: {DashboardSorting.nextUp});
    container.listen(dashboardProvider, (_, _) {});
    events.add(JellyfinUserDataChanged(userId: null, items: const [UserItemDataDto(itemId: 'started')]));
    await tester.pump();
    expect(service.resumes, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(service.resumes, hasLength(1));
    service.resumes.single.completeError(StateError('synthetic failure'));
    await tester.pump();
  });

  test('late-stage failure releases loading, preserves every old row and allows retry', () async {
    final notifier = container.read(dashboardProvider.notifier);
    final request = notifier.fetchNextUpAndResume();
    expect(container.read(dashboardProvider).loading, isTrue);
    service.resumes.single.complete(_response('partial-video'));
    await _nextTurn();
    final failure = StateError('synthetic next-up failure');
    final failed = expectLater(request, throwsA(same(failure)));
    service.next.single.completeError(failure);
    await failed;

    final retained = container.read(dashboardProvider);
    expect(retained.loading, isFalse);
    expect(retained.resumeVideo, same(initial.resumeVideo));
    expect(retained.resumeAudio, same(initial.resumeAudio));
    expect(retained.resumeBooks, same(initial.resumeBooks));
    expect(retained.activePrograms, same(initial.activePrograms));
    expect(retained.nextUp, same(initial.nextUp));

    final retry = notifier.fetchNextUpAndResume();
    expect(service.resumes, hasLength(2));
    service.resumes.last.complete(_response('fresh-video'));
    await _nextTurn();
    service.next.last.complete(_response('fresh-next'));
    await retry;
    expect(container.read(dashboardProvider).loading, isFalse);
    expect(container.read(dashboardProvider).resumeVideo.single.id, 'fresh-video');
    expect(container.read(dashboardProvider).nextUp.single.id, 'fresh-next');
  });

  test('concurrent refresh is suppressed and a first-request failure permits retry', () async {
    final notifier = container.read(dashboardProvider.notifier);
    final request = notifier.fetchNextUpAndResume();
    await notifier.fetchNextUpAndResume();
    expect(service.resumes, hasLength(1));
    final failure = StateError('synthetic resume failure');
    final failed = expectLater(request, throwsA(same(failure)));
    service.resumes.single.completeError(failure);
    await failed;
    expect(container.read(dashboardProvider).loading, isFalse);

    final retry = notifier.fetchNextUpAndResume();
    expect(service.resumes, hasLength(2));
    service.resumes.last.complete(_response('retry-video'));
    await _nextTurn();
    service.next.single.complete(_response('retry-next'));
    await retry;
    expect(container.read(dashboardProvider).loading, isFalse);
  });

  test('clear invalidates an old success without publishing rows or unlocking a newer refresh', () async {
    final notifier = container.read(dashboardProvider.notifier);
    final older = notifier.fetchNextUpAndResume();
    notifier.clear();
    final newer = notifier.fetchNextUpAndResume();
    expect(service.resumes, hasLength(2));
    service.resumes.first.complete(_response('old-account-video'));
    await _nextTurn();
    expect(service.next, isEmpty);
    await older;
    expect(container.read(dashboardProvider).resumeVideo, isEmpty);
    expect(container.read(dashboardProvider).loading, isTrue);
    await notifier.fetchNextUpAndResume();
    expect(service.resumes, hasLength(2));

    service.resumes.last.complete(_response('new-account-video'));
    await _nextTurn();
    service.next.single.complete(_response('new-account-next'));
    await newer;
    expect(container.read(dashboardProvider).resumeVideo.single.id, 'new-account-video');
    expect(container.read(dashboardProvider).nextUp.single.id, 'new-account-next');
    expect(container.read(dashboardProvider).loading, isFalse);
  });

  test('failure from before clear cannot release a newer refresh loading flag', () async {
    final notifier = container.read(dashboardProvider.notifier);
    final older = notifier.fetchNextUpAndResume();
    notifier.clear();
    final newer = notifier.fetchNextUpAndResume();
    final failure = StateError('synthetic retired request failure');
    final failed = expectLater(older, throwsA(same(failure)));
    service.resumes.first.completeError(failure);
    await failed;
    expect(container.read(dashboardProvider).loading, isTrue);
    await notifier.fetchNextUpAndResume();
    expect(service.resumes, hasLength(2));

    service.resumes.last.complete(_response('current-video'));
    await _nextTurn();
    service.next.single.complete(_response('current-next'));
    await newer;
    expect(container.read(dashboardProvider).loading, isFalse);
  });

  test('clear during final request leaves cleared rows empty when it completes', () async {
    final notifier = container.read(dashboardProvider.notifier);
    final request = notifier.fetchNextUpAndResume();
    service.resumes.single.complete(_response('retired-video'));
    await _nextTurn();
    notifier.clear();
    service.next.single.complete(_response('retired-next'));
    await request;
    expect(container.read(dashboardProvider).resumeVideo, isEmpty);
    expect(container.read(dashboardProvider).nextUp, isEmpty);
    expect(container.read(dashboardProvider).loading, isFalse);
  });

  test('disposing the provider while pending starts no follow-up requests or state writes', () async {
    final request = container.read(dashboardProvider.notifier).fetchNextUpAndResume();
    container.dispose();
    service.resumes.single.complete(_response('disposed-video'));
    await expectLater(request, completes);
    expect(service.next, isEmpty);
  });

  test('clear from a loading observer retires refresh before any request starts', () async {
    final notifier = container.read(dashboardProvider.notifier);
    final subscription = container.listen(dashboardProvider, (previous, next) {
      if (next.loading) notifier.clear();
    });
    addTearDown(subscription.close);
    final request = notifier.fetchNextUpAndResume();
    expect(service.resumes, isEmpty);
    expect(service.next, isEmpty);
    await request;
    expect(container.read(dashboardProvider).loading, isFalse);
    expect(container.read(dashboardProvider).resumeVideo, isEmpty);
  });

  test('a dependency exception before the first await also releases loading', () async {
    final failure = StateError('synthetic unavailable views');
    final failingContainer = ProviderContainer(overrides: [
      jellyApiProvider.overrideWith(() => _Api(service)),
      jellyfinWebSocketProvider.overrideWith((_) => const Stream.empty()),
      viewsProvider.overrideWith((ref) => throw failure),
    ]);
    addTearDown(failingContainer.dispose);
    await expectLater(
      failingContainer.read(dashboardProvider.notifier).fetchNextUpAndResume(),
      throwsA(isA<ProviderException>().having((error) => error.exception, 'cause', same(failure))),
    );
    expect(failingContainer.read(dashboardProvider).loading, isFalse);
    expect(service.resumes, isEmpty);
    expect(service.next, isEmpty);
  });
}
