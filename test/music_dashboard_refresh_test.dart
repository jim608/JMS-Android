import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/home_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/library_filters_model.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/music_dashboard_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';

AudioModel song(String id) => AudioModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.audio), null);

class _Pending {
  _Pending(this.args);
  final Map<Symbol, dynamic> args;
  final result = Completer<Response<ServerQueryResult>>();
  void reply(List<ItemBaseModel> items, {int status = 200}) =>
      result.complete(Response(http.Response('', status), ServerQueryResult(items: items)));
}

class _Service implements JellyService {
  final calls = <_Pending>[];
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #itemsGet) throw UnsupportedError('Unexpected service operation');
    final request = _Pending(invocation.namedArguments);
    calls.add(request);
    return request.result.future;
  }

  void finish(String id, {int start = 0, int? end}) {
    for (final call in calls.getRange(start, end ?? calls.length)) {
      if (!call.result.isCompleted) call.reply([song(id)]);
    }
  }
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'Fixture',
    id: 'first',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(url: 'https://music.example.invalid'),
  );

  void select(String id, {String token = ''}) => state = state!.copyWith(
    id: id,
    credentials: state!.credentials.copyWith(token: token),
  );
}

class _Dashboard extends MusicDashboardNotifier {
  _Dashboard(super.ref);

  void seed() {
    state = MusicDashboardModel(
      recentlyAddedAlbums: [
        AlbumModel.fromBaseDto(const BaseItemDto(id: 'album', type: BaseItemKind.musicalbum), null),
      ],
      recentlyAddedSongs: [song('a'), song('b')],
      recentlyPlayedSongs: [song('b')],
      recentlyFavoritedSongs: [song('c')],
      dashboardFilters: [
        DashboardFilterModel(
          filter: LibraryFiltersModel(id: 'saved', name: 'Saved', isFavourite: false),
          items: [song('a'), song('c'), song('a')],
        ),
        DashboardFilterModel(
          filter: LibraryFiltersModel(id: 'other', name: 'Other', isFavourite: false),
          items: [song('d')],
        ),
      ],
    );
  }
}

Future<void> _nextTurn() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Service service;
  late ProviderContainer container;
  late StreamController<JellyfinWebSocketEvent> events;
  late _Dashboard dashboard;
  MusicDashboardModel read() => container.read(musicDashboardProvider);

  setUp(() {
    service = _Service();
    events = StreamController.broadcast(sync: true);
    addTearDown(events.close);
    container = ProviderContainer(
      overrides: [
        jellyApiProvider.overrideWith(() => _Api(service)),
        jellyfinWebSocketProvider.overrideWith((_) => events.stream),
        musicDashboardProvider.overrideWith((ref) => _Dashboard(ref)),
        userProvider.overrideWith(_User.new),
        serverUrlProvider.overrideWith((_) => 'https://music.example.invalid'),
      ],
    );
    addTearDown(container.dispose);
    dashboard = container.read(musicDashboardProvider.notifier) as _Dashboard;
  });

  test('queue filters agree with home, including favourite songs that have never played', () async {
    final requests = [for (final section in MusicTrackSection.values) dashboard.fetchTrackQueue(section: section)];
    service.finish('audio');
    final queues = await Future.wait(requests);
    expect(queues.map((queue) => queue.single.id), ['audio', 'audio', 'audio']);
    expect(service.calls.map((request) => request.args[#isPlayed]), [null, true, null]);
    expect(service.calls.map((request) => request.args[#isFavorite]), [null, null, true]);
    expect(service.calls.map((request) => request.args[#limit]), everyElement(200));
    expect(service.calls.first.args[#sortBy], [ItemSortBy.datecreated]);
    expect(service.calls.last.args[#sortBy], [ItemSortBy.dateplayed, ItemSortBy.datecreated]);
  });

  test('ten simultaneous silent refreshes and a pull share one request per row, then expire', () async {
    final refreshes = List.generate(10, (_) => dashboard.fetchMusicHome(silent: true));
    expect(read().loading, isFalse);
    refreshes.add(dashboard.fetchMusicHome());
    expect(read().loading, isTrue);
    var finished = false;
    refreshes.last.then((_) => finished = true);
    await _nextTurn();
    expect(finished, isFalse);
    final count = service.calls.length;
    service.finish('initial');
    await Future.wait(refreshes);
    expect(count, 7);
    expect(read().loading, isFalse);
    final next = dashboard.fetchMusicHome();
    service.finish('next');
    await next;
    expect(service.calls, hasLength(14));
    expect(read().recentlyAddedSongs.single.id, 'next');
  });

  test('a loading observer can reset the account before any request is sent', () async {
    container.listen(musicDashboardProvider, (_, next) {
      if (next.loading) dashboard.ref.resetAccountViews();
    });
    final home = dashboard.fetchMusicHome();
    final count = service.calls.length;
    service.finish('stale');
    await home;
    expect(count, 0);
    expect(read().loading, isFalse);
    expect(read().recentlyAddedSongs, isEmpty);
  });

  test('queue requests share only pending work with matching section and limit', () async {
    const section = MusicTrackSection.recentlyFavorited;
    final first = dashboard.fetchTrackQueue(section: section);
    final sameSection = dashboard.fetchTrackQueue(section: section);
    final differentLimit = dashboard.fetchTrackQueue(section: section, limit: 50);
    final otherSection = dashboard.fetchTrackQueue(section: MusicTrackSection.recentlyAdded);
    expect(service.calls, hasLength(3));
    service.finish('a');
    await Future.wait([first, sameSection, differentLimit, otherSection]);
    final after = dashboard.fetchTrackQueue(section: section);
    expect(service.calls, hasLength(4));
    service.finish('b');
    expect((await after).single.id, 'b');
  });

  for (final reconnect in [false, true]) {
    test('a previously empty music home can receive its first track (reconnect: $reconnect)', () async {
      container.listen(musicDashboardProvider, (_, _) {});
      void changed() => events.add(
        reconnect
            ? JellyfinWebSocketReconnected()
            : JellyfinLibraryChanged(addedIds: {'first'}, updatedIds: {}, removedIds: {}),
      );
      changed();
      await _nextTurn();
      expect(service.calls, isEmpty);
      final empty = dashboard.fetchMusicHome();
      for (final call in service.calls) {
        call.reply([]);
      }
      await empty;
      expect(read().recentlyAddedSongs, isEmpty);

      changed();
      await _nextTurn();
      service.finish('first');
      await _nextTurn();
      expect(read().recentlyAddedSongs.single.id, 'first');
      final count = service.calls.length;
      dashboard.clear();
      changed();
      await _nextTurn();
      expect(service.calls, hasLength(count));
    });
  }

  test('a slow row does not delay other rows or override a targeted socket refresh', () async {
    container.listen(musicDashboardProvider, (_, _) {});
    final home = dashboard.fetchMusicHome();
    final added = service.calls.singleWhere(
      (call) =>
          (call.args[#includeItemTypes] as List).single == BaseItemKind.audio &&
          call.args[#isPlayed] == null &&
          call.args[#isFavorite] == null,
    );
    final played = service.calls.singleWhere((call) => call.args[#isPlayed] == true);
    played.reply([song('played')]);
    await _nextTurn();
    expect(read().recentlyPlayedSongs.single.id, 'played');
    expect(read().loading, isTrue);
    events.add(JellyfinLibraryChanged(addedIds: {'new'}, updatedIds: {}, removedIds: {}));
    await _nextTurn();
    service.finish('new', start: 7);
    await _nextTurn();
    expect(read().recentlyAddedSongs.single.id, 'new');
    added.reply([song('old')]);
    service.finish('old');
    await home;
    expect(read().recentlyAddedSongs.single.id, 'new');
    expect(read().loading, isFalse);
  });

  test('a failed album and failed favourites keep prior rows while the other requests succeed', () async {
    dashboard.seed();
    final initial = read();
    final home = dashboard.fetchMusicHome();
    for (final call in service.calls) {
      if (call.args[#isFavorite] == true) {
        call.reply([], status: 503);
      } else if ((call.args[#includeItemTypes] as List).single == BaseItemKind.musicalbum) {
        call.result.completeError(StateError('fixture'));
      } else {
        call.reply([song('updated')]);
      }
    }
    await home;
    expect(read().recentlyAddedSongs.single.id, 'updated');
    expect(read().recentlyPlayedSongs.single.id, 'updated');
    expect(read().recentlyFavoritedSongs, same(initial.recentlyFavoritedSongs));
    expect(read().recentlyAddedAlbums, same(initial.recentlyAddedAlbums));
    expect(read().loading, isFalse);
    final next = dashboard.fetchMusicHome();
    for (final call in service.calls.skip(7)) {
      call.reply([]);
    }
    await next;
    expect(read().recentlyFavoritedSongs, isEmpty);
  });

  for (final reset in ['reset', 'account', 'server', 'credentials']) {
    test('a stale home and queue cannot replace data or reset loading after $reset', () async {
      dashboard.seed();
      final first = dashboard.fetchMusicHome();
      final queue = dashboard.fetchTrackQueue(section: MusicTrackSection.recentlyAdded);
      final count = service.calls.length;
      switch (reset) {
        case 'reset':
          dashboard.ref.resetAccountViews();
        case 'account':
          final user = container.read(userProvider.notifier) as _User;
          user.select('second');
          user.select('first');
        case 'server':
          final server = container.read(serverUrlProvider.notifier);
          server.state = 'https://other.example.invalid';
          server.state = 'https://music.example.invalid';
        case 'credentials':
          (container.read(userProvider.notifier) as _User).select('first', token: 'fixture-rotated');
      }
      expect(read().recentlyAddedSongs, isEmpty);
      final second = dashboard.fetchMusicHome();
      service.finish('old', end: count);
      await first;
      expect(read().loading, isTrue);
      expect(await queue, isEmpty);
      expect(read().recentlyAddedSongs, isEmpty);
      service.finish('new', start: count);
      await second;
      expect(read().recentlyAddedSongs.single.id, 'new');
      expect(read().loading, isFalse);
    });
  }

  test('ignores unrelated socket updates and copies only rows containing changed or removed tracks', () async {
    dashboard.seed();
    final initial = read();
    var writes = 0;
    container.listen(musicDashboardProvider, (_, _) => writes++);
    void progress(String id, {String userId = 'first'}) => events.add(
      JellyfinUserDataChanged(
        userId: userId,
        items: [UserItemDataDto(itemId: id, played: true)],
      ),
    );
    void remove(String id) => events.add(JellyfinLibraryChanged(addedIds: {}, updatedIds: {}, removedIds: {id}));
    progress('a', userId: 'second');
    progress('unrelated');
    remove('unrelated');
    await _nextTurn();
    expect(writes, 0);
    progress('a');
    await _nextTurn();
    final updated = read();
    expect(updated.recentlyAddedSongs.first.userData.played, isTrue);
    expect(updated.recentlyAddedSongs.last, same(initial.recentlyAddedSongs.last));
    expect(updated.recentlyPlayedSongs, same(initial.recentlyPlayedSongs));
    expect(updated.recentlyFavoritedSongs, same(initial.recentlyFavoritedSongs));
    expect(updated.dashboardFilters.first.items.map((item) => item.userData.played), [true, false, true]);
    expect(updated.dashboardFilters.last, same(initial.dashboardFilters.last));
    remove('a');
    await _nextTurn();
    expect(read().recentlyAddedSongs.single.id, 'b');
    expect(read().dashboardFilters.first.items.single.id, 'c');
    expect(read().dashboardFilters.last, same(initial.dashboardFilters.last));
    expect(read().recentlyPlayedSongs, same(initial.recentlyPlayedSongs));
    expect(writes, 2);
  });

  test('closing the dashboard during a refresh drops later responses', () async {
    final pending = dashboard.fetchMusicHome();
    container.invalidate(musicDashboardProvider);
    service.finish('closed');
    await pending;
    expect(read().recentlyAddedSongs, isEmpty);
  });
}
