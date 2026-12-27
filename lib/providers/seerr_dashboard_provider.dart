import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/models/seerr/seerr_dashboard_model.dart';
import 'package:jms/models/seerr/seerr_item_models.dart';
import 'package:jms/providers/seerr_api_provider.dart';
import 'package:jms/providers/seerr_service_provider.dart';
import 'package:jms/providers/seerr_user_provider.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/seerr/seerr_models.dart';

part 'seerr_dashboard_provider.g.dart';

@riverpod
class SeerrDashboard extends _$SeerrDashboard {
  int _generation = 0;
  Future<void>? _pending;
  @override
  SeerrDashboardModel build() {
    ref.onAccountReset(clear);
    ref.watch(seerrApiProvider);
    _pending = null;
    _generation++;
    ref.onDispose(() => _generation++);
    return const SeerrDashboardModel();
  }

  SeerrService get api => ref.read(seerrApiProvider);

  Future<void> fetchDashboard({bool refresh = false}) {
    final active = _pending;
    if (!refresh && active != null) return active;
    final generation = ++_generation;
    return _pending = _fetch(generation).whenComplete(() {
      if (generation == _generation) _pending = null;
    });
  }

  Future<void> _fetch(int generation) async {
    await ref.read(seerrUserProvider.notifier).refreshUser();
    if (generation != _generation) return;
    await Future.wait([
      fetchRecentlyAdded(),
      fetchRecentRequests(),
      fetchTrending(),
      fetchPopularMovies(),
      fetchPopularSeries(),
      fetchExpectedMovies(),
      fetchExpectedSeries(),
    ]);
  }

  Future<void> fetchRecentlyAdded() async {
    final generation = _generation;
    try {
      final user = ref.read(seerrUserProvider);
      if (user?.canViewRecent != true) {
        state = state.copyWith(recentlyAdded: const []);
        return;
      }

      final response = await api.media(
        filter: MediaFilter.allavailable,
        take: 10,
        sort: MediaSort.mediaadded,
        skip: 0,
      );

      if (!response.isSuccessful || response.body == null) {
        return;
      }

      if (generation != _generation) return;
      final media = response.body?.results ?? const <SeerrMedia>[];
      final posters = await _postersFrom(media, _posterForMedia);
      if (generation != _generation) return;
      state = state.copyWith(recentlyAdded: posters);
    } catch (_) {
      return;
    }
  }

  Future<void> fetchRecentRequests() async {
    final generation = _generation;
    try {
      final response = await api.listRequests(
        filter: RequestFilter.all,
        take: 10,
        skip: 0,
        sort: RequestSort.modified,
        sortDirection: SortDirection.desc,
      );

      if (!response.isSuccessful || response.body == null) {
        return;
      }

      if (generation != _generation) return;
      final requests = response.body?.results ?? const [];
      final items = await _postersFrom(requests, _posterForRequest);
      if (generation != _generation) return;
      state = state.copyWith(recentRequests: items);
    } catch (_) {
      return;
    }
  }

  Future<void> fetchTrending() async => _safeSet(
      () => api.discoverTrending(), (items) => state.copyWith(trending: items));

  Future<void> fetchPopularMovies() async => _safeSet(
      () => api.discoverPopularMovies(),
      (items) => state.copyWith(popularMovies: items));

  Future<void> fetchPopularSeries() async => _safeSet(
      () => api.discoverPopularSeries(),
      (items) => state.copyWith(popularSeries: items));

  Future<void> fetchExpectedMovies() async => _safeSet(
      () => api.discoverExpectedMovies(),
      (items) => state.copyWith(expectedMovies: items));

  Future<void> fetchExpectedSeries() async => _safeSet(
      () => api.discoverExpectedSeries(),
      (items) => state.copyWith(expectedSeries: items));

  Future<SeerrDashboardPosterModel?> _posterForMedia(SeerrMedia media) {
    final tv = const {'tv', 'tvshow'}.contains(media.mediaType?.toLowerCase());
    return api.fetchDashboardPosterFromIds(
      tmdbId: media.tmdbId,
      tvdbId: media.tvdbId,
      mediaType: tv ? SeerrMediaType.tvshow : null,
    );
  }

  Future<SeerrDashboardPosterModel?> _posterForRequest(SeerrMediaRequest request) async {
    final media = request.media;
    if (media == null) return null;
    final generation = _generation;
    final poster = await _posterForMedia(media);
    if (poster == null || generation != _generation) return null;

    List<int>? requestedSeasons;
    if (poster.mediaInfo?.seasons != null) {
      requestedSeasons = poster.mediaInfo!.seasons!
          .where((season) =>
              season.seasonNumber != null &&
              request.seasons?.contains(season.seasonNumber) == true)
          .map((season) => season.seasonNumber!)
          .toList();
    }

    final requestedByUser = request.requestedBy;
    SeerrUserModel? processedUser;

    if (requestedByUser != null) {
      final avatar = requestedByUser.avatar;
      if (avatar != null && avatar.isNotEmpty) {
        final serverUrl = ref.read(userProvider)?.seerrCredentials?.serverUrl;
        final resolvedAvatar =
            resolveServerUrl(path: avatar, serverUrl: serverUrl);

        processedUser = resolvedAvatar != avatar
            ? requestedByUser.copyWith(avatar: resolvedAvatar)
            : requestedByUser;
      } else {
        processedUser = requestedByUser;
      }
    }

    return poster.copyWith(
      requestedBy: processedUser,
      requestedSeasons: requestedSeasons,
    );
  }

  Future<void> _safeSet(
    Future<List<SeerrDashboardPosterModel>> Function() load,
    SeerrDashboardModel Function(List<SeerrDashboardPosterModel>) apply,
  ) async {
    final generation = _generation;
    try {
      final items = await load();
      if (generation != _generation) return;
      state = apply(items);
    } catch (_) {
      return;
    }
  }

  Future<List<SeerrDashboardPosterModel>> _postersFrom<T>(
    Iterable<T> items,
    Future<SeerrDashboardPosterModel?> Function(T item) mapper,
  ) async {
    final results = await Future.wait(items.map((item) async {
      try {
        return await mapper(item);
      } catch (_) {
        // Keep the rest of the row when a title is unavailable.
        return null;
      }
    }));
    return results
        .whereType<SeerrDashboardPosterModel>()
        .toList(growable: false);
  }

  void clear() {
    _generation++;
    _pending = null;
    state = const SeerrDashboardModel();
  }
}
