import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:jms/providers/connectivity_provider.dart' show offlineStateProvider;
import 'package:jms/providers/seerr/seerr_details_provider.dart';
import 'package:jms/providers/seerr/seerr_request_provider.dart';
import 'package:jms/providers/seerr_api_provider.dart';
import 'package:jms/providers/seerr_dashboard_provider.dart';
import 'package:jms/providers/seerr_link_provider.dart';
import 'package:jms/providers/seerr_user_provider.dart';
import 'package:jms/seerr/seerr_models.dart';

import 'fixtures/seerr_test_scope.dart';

class _Host extends SeerrFixture {
  final pending = <String, Completer<void>>{};
  final routes = <String>[];
  String? throwAt;

  Completer<void> hold(String path) => pending[path] = Completer<void>();
  int count(String path) => routes.where((route) => route == path).length;

  @override
  Future<http.Response> handle(http.Request call) async {
    final path = call.url.path.replaceFirst('/api/v1', '');
    routes.add(path);
    final gate = pending[path];
    if (gate != null) await gate.future;
    if (throwAt == path) throw http.ClientException('unavailable');
    if (path == '/tv/42/season/1') {
      return json({
        'episodes': [
          {'id': 1, 'name': 'Episode 1'},
        ],
      });
    }
    return super.handle(call);
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 15; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Host host;
  late ProviderContainer container;
  setUp(() async {
    host = _Host();
    await host.initializePreferences();
    container = ProviderContainer(overrides: [...host.overrides(), offlineStateProvider.overrideWithValue(false)]);
    await container.read(seerrLinkProvider.notifier).ensure(username: 'fixture', password: 'TEST_ONLY');
    container.listen(seerrApiProvider, (_, _) {});
    await _settle();
    host.calls.clear();
    host.routes.clear();
  });
  tearDown(() {
    for (final delay in host.pending.values) {
      if (!delay.isCompleted) delay.complete();
    }
    container.dispose();
    host.dispose();
  });

  test('concurrent permission reads share a request and clear invalidates the previous user', () async {
    final gate = host.hold('/auth/me');
    container.listen(seerrUserProvider, (_, _) {});
    final user = container.read(seerrUserProvider.notifier);
    final pending = List.generate(8, (_) => user.refreshUser());
    await _settle();
    user.clearUser();
    gate.complete();
    final replies = await Future.wait(pending);
    expect(replies.every((reply) => reply == null), isTrue);
    expect(container.read(seerrUserProvider), isNull);
    expect(host.count('/auth/me'), 1);
    expect((await user.refreshUser())?.id, 1);
    expect(host.count('/auth/me'), 2);
  });

  test('the old GET cannot undo a confirmed request and a new GET sees the new state', () async {
    final api = container.read(seerrApiProvider);
    final gate = host.hold('/movie/42');
    final first = api.fetchDashboardPosterFromIds(tmdbId: 42);
    await _settle();
    // Keep the original display read blocked. A write must still perform
    // its own independent preflight even if the display read is pending.
    host.pending.remove('/movie/42');
    final result = await api.requestMovie(tmdbId: 42);
    expect(result.body?.id, 10);
    final second = api.fetchDashboardPosterFromIds(tmdbId: 42);
    await _settle();
    gate.complete();
    expect(await first, isNull);
    expect((await second)?.mediaInfo?.requests?.single.id, 10);
    expect(host.count('/movie/42'), 3);
    expect(host.calls.where((call) => call.method == 'POST'), hasLength(1));
  });

  test('12 overlapping dashboard refreshes share seven rows while an explicit later refresh is fresh', () async {
    host.respond = (call) {
      final path = call.url.path;
      if (path.endsWith('/auth/me')) return host.json({...host.user, 'permissions': 67108864 | 32});
      if (path.endsWith('/media')) {
        return host.json({
          'results': [
            {'tmdbId': 42, 'mediaType': 'tv'},
          ],
        });
      }
      if (path.endsWith('/request')) {
        return host.json({
          'results': [host.request],
        });
      }
      if (path.contains('/discover/')) {
        return host.json({
          'results': [
            {'mediaType': 'person', 'id': 1, 'name': 'person'},
            {'mediaType': 'movie', 'id': 42, 'title': 'film'},
            {'mediaType': 'tv', 'id': 42, 'name': 'series'},
          ],
        });
      }
      return null;
    };
    container.listen(seerrDashboardProvider, (_, _) {});
    final dash = container.read(seerrDashboardProvider.notifier);
    final gate = host.hold('/media');
    final requests = List.generate(12, (_) => dash.fetchDashboard());
    await _settle();
    gate.complete();
    await Future.wait(requests);
    for (final path in [
      '/media',
      '/request',
      '/discover/trending',
      '/discover/movies',
      '/discover/movies/upcoming',
      '/discover/tv',
      '/discover/tv/upcoming',
    ]) {
      expect(host.count(path), 1, reason: path);
    }
    final state = container.read(seerrDashboardProvider);
    expect(state.recentlyAdded.single.title, '測試影集');
    expect(state.recentRequests.single.title, '測試影片');
    for (final row in [
      state.popularMovies,
      state.popularSeries,
      state.trending,
      state.expectedMovies,
      state.expectedSeries,
    ]) {
      expect(row.map((p) => p.title), ['film', 'series']);
    }
    await dash.fetchDashboard();
    expect(host.count('/media'), 2);
  });

  test('an incomplete poster cannot erase the rest of a row, even if one request throws', () async {
    host.throwAt = '/movie/43';
    host.respond = (call) => call.url.path.endsWith('/request')
        ? host.json({
            'results': [
              host.request,
              {
                ...host.request,
                'id': 11,
                'media': {...host.media, 'tmdbId': 43},
              },
            ],
          })
        : null;
    container.listen(seerrDashboardProvider, (_, _) {});
    await container.read(seerrDashboardProvider.notifier).fetchRecentRequests();
    final row = container.read(seerrDashboardProvider).recentRequests;
    expect(row.map((p) => p.tmdbId), [42]);
  });

  test('a large batch of distinct titles has at most six active reads and no stale queued reads', () async {
    final api = container.read(seerrApiProvider);
    host.respond = (call) => call.url.path.startsWith('/api/v1/movie/1')
        ? host.json({'id': int.parse(call.url.pathSegments.last), 'title': 'Extra'})
        : null;
    final ids = List.generate(20, (i) => i + 100);
    final gates = ids.map((id) => host.hold('/movie/$id')).toList();
    final work = ids.map((id) => api.fetchDashboardPosterFromIds(tmdbId: id)).toList();
    await _settle();
    final active = host.routes.where((p) => p.startsWith('/movie/1')).length;
    await api.requestMovie(tmdbId: 42);
    for (final gate in gates) {
      gate.complete();
    }
    await Future.wait(work);
    expect(active, inInclusiveRange(1, 6));
    expect(host.routes.where((p) => p.startsWith('/movie/1')), hasLength(active));
  });

  test('manual refresh while loading starts fresh and the first response cannot replace it', () async {
    final gate = host.hold('/request');
    container.listen(seerrDashboardProvider, (_, _) {});
    final dashboard = container.read(seerrDashboardProvider.notifier);
    final first = dashboard.fetchDashboard();
    await _settle();
    host.pending.remove('/request');
    host.requested = true;
    await dashboard.fetchDashboard(refresh: true);
    final latest = container.read(seerrDashboardProvider).recentRequests;
    expect(latest.single.tmdbId, 42);
    host.requested = false;
    gate.complete();
    await first;
    expect(container.read(seerrDashboardProvider).recentRequests.single.tmdbId, 42);
    expect(host.count('/request'), 2);
  });

  test('an offline detail keeps the supplied poster and makes no requests', () async {
    final poster = await container.read(seerrApiProvider).fetchDashboardPosterFromIds(tmdbId: 42);
    container.dispose();
    container = ProviderContainer(overrides: [...host.overrides(), offlineStateProvider.overrideWithValue(true)]);
    host.routes.clear();
    final provider = seerrDetailsProvider(tmdbId: 42, mediaType: SeerrMediaType.movie, poster: poster);
    container.listen(provider, (_, _) {});
    await _settle();
    expect(container.read(provider).poster?.title, '測試影片');
    expect(host.routes, isEmpty);
  });

  test('same titles use one in-flight GET per language and type, explicit refresh obtains new data', () async {
    final api = container.read(seerrApiProvider);
    final gate = host.hold('/tv/42');
    final posters = List.generate(
      10,
      (_) => api.fetchDashboardPosterFromIds(tmdbId: 42, tvdbId: 12, language: 'zh-TW'),
    );
    final english = api.fetchDashboardPosterFromIds(tmdbId: 42, mediaType: SeerrMediaType.tvshow, language: 'en');
    final film = await api.fetchDashboardPosterFromIds(tmdbId: 42, mediaType: SeerrMediaType.movie, language: 'en');
    expect(film?.title, '測試影片');
    gate.complete();
    expect((await english)?.title, '測試影集');
    expect((await Future.wait(posters)).every((p) => p?.seasons?.length == 2), isTrue);
    expect(host.count('/tv/42'), 2);
    expect(host.count('/movie/42'), 1);
    host.requested = true;
    final fresh = await api.fetchDashboardPosterFromIds(tmdbId: 42, mediaType: SeerrMediaType.tvshow, language: 'en');
    expect(fresh?.mediaInfo?.requests?.single.id, 10);
    expect(host.count('/tv/42'), 3);
    expect(await api.fetchDashboardPosterFromIds(tvdbId: 42), isNull);
  });

  for (final (type, path, rating) in [
    (SeerrMediaType.movie, '/movie/42', 'ratingscombined'),
    (SeerrMediaType.tvshow, '/tv/42', 'ratings'),
  ]) {
    test('detail, ratings and suggestions for $type do not block each other or refetch the title', () async {
      final gate = host.hold('$path/$rating');
      final provider = seerrDetailsProvider(tmdbId: 42, mediaType: type);
      container.listen(provider, (_, _) {});
      await _settle();
      final early = container.read(provider);
      final waiting = host.routes.toList();
      gate.complete();
      await _settle();
      final loaded = container.read(provider);
      expect(loaded.poster?.tmdbId, 42);
      expect(loaded.currentUser?.id, 1);
      expect(early.poster?.tmdbId, 42);
      expect(early.currentUser?.id, 1);
      expect(waiting, containsAll(['$path/recommendations', '$path/similar']));
      expect(host.count(path), 1);
      expect(host.count('/auth/me'), 1);
      expect(host.calls.map((call) => call.method), everyElement('GET'));

      await container.read(provider.notifier).fetch();
      expect(host.count(path), 2);
      expect(host.count('/auth/me'), 2);
    });
  }

  test('failed supplementary ratings do not suppress title, user or recommendations', () async {
    host.throwAt = '/movie/42/ratingscombined';
    final provider = seerrDetailsProvider(tmdbId: 42, mediaType: SeerrMediaType.movie);
    container.listen(provider, (_, _) {});
    await _settle();
    expect(container.read(provider).poster?.title, '測試影片');
    expect(container.read(provider).currentUser?.id, 1);
    expect(host.count('/movie/42/similar'), 1);
    expect(host.count('/movie/42/recommendations'), 1);
  });

  test('overlapping expansion of one season does not refetch episodes', () async {
    final gate = host.hold('/tv/42/season/1');
    final provider = seerrDetailsProvider(tmdbId: 42, mediaType: SeerrMediaType.tvshow);
    container.listen(provider, (_, _) {});
    await _settle();
    final details = container.read(provider.notifier);
    final first = details.toggleSeasonExpanded(1);
    await details.toggleSeasonExpanded(1);
    final third = details.toggleSeasonExpanded(1);
    await _settle();
    gate.complete();
    await Future.wait([first, third]);
    expect(host.count('/tv/42/season/1'), 1);
    expect(container.read(provider).episodesCache[1]?.single.id, 1);
    expect(container.read(provider).expandedSeasons[1], isTrue);
  });

  test('switching the request from series to movie clears old season and profile information', () async {
    final api = container.read(seerrApiProvider);
    final tv = await api.fetchDashboardPosterFromIds(tmdbId: 42, mediaType: SeerrMediaType.tvshow);
    final movie = await api.fetchDashboardPosterFromIds(tmdbId: 42, mediaType: SeerrMediaType.movie);
    container.listen(seerrRequestProvider, (_, _) {});
    final request = container.read(seerrRequestProvider.notifier);
    await request.initialize(tv!);
    request.toggleSeason(1, true);
    expect(container.read(seerrRequestProvider).selectedSeasons[1], isTrue);
    await request.initialize(movie!);
    final state = container.read(seerrRequestProvider);
    expect(state.isTv, isFalse);
    expect(state.selectedSeasons, isEmpty);
    expect(state.currentUser?.id, 1);
    expect(host.calls.map((call) => call.method), everyElement('GET'));
  });
}
