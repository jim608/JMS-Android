import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/seerr/seerr_dashboard_model.dart';
import 'package:jms/models/seerr/seerr_item_models.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/seerr/seerr_chopper_service.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/seerr/seerr_issue_models.dart';
import 'package:jms/seerr/seerr_connection.dart';
import 'package:jms/seerr/seerr_cookie_jar.dart';
import 'package:jms/seerr/seerr_session_store.dart';
import 'package:jms/util/seerr_helpers.dart';
import 'package:jms/util/request_limiter.dart';

part '../seerr/seerr_issue_service.dart';
part '../seerr/seerr_link_service.dart';

const tmbdUrl = 'https://image.tmdb.org/t/p/original';
const kBrowserManagedCookie = '__browser_managed__';

final _seerrMutationsProvider = Provider((ref) {
  ref.watch(userProvider.select((account) => (
        account?.id,
        account?.credentials.serverId,
        account?.seerrCredentials?.serverUrl
      )));
  return _SeerrMutations();
});

class _SeerrMutations {
  final pending = <String>{};
  final uncertain = <String>{};
  final completed = <String, Object>{};
}

typedef SeerrTitleDetails = ({SeerrDashboardPosterModel poster, SeerrTvDetails? tv, SeerrMovieDetails? movie});

extension SeerrTitleFields on SeerrTitleDetails {
  List<SeerrGenre> get genres => tv?.genres ?? movie?.genres ?? const [];
  double? get voteAverage => tv?.voteAverage ?? movie?.voteAverage;
  String? get releaseDate => tv?.firstAirDate ?? movie?.releaseDate;
  String? contentRating(SeerrUserModel? user) => SeerrHelpers.extractContentRating(
    tv?.contentRatings ?? movie?.contentRatings,
    user?.settings?.discoverRegion ?? 'US',
  );
}

class SeerrService {
  SeerrService(this.ref, this._api)
      : _mutations = ref.read(_seerrMutationsProvider);

  final Ref ref;
  final SeerrChopperService _api;
  final _SeerrMutations _mutations;
  Set<String> get _pendingMutations => _mutations.pending;
  Set<String> get _uncertainMutations => _mutations.uncertain;
  Map<String, Object> get _completedMutations => _mutations.completed;

  Future<Response<SeerrStatus>> status() => _api.getStatus();

  Future<Response<SeerrUserModel>> me() async {
    final response = await _api.getMe();
    final user = response.body;
    if (user == null) return response;
    final account = ref.read(userProvider);
    if (account?.seerrCredentials?.linkedServerId.isNotEmpty == true) {
      verifyLinkedUser(user, account!.id);
    }

    final avatar = user.avatar;
    if (avatar != null && avatar.isNotEmpty) {
      final serverUrl = ref.read(userProvider)?.seerrCredentials?.serverUrl;
      final resolvedAvatar =
          resolveServerUrl(path: avatar, serverUrl: serverUrl);

      if (resolvedAvatar != avatar) {
        return response.copyWith(body: user.copyWith(avatar: resolvedAvatar));
      }
    }

    return response;
  }

  Future<List<SeerrSonarrServer>> sonarrServers() async {
    final servers = await _api.getSonarrServers();

    List<SeerrSonarrServer> sonarrServers = [];

    if (servers.isSuccessful && servers.body?.isNotEmpty == true) {
      for (final server in servers.body!) {
        final serverSettings = await _api.getSonarrServer(server.id ?? 0);
        if (serverSettings.isSuccessful && serverSettings.body != null) {
          final response = serverSettings.body!;
          final server = response.server;
          if (server != null) {
            final updatedServer = server.copyWith(
              profiles: response.profiles,
              tags: response.tags ?? server.tags,
              rootFolders: response.rootFolders ?? server.rootFolders,
            );
            sonarrServers.add(updatedServer);
          }
        }
      }
    }

    return sonarrServers;
  }

  Future<List<SeerrRadarrServer>> radarrServers() async {
    final servers = await _api.getRadarrServers();

    List<SeerrRadarrServer> radarrServers = [];

    if (servers.isSuccessful && servers.body?.isNotEmpty == true) {
      for (final server in servers.body!) {
        final serverSettings = await _api.getRadarrServer(server.id ?? 0);
        if (serverSettings.isSuccessful && serverSettings.body != null) {
          final response = serverSettings.body!;
          final server = response.server;
          if (server != null) {
            radarrServers.add(
              server.copyWith(
                profiles: response.profiles,
                tags: response.tags ?? server.tags,
                rootFolders: response.rootFolders,
              ),
            );
          }
        }
      }
    }

    return radarrServers;
  }

  Future<SeerrRatingsResponse?> movieRatings(int movieId) async {
    final response = await _api.getMovieRatings(movieId);
    if (!response.isSuccessful) return null;
    return response.body;
  }

  Future<SeerrRtRating?> tvRatings(int tvId) async {
    final response = await _api.getTvRatings(tvId);
    if (!response.isSuccessful) return null;
    return response.body;
  }

  Future<List<SeerrUserModel>> users(
      {int? take, int? skip, String sort = 'displayname'}) async {
    final response = await _api.getUsers(take: take, skip: skip, sort: sort);
    final results = response.body?.results ?? [];
    final serverUrl = ref.read(userProvider)?.seerrCredentials?.serverUrl;

    return results.map((user) {
      final avatar = user.avatar;
      if (avatar == null || avatar.isEmpty) return user;

      final resolvedAvatar =
          resolveServerUrl(path: avatar, serverUrl: serverUrl);
      if (resolvedAvatar == avatar) return user;

      return user.copyWith(avatar: resolvedAvatar);
    }).toList(growable: false);
  }

  Future<SeerrUserQuota?> userQuota({required int userId}) async {
    final response = await _api.getUserQuota(userId);
    if (!response.isSuccessful) return null;
    return response.body;
  }

  SeerrDashboardPosterModel _posterFromDetails({
    required SeerrMediaType type,
    required int tmdbId,
    required String title,
    required String overview,
    required String? posterUrl,
    required SeerrMediaStatus? mediaStatus,
    required String? backdropUrl,
    SeerrMediaInfo? mediaInfo,
    String? jellyfinItemId,
    List<SeerrSeason>? seasons,
    Map<int, SeerrMediaStatus>? seasonStatuses,
    String? releaseYear,
    SeerrRequestStatus? requestStatus,
  }) {
    final keyPrefix =
        type == SeerrMediaType.movie ? 'tmdb_movie_$tmdbId' : 'tmdb_tv_$tmdbId';
    final id =
        type == SeerrMediaType.movie ? 'tmdb:movie:$tmdbId' : 'tmdb:tv:$tmdbId';

    return SeerrDashboardPosterModel(
      id: id,
      type: type,
      tmdbId: tmdbId,
      jellyfinItemId: jellyfinItemId,
      title: title,
      overview: overview,
      images: ImagesData(
        primary: posterUrl != null
            ? ImageData(path: posterUrl, key: '${keyPrefix}_primary')
            : null,
        backDrop: backdropUrl != null
            ? [ImageData(path: backdropUrl, key: '${keyPrefix}_backdrop')]
            : null,
      ),
      mediaStatus: mediaStatus ?? SeerrMediaStatus.unknown,
      requestStatus: requestStatus,
      seasons: seasons,
      seasonStatuses: seasonStatuses,
      mediaInfo: mediaInfo,
      releaseYear: releaseYear,
    );
  }

  SeerrDashboardPosterModel? posterFromPersonCredit(SeerrPersonCredit credit) {
    final type = credit.mediaType ??
        (credit.firstAirDate != null
            ? SeerrMediaType.tvshow
            : SeerrMediaType.movie);
    final tmdbId = credit.id ?? credit.mediaInfo?.tmdbId;
    if (tmdbId == null) return null;

    final title = type == SeerrMediaType.tvshow
        ? (credit.name ?? credit.title ?? '')
        : (credit.title ?? credit.name ?? '');
    if (title.isEmpty) return null;

    String? releaseYear;
    final dateString = type == SeerrMediaType.tvshow
        ? credit.firstAirDate
        : credit.releaseDate;
    if (dateString != null && dateString.isNotEmpty) {
      releaseYear = dateString.split('-').first;
    }

    return _posterFromDetails(
      type: type,
      tmdbId: tmdbId,
      jellyfinItemId: credit.mediaInfo?.primaryJellyfinMediaId,
      title: title,
      overview: credit.overview ?? '',
      posterUrl: resolveImageUrl(path: credit.internalPosterPath),
      backdropUrl: resolveImageUrl(
        path: credit.internalBackdropPath,
      ),
      mediaStatus: credit.mediaInfo?.mediaStatus,
      mediaInfo: credit.mediaInfo,
      releaseYear: releaseYear,
    );
  }

  final _pendingTitles = <(int, bool, String?), Future<SeerrTitleDetails?>>{};
  int _titleEpoch = 0;
  final _titleSlots = RequestLimiter(6);

  void _invalidateTitles() {
    _titleEpoch++;
    _pendingTitles.clear();
  }

  Future<SeerrDashboardPosterModel?> fetchDashboardPosterFromIds({
    int? tmdbId,
    int? tvdbId,
    String? language,
    SeerrMediaType? mediaType,
  }) async {
    if (tmdbId == null) return null;
    return (await titleDetails(
      tmdbId,
      isTv: tvdbId != null || mediaType == SeerrMediaType.tvshow,
      language: language,
    ))?.poster;
  }

  // The service belongs to one authenticated source. Share only pending
  // reads. Completing a mutation invalidates reads started before the write.
  Future<SeerrTitleDetails?> titleDetails(int tmdbId, {required bool isTv, String? language}) {
    if (ref.read(offlineStateProvider)) return Future.value();
    final key = (tmdbId, isTv, language);
    final epoch = _titleEpoch;
    return _pendingTitles.putIfAbsent(
      key,
      () => _titleSlots.run<SeerrTitleDetails?>(() async {
        try {
          if (!ref.mounted || epoch != _titleEpoch || ref.read(offlineStateProvider)) return null;
          SeerrTvDetails? tv;
          SeerrMovieDetails? movie;
          if (isTv) {
            final response = await tvDetails(tvId: tmdbId, language: language);
            if (!response.isSuccessful || response.body == null) return null;
            tv = response.body;
          } else {
            final response = await movieDetails(tmdbId: tmdbId, language: language);
            if (!response.isSuccessful || response.body == null) return null;
            movie = response.body;
          }
          if (!ref.mounted || epoch != _titleEpoch) return null;
          final responseId = tv?.id ?? movie?.id;
          if (responseId != null && responseId != tmdbId) return null;
          final info = tv?.mediaInfo ?? movie?.mediaInfo;
          final date = tv?.firstAirDate ?? movie?.releaseDate;
          final statuses = tv == null ? null : SeerrHelpers.buildSeasonStatusMap(tv);
          final poster = _posterFromDetails(
            type: isTv ? SeerrMediaType.tvshow : SeerrMediaType.movie,
            tmdbId: tmdbId,
            jellyfinItemId: info?.primaryJellyfinMediaId,
            title: tv?.name ?? movie?.title ?? '',
            overview: tv?.overview ?? movie?.overview ?? '',
            posterUrl: tv?.posterUrl ?? movie?.posterUrl,
            backdropUrl: tv?.backdropUrl ?? movie?.backdropUrl,
            mediaStatus: info?.mediaStatus,
            seasons: tv?.seasons,
            seasonStatuses: statuses?.isNotEmpty == true ? statuses : null,
            mediaInfo: info,
            releaseYear: date == null || date.isEmpty ? null : date.split('-').first,
          );
          return (poster: poster, tv: tv, movie: movie);
        } finally {
          if (epoch == _titleEpoch) _pendingTitles.remove(key);
        }
      }),
    );
  }

  Future<Response<SeerrMovieDetails>> movieDetails(
      {required int tmdbId, String? language}) {
    return _api.getMovieDetails(tmdbId, language: language);
  }

  Future<Response<SeerrTvDetails>> tvDetails(
      {required int tvId, String? language}) {
    return _api.getTvDetails(tvId, language: language);
  }

  Future<Response<SeerrSeasonDetails>> seasonDetails({
    required int tvId,
    required int seasonNumber,
    String? language,
  }) {
    return _api.getSeasonDetails(tvId, seasonNumber, language: language);
  }

  Future<Response<SeerrCombinedCreditsResponse>> personCombinedCredits({
    required int personId,
    String? language,
  }) {
    return _api.getPersonCombinedCredits(personId, language: language);
  }

  Future<Response<SeerrRequestsResponse>> listRequests({
    int? take,
    int? skip,
    RequestFilter? filter,
    RequestSort? sort,
    SortDirection? sortDirection,
    int? requestedBy,
  }) async {
    return _api.getRequests(
      take: take,
      skip: skip,
      filter: filter?.value,
      sort: sort?.value,
      sortDirection: sortDirection?.value,
      requestedBy: requestedBy,
    );
  }

  Future<Response<SeerrMediaResponse>> media({
    int? take,
    int? skip,
    MediaFilter? filter,
    MediaSort? sort,
  }) {
    return _api.getMedia(
      take: take,
      skip: skip,
      filter: filter?.value,
      sort: sort?.value,
    );
  }

  List<SeerrDashboardPosterModel> _posters(Response<SeerrDiscoverResponse> response) {
    final results = response.body?.results ?? const <SeerrDiscoverItem>[];
    return results
        .map(_posterFromDiscoverItem)
        .whereType<SeerrDashboardPosterModel>()
        .toList(growable: false);
  }

  Future<List<SeerrDashboardPosterModel>> discoverTrending(
      {int? page, String? language}) async {
    final response =
        await _api.getDiscoverTrending(page: page, language: language);
    return _posters(response);
  }

  SeerrMediaType? _resolveMediaType(SeerrDiscoverItem item) {
    switch (item.mediaType) {
      case SeerrMediaType.movie:
        return SeerrMediaType.movie;
      case SeerrMediaType.tvshow:
        return SeerrMediaType.tvshow;
      case SeerrMediaType.person:
        return null;
      case null:
        if (item.mediaInfo?.tvdbId != null) {
          return SeerrMediaType.tvshow;
        } else if (item.mediaInfo?.tmdbId != null) {
          return SeerrMediaType.movie;
        }
        return null;
    }
  }

  SeerrDashboardPosterModel? _posterFromDiscoverItem(SeerrDiscoverItem item) {
    final type = _resolveMediaType(item);
    if (type == null) return null;

    final tmdbId = item.id ?? item.mediaInfo?.tmdbId ?? 0;
    final title = type == SeerrMediaType.tvshow
        ? (item.name ?? item.originalName ?? item.title ?? '')
        : (item.title ?? item.originalTitle ?? item.name ?? '');

    String? releaseYear;
    final dateString =
        type == SeerrMediaType.tvshow ? item.firstAirDate : item.releaseDate;
    if (dateString != null && dateString.isNotEmpty) {
      releaseYear = dateString.split('-').first;
    }

    return _posterFromDetails(
      type: type,
      tmdbId: tmdbId,
      jellyfinItemId: item.mediaInfo?.primaryJellyfinMediaId,
      title: title,
      overview: item.overview ?? '',
      posterUrl: item.posterUrl,
      backdropUrl: item.backdropUrl,
      mediaStatus: item.mediaInfo?.status != null
          ? SeerrMediaStatus.fromRaw(item.mediaInfo?.status)
          : null,
      mediaInfo: item.mediaInfo,
      releaseYear: releaseYear,
    );
  }

  Future<List<SeerrDashboardPosterModel>> discoverPopularMovies(
      {int? page, String? language}) async {
    final response = await _api.getDiscoverMovies(
      page: page,
      language: language,
      sortBy: SeerrSortBy.popularityDesc
          .valueForMode(SeerrSearchMode.discoverMovies),
    );
    return _posters(response);
  }

  Future<List<SeerrDashboardPosterModel>> discoverPopularSeries(
      {int? page, String? language}) async {
    final response = await _api.getDiscoverTv(
      page: page,
      language: language,
      sortBy:
          SeerrSortBy.popularityDesc.valueForMode(SeerrSearchMode.discoverTv),
    );
    return _posters(response);
  }

  Future<List<SeerrDashboardPosterModel>> discoverExpectedMovies(
      {int? page, String? language}) async {
    final response =
        await _api.getDiscoverMoviesUpcoming(page: page, language: language);
    return _posters(response);
  }

  Future<List<SeerrDashboardPosterModel>> discoverExpectedSeries(
      {int? page, String? language}) async {
    final response =
        await _api.getDiscoverTvUpcoming(page: page, language: language);
    return _posters(response);
  }

  Future<List<SeerrDashboardPosterModel>> discoverRelatedMovies({
    required int tmdbId,
    String? language,
  }) async {
    final response = await _api.getMovieSimilar(tmdbId, language: language);
    return _posters(response);
  }

  Future<List<SeerrDashboardPosterModel>> discoverRelatedSeries({
    required int tmdbId,
    String? language,
  }) async {
    final isOffline = ref.read(offlineStateProvider);
    if (isOffline) return [];
    final response = await _api.getTvSimilar(tmdbId, language: language);
    return _posters(response);
  }

  Future<List<SeerrDashboardPosterModel>> discoverRecommendedMovies({
    required int tmdbId,
    String? language,
  }) async {
    final isOffline = ref.read(offlineStateProvider);
    if (isOffline) return [];
    final response =
        await _api.getMovieRecommendations(tmdbId, language: language);
    return _posters(response);
  }

  Future<List<SeerrDashboardPosterModel>> discoverRecommendedSeries({
    required int tmdbId,
    String? language,
  }) async {
    final isOffline = ref.read(offlineStateProvider);
    if (isOffline) return [];
    final response =
        await _api.getTvRecommendations(tmdbId, language: language);
    return _posters(response);
  }

  Future<Response<SeerrRequestsResponse>> myRequests({
    int? take,
    int? skip,
  }) async {
    final meResponse = await me();
    if (!meResponse.isSuccessful) {
      return Response(
        meResponse.base,
        null,
        error: meResponse.error ?? 'Failed to fetch Seerr user',
      );
    }
    final userId = meResponse.body?.id;
    if (userId == null) {
      return Response(
        meResponse.base,
        null,
        error: 'No user id returned by Seerr',
      );
    }

    return _api.getUserRequests(userId, take: take, skip: skip);
  }

  Future<Response<SeerrMediaRequest>> requestMovie({
    required int tmdbId,
    bool? is4k,
    int? userId,
    int? serverId,
    int? profileId,
    String? rootFolder,
    List<int>? tags,
  }) {
    return _submitSeerrRequest(
      SeerrCreateRequestBody(
        mediaType: 'movie',
        mediaId: tmdbId,
        is4k: is4k ?? false,
        userId: userId,
        serverId: serverId,
        profileId: profileId,
        rootFolder: rootFolder,
        tags: tags?.isEmpty == true ? null : tags,
      ),
    ).whenComplete(_invalidateTitles);
  }

  Future<Response<SeerrMediaRequest>> requestSeries({
    required int tmdbId,
    bool? is4k,
    List<int>? seasons,
    int? userId,
    int? serverId,
    int? profileId,
    String? rootFolder,
    List<int>? tags,
  }) {
    return _submitSeerrRequest(
      SeerrCreateRequestBody(
        mediaType: 'tv',
        mediaId: tmdbId,
        is4k: is4k ?? false,
        seasons: seasons?.isEmpty == true ? null : seasons,
        userId: userId,
        serverId: serverId,
        profileId: profileId,
        rootFolder: rootFolder,
        tags: tags?.isEmpty == true ? null : tags,
      ),
    ).whenComplete(_invalidateTitles);
  }

  Future<Response<SeerrMediaRequest>> approveRequest({required int requestId}) {
    return _api.approveRequest(requestId).whenComplete(_invalidateTitles);
  }

  Future<Response<dynamic>> deleteRequest({required int requestId}) {
    return _api.deleteRequest(requestId).whenComplete(_invalidateTitles);
  }

  Future<Response<dynamic>> deleteMedia({required int mediaId}) {
    return _api.deleteMedia(mediaId).whenComplete(_invalidateTitles);
  }

  Future<Response<dynamic>> deleteMediaFile(
      {required int mediaId, bool? is4k}) {
    return _api.deleteMediaFile(mediaId, is4k: is4k).whenComplete(_invalidateTitles);
  }

  Future<Response<SeerrMediaInfo>> updateMediaStatus({
    required int mediaId,
    required String status,
    Map<String, dynamic>? body,
  }) {
    return _api.updateMediaStatus(mediaId, status, body: body).whenComplete(_invalidateTitles);
  }

  Future<List<SeerrDashboardPosterModel>> searchPosters(
      {required String query, int? page, String? language}) async {
    if (query.trim().isEmpty) return const [];

    final response =
        await _api.search(query: query, page: page, language: language);
    return _posters(response);
  }

  // New API methods for genres, watch providers, and certifications
  Future<Response<List<SeerrGenre>>> getMovieGenres() => _api.getMovieGenres();

  Future<Response<List<SeerrGenre>>> getTvGenres() => _api.getTvGenres();

  Future<Response<List<SeerrWatchProvider>>> getMovieWatchProviders(
      {String? watchRegion}) {
    return _api.getMovieWatchProviders(watchRegion: watchRegion);
  }

  Future<Response<List<SeerrWatchProvider>>> getTvWatchProviders(
      {String? watchRegion}) {
    return _api.getTvWatchProviders(watchRegion: watchRegion);
  }

  Future<Response<List<SeerrWatchProviderRegion>>> getWatchProviderRegions() =>
      _api.getWatchProviderRegions();

  Future<Response<SeerrCertificationsResponse>> getMovieCertifications() =>
      _api.getMovieCertifications();

  Future<Response<SeerrCertificationsResponse>> getTvCertifications() =>
      _api.getTvCertifications();

  Future<Response<SeerrDiscoverResponse>> discoverTrendingPaged(
          {int? page, String? language}) =>
      _api.getDiscoverTrending(page: page, language: language);

  // Helper method for discover search
  Future<Response<SeerrDiscoverResponse>> discoverMovies({
    int? page,
    String? sortBy,
    String? genre,
    int? studio,
    String? primaryReleaseDateGte,
    String? primaryReleaseDateLte,
    double? voteAverageGte,
    double? voteAverageLte,
    int? withRuntimeGte,
    int? withRuntimeLte,
    String? watchRegion,
    String? watchProviders,
    String? certification,
    String? certificationCountry,
    String? certificationMode,
  }) =>
      _api.getDiscoverMovies(
        page: page,
        sortBy: sortBy,
        genre: genre,
        studio: studio,
        primaryReleaseDateGte: primaryReleaseDateGte,
        primaryReleaseDateLte: primaryReleaseDateLte,
        voteAverageGte: voteAverageGte,
        voteAverageLte: voteAverageLte,
        withRuntimeGte: withRuntimeGte,
        withRuntimeLte: withRuntimeLte,
        watchRegion: watchRegion,
        watchProviders: watchProviders,
        certification: certification,
        certificationCountry: certificationCountry,
        certificationMode: certificationMode,
      );

  Future<Response<SeerrDiscoverResponse>> discoverTv({
    int? page,
    String? sortBy,
    String? genre,
    String? firstAirDateGte,
    String? firstAirDateLte,
    double? voteAverageGte,
    double? voteAverageLte,
    String? watchRegion,
    String? watchProviders,
  }) =>
      _api.getDiscoverTv(
        page: page,
        sortBy: sortBy,
        genre: genre,
        firstAirDateGte: firstAirDateGte,
        firstAirDateLte: firstAirDateLte,
        voteAverageGte: voteAverageGte,
        voteAverageLte: voteAverageLte,
        watchRegion: watchRegion,
        watchProviders: watchProviders,
      );

  Future<Response<SeerrDiscoverResponse>> search({
    required String query,
    int? page,
    String? language,
  }) =>
      _api.search(query: query, page: page, language: language);

  Future<Response<SeerrSearchCompanyResponse>> searchCompany({
    required String query,
    int? page,
  }) =>
      _api.searchCompany(query: query, page: page);

  SeerrDashboardPosterModel? posterFromDiscoverItem(SeerrDiscoverItem item) =>
      _posterFromDiscoverItem(item);

  Future<String> authenticateLocal(
      {required String email,
      required String password,
      Map<String, String>? headers}) async {
    final response = await _api.authenticateLocal(
      SeerrAuthLocalBody(email: email, password: password),
      headers: headers,
    );
    seerrCheckStatus(response.statusCode);
    final cookie = _extractSessionCookie(response);
    if (cookie == null || cookie.isEmpty) {
      throw const SeerrFailure('invalid_response');
    }
    return cookie;
  }

  Future<String> authenticateJellyfin(
      {required String username,
      required String password,
      Map<String, String>? headers}) async {
    final response = await _authenticateJellyfin(
        username: username, password: password, headers: headers);
    return _requireSessionCookie(response, label: 'Jellyfin');
  }

  Future<void> logout() async => await _api.logout();

  Future<Response<dynamic>> _authenticateJellyfin(
      {required String username,
      required String password,
      Map<String, String>? headers}) async {
    return _api.authenticateJellyfin(
      SeerrAuthJellyfinBody(username: username, password: password),
      headers: headers,
    );
  }

  String _requireSessionCookie(Response<dynamic> response,
      {required String label}) {
    seerrCheckStatus(response.statusCode);
    final cookie = _extractSessionCookie(response);
    if (cookie == null || cookie.isEmpty) {
      throw const SeerrFailure('invalid_response');
    }
    return cookie;
  }

  String? _extractSessionCookie(Response<dynamic> response) {
    final setCookie = response.base.headers['set-cookie'];
    if (setCookie == null || setCookie.isEmpty) {
      return kIsWeb ? kBrowserManagedCookie : null;
    }
    final serverUrl = ref.read(userProvider)?.seerrCredentials?.serverUrl;
    final configuredUri = serverUrl == null ? null : Uri.tryParse(serverUrl);
    final uri = configuredUri?.hasAuthority == true
        ? configuredUri!
        : _api.client.baseUrl;
    if (!uri.hasAuthority) return null;
    return seerrSessionCookieFromHeader(setCookie, uri.host,
        secureConnection: uri.scheme == 'https');
  }
}
