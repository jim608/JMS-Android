import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/seerr/seerr_dashboard_model.dart';
import 'package:jms/models/seerr_credentials_model.dart';
import 'package:jms/providers/seerr_api_provider.dart';
import 'package:jms/providers/seerr_service_provider.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/items/season_model.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/items/episode_details_provider.dart';
import 'package:jms/providers/items/movies_details_provider.dart';
import 'package:jms/providers/items/season_details_provider.dart';
import 'package:jms/providers/items/series_details_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';

class _User extends User {
  @override
  AccountModel? build() => null;
  void signIn(String id, {String token = ''}) {
    state = AccountModel(
      id: id,
      name: 'Test',
      avatar: '',
      lastUsed: DateTime.utc(2026),
      credentials: CredentialsModel(serverId: 'server', token: token),
      incognitoMode: false,
    );
  }

  void reset() => ref.resetAccountViews();
  void link() => state = state!.copyWith(
    seerrCredentials: const SeerrCredentialsModel(
      serverUrl: 'https://catalogue.example.invalid/prefix',
      sessionCookie: 'fixture',
    ),
  );
}

class _DiscoveryApi extends SeerrApi {
  @override
  SeerrService build() => _Discovery();
}

class _Discovery implements SeerrService {
  SeerrDashboardPosterModel get poster => SeerrDashboardPosterModel(
    id: 'supplement',
    type: SeerrMediaType.tvshow,
    tmdbId: 321,
    title: 'Test',
    overview: '',
    images: ImagesData(),
    mediaStatus: SeerrMediaStatus.available,
    mediaInfo: SeerrMediaInfo(status: 5),
    jellyfinItemId: null,
  );
  @override
  dynamic noSuchMethod(Invocation call) {
    switch (call.memberName) {
      case #discoverRelatedMovies:
      case #discoverRelatedSeries:
        return Future<List<SeerrDashboardPosterModel>>.error(Exception('unavailable'));
      case #discoverRecommendedMovies:
      case #discoverRecommendedSeries:
        return Future<List<SeerrDashboardPosterModel>>.value([poster]);
      case #fetchDashboardPosterFromIds:
        return Future<SeerrDashboardPosterModel?>.value(poster);
      default:
        throw UnsupportedError('Unexpected discovery call ${call.memberName}');
    }
  }
}

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads() : super(SyncSettingsModel());
  final items = <String, SyncedItem>{};
  void add(ItemBaseModel item, {String user = 'first'}) {
    items[item.id] = SyncedItem(id: item.id, userId: user, itemModel: item);
  }

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => items[id];
  @override
  Future<List<SyncedItem>> getNestedChildren(SyncedItem? item) async => items.values.toList();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

const _seriesDto = dto.BaseItemDto(id: 'series', name: 'Series', type: dto.BaseItemKind.series);
const _movieDto = dto.BaseItemDto(id: 'movie', name: 'Movie', type: dto.BaseItemKind.movie);
const _seasonDto = dto.BaseItemDto(
  id: 'season',
  seriesId: 'series',
  name: 'S1',
  indexNumber: 1,
  type: dto.BaseItemKind.season,
);
final _series = SeriesModel.fromBaseDto(_seriesDto, null);
final _movie = MovieModel.fromBaseDto(_movieDto, null);
final _season = SeasonModel.fromBaseDto(_seasonDto, null);

dto.BaseItemDto _episodeDto(
  int season,
  int number, {
  bool played = false,
  bool downloadable = false,
  bool available = true,
}) => dto.BaseItemDto(
  id: 'e$season-$number',
  name: 'Episode $number',
  seriesId: 'series',
  type: dto.BaseItemKind.episode,
  parentIndexNumber: season,
  indexNumber: number,
  canDownload: downloadable,
  locationType: available ? dto.LocationType.filesystem : dto.LocationType.virtual,
  userData: dto.UserItemDataDto(played: played),
);
final _episode = EpisodeModel.fromBaseDto(_episodeDto(1, 1), null);

class _Service implements JellyService {
  final requests = <String>[];
  final hold = <String, Completer<void>>{};
  final fail = <String>{};
  final Map<String, ItemBaseModel> metadata = {
    for (final item in [_series, _movie, _season, _episode]) item.id: item,
  };
  List<dto.BaseItemDto> seasons = [
    _seasonDto,
    const dto.BaseItemDto(id: 's2', indexNumber: 2, seriesId: 'series', type: dto.BaseItemKind.season),
  ];
  List<dto.BaseItemDto> episodes = [
    _episodeDto(1, 1, downloadable: true),
    _episodeDto(1, 2, played: true),
    _episodeDto(2, 1, available: false),
    _episodeDto(2, 2),
  ];
  int? requestedSeason;
  Future<Response<T>> _respond<T>(String key, T? body) async {
    requests.add(key);
    await hold[key]?.future;
    if (fail.contains(key)) throw Exception('test failure');
    return Response<T>(http.Response('', body == null ? 404 : 200), body);
  }

  @override
  dynamic noSuchMethod(Invocation call) {
    final id = call.namedArguments[#itemId] as String?;
    switch (call.memberName) {
      case #usersUserIdItemsItemIdGet:
        return _respond<ItemBaseModel>(id!, metadata[id]);
      case #showsSeriesIdEpisodesGet:
        requestedSeason = call.namedArguments[#season] as int?;
        return _respond(
          'episodes',
          dto.BaseItemDtoQueryResult(
            items: episodes.where((e) => requestedSeason == null || e.parentIndexNumber == requestedSeason).toList(),
          ),
        );
      case #showsSeriesIdSeasonsGet:
        return _respond('seasons', dto.BaseItemDtoQueryResult(items: seasons));
      case #itemsItemIdSpecialFeaturesGet:
        return _respond<List<dto.BaseItemDto>>('features', [
          const dto.BaseItemDto(name: 'Extras', id: 'extra', type: dto.BaseItemKind.video),
        ]);
      case #itemsItemIdSimilarGet:
        return _respond('related', const dto.BaseItemDtoQueryResult(items: [_movieDto]));
      default:
        throw UnsupportedError('Unexpected service operation ${call.memberName}');
    }
  }
}

Future<void> _drain() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final series = seriesDetailsProvider('series');
  final movie = movieDetailsProvider('movie');
  final season = seasonDetailsProvider('season');
  final episode = episodeDetailsProvider(_episode.id);
  late _Service api;
  late _Downloads downloads;
  late ProviderContainer scope;
  late _User user;
  setUp(() {
    api = _Service();
    downloads = _Downloads();
    user = _User();
    scope = ProviderContainer.test(
      overrides: [
        syncProvider.overrideWith((_) => downloads),
        seerrApiProvider.overrideWith(_DiscoveryApi.new),
        jellyApiProvider.overrideWith(() => _Api(api)),
        userProvider.overrideWith(() => user),
        serverUrlProvider.overrideWith((_) => 'https://jellyfin.example.invalid'),
      ],
    );
    scope.read(userProvider);
    user.signIn('first');
    scope.listen(series, (_, _) {});
    scope.listen(movie, (_, _) {});
    scope.listen(season, (_, _) {});
    scope.listen(episode, (_, _) {});
  });
  test('series publishes ordered seasons and playable rows while optional links are pending', () async {
    final gate = api.hold['related'] = Completer();
    final notifier = scope.read(series.notifier);
    final request = notifier.fetchDetails(_series);
    await _drain();
    final early = scope.read(series)!;
    gate.complete();
    await request;
    final done = scope.read(series)!;
    expect(early.availableEpisodes, hasLength(4));
    expect(done.related.single.id, 'movie');
    expect(done.specialFeatures!.single.id, 'extra');
    expect(done.availableEpisodes!.map((e) => e.id), ['e1-1', 'e1-2', 'e2-1', 'e2-2']);
    expect(done.seasons!.map((s) => s.episodes.length), [2, 2]);
    expect(done.seasons!.map((s) => s.userData.unPlayedItemCount), [1, 1]);
    expect(done.seasons!.map((s) => s.canDownload), [true, false]);
    expect(done.canDownload, isTrue);
  });
  test('optional feature failures leave independent links and playable metadata intact', () async {
    api.fail.add('features');
    await scope.read(series.notifier).fetchDetails(_series);
    expect(scope.read(series)!.availableEpisodes, hasLength(4));
    expect(scope.read(series)!.related.single.id, 'movie');
    expect(scope.read(series)!.specialFeatures, isEmpty);
  });
  test('missing related content cannot discard successful series or movie supplements', () async {
    api.fail.add('related');
    await scope.read(series.notifier).fetchDetails(_series);
    await scope.read(movie.notifier).fetchDetails(_movie);
    expect(scope.read(series)!.availableEpisodes, hasLength(4));
    expect(scope.read(movie)!.specialFeatures.single.id, 'extra');
  });
  test('unrelated and stale episode selection is ignored without corrupting current rows', () async {
    final notifier = scope.read(series.notifier);
    notifier.updateEpisodeInfo(_episode);
    await notifier.fetchDetails(_series);
    final before = scope.read(series);
    notifier.updateEpisodeInfo(_episode.copyWith(id: 'gone'));
    expect(scope.read(series), same(before));
    final changed = _episode.copyWith(mediaStreams: MediaStreamsModel(defaultAudioStreamIndex: 3, versionStreams: []));
    notifier.updateEpisodeInfo(changed);
    final value = scope.read(series)!;
    expect(value.availableEpisodes!.first.mediaStreams, same(changed.mediaStreams));
    expect(value.seasons!.first.episodes.first.mediaStreams, same(changed.mediaStreams));
    expect(value.availableEpisodes!.first.canDownload, isTrue);
  });
  test('a movie stream chosen during supplementary loading survives late responses', () async {
    final gate = api.hold['related'] = Completer();
    final notifier = scope.read(movie.notifier);
    final request = notifier.fetchDetails(_movie);
    await _drain();
    final streams = MediaStreamsModel(defaultAudioStreamIndex: 3, versionStreams: []);
    notifier.setMediaStreamHelper(streams);
    gate.complete();
    await request;
    expect(scope.read(movie)!.mediaStreams, same(streams));
    expect(scope.read(movie)!.related.single.id, 'movie');
  });
  test('single episode requests only siblings in its own season', () async {
    await scope.read(episode.notifier).fetchDetails(_episode);
    expect(api.requestedSeason, 1);
    expect(scope.read(episode).episode?.id, _episode.id);
    expect(scope.read(episode).episodes.map((e) => e.id), ['e1-1', 'e1-2']);
  });
  test('single episode stays usable when sibling lookup fails', () async {
    api.fail.add('episodes');
    await scope.read(episode.notifier).fetchDetails(_episode);
    expect(scope.read(episode).episode?.id, _episode.id);
    expect(scope.read(episode).series?.id, 'series');
  });
  test('one unavailable Seerr strip does not block the other or the correct media link', () async {
    user.link();
    api.metadata['series'] = _series.copyWith(providerIds: {'Tmdb': '321'});
    api.metadata['movie'] = _movie.copyWith(providerIds: {'Tmdb': '321'});
    await scope.read(series.notifier).fetchDetails(_series);
    await scope.read(movie.notifier).fetchDetails(_movie);
    final show = scope.read(series)!;
    final film = scope.read(movie)!;
    expect(show.seerrRelated, isEmpty);
    expect(film.seerrRelated, isEmpty);
    expect(show.seerrRecommended.single.id, 'supplement');
    expect(film.seerrRecommended.single.id, 'supplement');
    expect(show.overview.seerrUrl, 'https://catalogue.example.invalid/prefix/tv/321');
    expect(film.overview.seerrUrl, 'https://catalogue.example.invalid/prefix/movie/321');
    expect(show.availableEpisodes, hasLength(4));
  });

  test('delayed series recommendations do not reset a stream selected on the previous result', () async {
    final notifier = scope.read(series.notifier);
    await notifier.fetchDetails(_series);
    final gate = api.hold['related'] = Completer();
    final request = notifier.fetchDetails(_series);
    await _drain();
    final changed = _episode.copyWith(mediaStreams: MediaStreamsModel(defaultAudioStreamIndex: 9, versionStreams: []));
    notifier.updateEpisodeInfo(changed);
    gate.complete();
    await request;
    expect(scope.read(series)!.availableEpisodes!.first.mediaStreams, same(changed.mediaStreams));
    expect(scope.read(series)!.related.single.id, 'movie');
  });

  test('an old stream selection from a different show cannot match by episode id alone', () async {
    final notifier = scope.read(series.notifier);
    await notifier.fetchDetails(_series);
    final active = scope.read(series)!.availableEpisodes!.first;
    notifier.updateEpisodeInfo(
      active.copyWith(
        parentId: 'different-series',
        mediaStreams: MediaStreamsModel(defaultSubStreamIndex: 15, versionStreams: []),
      ),
    );
    expect(scope.read(series)!.availableEpisodes!.first.mediaStreams, same(active.mediaStreams));
  });

  test('a refresh keeps independent stream choices across reordered episodes and clears them on sign-in', () async {
    final notifier = scope.read(series.notifier);
    await notifier.fetchDetails(_series);
    final previous = scope.read(series)!.availableEpisodes!;
    final first = previous.first.copyWith(
      mediaStreams: MediaStreamsModel(defaultSubStreamIndex: 8, versionStreams: []),
    );
    final second = previous.last.copyWith(
      mediaStreams: MediaStreamsModel(defaultAudioStreamIndex: 4, versionStreams: []),
    );
    final gate = api.hold['episodes'] = Completer();
    api.episodes = api.episodes.reversed.toList();
    final request = notifier.fetchDetails(_series);
    await _drain();
    notifier.updateEpisodeInfo(first);
    notifier.updateEpisodeInfo(second);
    gate.complete();
    await request;
    final show = scope.read(series)!;
    expect(show.availableEpisodes!.last.mediaStreams, same(first.mediaStreams));
    expect(show.availableEpisodes!.first.mediaStreams, same(second.mediaStreams));
    expect(show.seasons!.first.episodes.last.mediaStreams, same(first.mediaStreams));
    expect(show.seasons!.last.episodes.first.mediaStreams, same(second.mediaStreams));
    user.signIn('second');
    await notifier.fetchDetails(_series);
    expect(scope.read(series)!.availableEpisodes!.last.mediaStreams, isNot(same(first.mediaStreams)));
    expect(scope.read(series)!.availableEpisodes!.first.mediaStreams, isNot(same(second.mediaStreams)));
  });

  test('disposing a route during metadata lookup never issues the remaining requests', () async {
    final gate = api.hold['season'] = Completer();
    final request = scope.read(season.notifier).fetchDetails('season');
    await _drain();
    scope.invalidate(season);
    await scope.pump();
    gate.complete();
    await request;
    expect(api.requests, ['season']);
    expect(scope.read(season), isNull);
  });

  test('unknown season never requests an empty show identifier or its extras', () async {
    await scope.read(season.notifier).fetchDetails('missing');
    expect(api.requests, ['missing']);
    expect(scope.read(season), isNull);
  });
  test('season episodes become usable before a slow features request settles', () async {
    final gate = api.hold['features'] = Completer();
    final request = scope.read(season.notifier).fetchDetails('season');
    await _drain();
    final shown = scope.read(season);
    gate.complete();
    await request;
    expect(shown?.episodes.map((e) => e.id), ['e1-1', 'e1-2']);
    expect(scope.read(season)?.specialFeatures, hasLength(1));
  });

  test('a failed first episode lookup does not mark every season watched', () async {
    api.fail.add('episodes');
    await scope.read(series.notifier).fetchDetails(_series);
    expect(scope.read(series)?.seasons?.map((row) => row.userData.played), [false, false]);
  });

  test('a new id clears the previous episode until the requested one is ready', () async {
    final other = EpisodeModel.fromBaseDto(_episodeDto(2, 2), null);
    api.metadata[other.id] = other;
    final notifier = scope.read(episode.notifier);
    await notifier.fetchDetails(_episode);
    final gate = api.hold[other.id] = Completer();
    final next = notifier.fetchDetails(other);
    await _drain();
    final previous = scope.read(episode).episode;
    gate.complete();
    await next;
    expect(previous, isNull);
    expect(scope.read(episode).episode?.id, other.id);
    expect(scope.read(episode).episodes.map((e) => e.season), [2, 2]);
  });

  test('a downloaded episode remains usable when its parent is missing', () async {
    api.fail.add(_episode.id);
    downloads.add(_episode);
    await scope.read(episode.notifier).fetchDetails(_episode);
    expect(scope.read(episode).episode?.id, _episode.id);
    expect(scope.read(episode).series?.id, _series.id);
  });

  test('offline siblings stay within the signed-in account, series and season', () async {
    api.fail.add(_episode.id);
    downloads.add(_series);
    downloads.add(_episode);
    downloads.add(_episode.copyWith(id: 'foreign'), user: 'second');
    downloads.add(_episode.copyWith(id: 'other-show', parentId: 'other'));
    downloads.add(_episode.copyWith(id: 'other-season', season: 2));
    await scope.read(episode.notifier).fetchDetails(_episode);
    expect(scope.read(episode).episodes.map((e) => e.id), [_episode.id]);
    user.signIn('third');
    await scope.read(episode.notifier).fetchDetails(_episode);
    expect(scope.read(episode).episode, isNull);
  });

  test('manual season refresh coalesces overlaps and starts independent rows together', () async {
    final gate = api.hold['episodes'] = Completer();
    final notifier = scope.read(season.notifier);
    final requests = List.generate(12, (_) => notifier.fetchDetails('season'));
    await _drain();
    final calls = List.of(api.requests);
    gate.complete();
    await Future.wait(requests);
    expect(calls, unorderedEquals(['season', 'episodes', 'features']));
    expect(scope.read(season)!.episodes, hasLength(2));
    expect(scope.read(season)!.specialFeatures, hasLength(1));
    await notifier.fetchDetails('season');
    expect(api.requests, hasLength(6));
  });
  test('series refreshes share a flight, with seasons and episodes in parallel', () async {
    final gate = api.hold['seasons'] = Completer();
    final notifier = scope.read(series.notifier);
    final requests = List.generate(12, (_) => notifier.fetchDetails(_series));
    await _drain();
    final calls = List.of(api.requests);
    gate.complete();
    await Future.wait(requests);
    expect(calls.where((v) => v == 'series'), hasLength(1));
    expect(calls, contains('episodes'));
    expect(api.requests, hasLength(5));
  });
  test('account and server changes clear ready rows and block every delayed response', () async {
    final gate = api.hold['related'] = Completer();
    final requests = [
      scope.read(series.notifier).fetchDetails(_series),
      scope.read(movie.notifier).fetchDetails(_movie),
      scope.read(episode.notifier).fetchDetails(_episode),
      scope.read(season.notifier).fetchDetails(_season.id),
    ];
    await _drain();
    user.signIn('second');
    user.signIn('first');
    gate.complete();
    await Future.wait(requests);
    expect(scope.read(series), isNull);
    expect(scope.read(episode).episode, isNull);
    expect(scope.read(movie), isNull);
    expect(scope.read(season), isNull);
    await scope.read(movie.notifier).fetchDetails(_movie);
    scope.read(serverUrlProvider.notifier).state = 'https://alternate.example.invalid';
    expect(scope.read(movie), isNull);
  });
  test('token replacement blocks stale item responses before requesting more data', () async {
    final gate = api.hold['series'] = Completer();
    final request = scope.read(series.notifier).fetchDetails(_series);
    await _drain();
    user.signIn('first', token: 'replacement');
    gate.complete();
    await request;
    expect(api.requests, ['series']);
    expect(scope.read(series), isNull);
    await scope.read(series.notifier).fetchDetails(_series);
    expect(scope.read(series)!.availableEpisodes, hasLength(4));
    user.reset();
    expect(scope.read(series), isNull);
  });
}
