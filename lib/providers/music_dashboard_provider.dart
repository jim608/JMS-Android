import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:jms/models/home_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/library_filters_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/dashboard_filters_mixin.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/views_provider.dart';
import 'package:jms/services/playback_diagnostics.dart';

final musicDashboardProvider = StateNotifierProvider<MusicDashboardNotifier, MusicDashboardModel>((ref) {
  return MusicDashboardNotifier(ref);
});

enum MusicTrackSection { recentlyAdded, recentlyPlayed, recentlyFavorited }

class MusicDashboardModel {
  final bool loading;
  final List<PlaylistModel> playlists;
  final List<ItemBaseModel> recentlyAddedAlbums;
  final List<AudioModel> recentlyAddedSongs;
  final List<AudioModel> recentlyPlayedSongs;
  final List<ItemBaseModel> recentlyAddedArtists;
  final List<ItemBaseModel> mostPlayed;
  final List<AudioModel> recentlyFavoritedSongs;
  final List<DashboardFilterModel> dashboardFilters;

  const MusicDashboardModel({
    this.loading = false,
    this.playlists = const [],
    this.recentlyAddedAlbums = const [],
    this.recentlyAddedSongs = const [],
    this.recentlyPlayedSongs = const [],
    this.recentlyAddedArtists = const [],
    this.mostPlayed = const [],
    this.recentlyFavoritedSongs = const [],
    this.dashboardFilters = const [],
  });

  MusicDashboardModel copyWith({
    bool? loading,
    List<PlaylistModel>? playlists,
    List<ItemBaseModel>? recentlyAddedAlbums,
    List<AudioModel>? recentlyAddedSongs,
    List<AudioModel>? recentlyPlayedSongs,
    List<ItemBaseModel>? recentlyAddedArtists,
    List<ItemBaseModel>? mostPlayed,
    List<AudioModel>? recentlyFavoritedSongs,
    List<DashboardFilterModel>? dashboardFilters,
  }) {
    return MusicDashboardModel(
      loading: loading ?? this.loading,
      playlists: playlists ?? this.playlists,
      recentlyAddedAlbums: recentlyAddedAlbums ?? this.recentlyAddedAlbums,
      recentlyAddedSongs: recentlyAddedSongs ?? this.recentlyAddedSongs,
      recentlyPlayedSongs: recentlyPlayedSongs ?? this.recentlyPlayedSongs,
      recentlyAddedArtists: recentlyAddedArtists ?? this.recentlyAddedArtists,
      mostPlayed: mostPlayed ?? this.mostPlayed,
      recentlyFavoritedSongs: recentlyFavoritedSongs ?? this.recentlyFavoritedSongs,
      dashboardFilters: dashboardFilters ?? this.dashboardFilters,
    );
  }
}

enum _MusicRow {
  playlists(BaseItemKind.playlist),
  albums(BaseItemKind.musicalbum),
  added(BaseItemKind.audio, MusicTrackSection.recentlyAdded),
  artists(BaseItemKind.musicartist),
  mostPlayed(BaseItemKind.musicalbum),
  played(BaseItemKind.audio, MusicTrackSection.recentlyPlayed),
  favourites(BaseItemKind.audio, MusicTrackSection.recentlyFavorited);

  const _MusicRow(this.kind, [this.section]);
  final BaseItemKind kind;
  final MusicTrackSection? section;
}

class MusicDashboardNotifier extends StateNotifier<MusicDashboardModel>
    with DashboardFiltersMixin<MusicDashboardModel> {
  MusicDashboardNotifier(this.ref) : super(const MusicDashboardModel()) {
    ref.onAccountReset(clear);
    ref.listen(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) => clear());
    ref.listen(serverUrlProvider, (_, _) => clear());
    ref.listen(jellyfinWebSocketProvider, (previous, next) {
      next.whenData(_handleWebSocketEvent);
    });
  }

  @override
  final Ref ref;

  int _generation = 0;
  Future<void>? _home;
  bool _opened = false;
  final _queues = <(MusicTrackSection, int), Future<List<ItemBaseModel>>>{};

  bool Function() captureSession() {
    final generation = _generation;
    return () => mounted && _generation == generation;
  }

  @override
  FilterSortKey get filterSortKey => FilterSortKey.musicDashboard;

  @override
  List<DashboardFilterModel> get dashboardFilters => state.dashboardFilters;

  @override
  set dashboardFilters(List<DashboardFilterModel> filters) {
    if (filters.isEmpty && state.dashboardFilters.isEmpty) return;
    state = state.copyWith(dashboardFilters: filters);
  }

  Timer? _userDataTimer;
  bool _playedChanged = false;
  bool _favouritesChanged = false;

  void _handleWebSocketEvent(JellyfinWebSocketEvent event) {
    switch (event) {
      case JellyfinUserDataChanged():
        if (!event.isForUser(ref.read(userProvider)?.id)) return;
        final userData = event.userDataByItemId;
        if (userData.isEmpty) return;
        requests.invalidate(userData.keys);
        if (_musicItems().isEmpty) return;
        _scheduleUserDataRefresh(userData);
        _updateMusicItems((item) {
          final data = userData[item.id];
          return data == null ? item : item.copyWith(userData: data);
        });
      case JellyfinLibraryChanged():
        if (event.removedIds.isNotEmpty) {
          requests.invalidate(event.removedIds);
          _updateMusicItems((item) => event.removedIds.contains(item.id) ? null : item);
        }
        if (event.updatedIds.isNotEmpty) {
          final matching = _musicItems().map((item) => item.id).where(event.updatedIds.contains).toSet();
          for (final id in matching) {
            unawaited(_fetchChangedItem(id));
          }
        }
        if (event.addedIds.isNotEmpty && (_opened || _musicItems().isNotEmpty)) {
          unawaited(
            _fetchRows([
              if (_affects(event.libraryIds, CollectionType.music)) ...[
                _MusicRow.albums,
                _MusicRow.added,
                _MusicRow.artists,
              ],
              if (_affects(event.libraryIds, CollectionType.playlists)) _MusicRow.playlists,
            ]),
          );
          final libraryIds = {...event.libraryIds, ...event.folderIds};
          unawaited(refreshDashboardFilters((filter) => filter.includesLibrary(libraryIds)));
        }
      case JellyfinWebSocketReconnected():
        if (_opened || _musicItems().isNotEmpty) unawaited(fetchMusicHome(silent: true));
    }
  }

  bool _affects(Set<String> libraryIds, CollectionType type) =>
      libraryIds.isEmpty ||
      ref.read(viewsProvider).views.any((view) => view.collectionType == type && libraryIds.contains(view.id));

  void _scheduleUserDataRefresh(Map<String, UserData> userData) {
    final played = {
      for (final item in state.recentlyPlayedSongs) item.id: item.userData,
      for (final item in state.mostPlayed) item.id: item.userData,
    };
    final favouriteIds = state.recentlyFavoritedSongs.map((item) => item.id).toSet();
    _playedChanged |= userData.entries.any(
      (entry) => entry.value.played
          ? !played.containsKey(entry.key) || played[entry.key]!.lastPlayed != entry.value.lastPlayed
          : played.containsKey(entry.key),
    );
    _favouritesChanged |= userData.entries.any((entry) => entry.value.isFavourite != favouriteIds.contains(entry.key));
    _userDataTimer?.cancel();
    _userDataTimer = Timer(const Duration(seconds: 1), _refreshUserDataRows);
  }

  Future<void> _refreshUserDataRows() async {
    final played = _playedChanged;
    final favourites = _favouritesChanged;
    _playedChanged = _favouritesChanged = false;
    await Future.wait([
      _fetchRows([
        if (played) ...[_MusicRow.mostPlayed, _MusicRow.played],
        if (favourites) _MusicRow.favourites,
      ]),
      refreshDashboardFilters((filter) => filter.usesUserData),
    ]);
  }

  Iterable<ItemBaseModel> _musicItems() sync* {
    yield* state.playlists;
    yield* state.recentlyAddedAlbums;
    yield* state.recentlyAddedSongs;
    yield* state.recentlyPlayedSongs;
    yield* state.recentlyAddedArtists;
    yield* state.mostPlayed;
    yield* state.recentlyFavoritedSongs;
    yield* state.dashboardFilters.expand((filter) => filter.items);
  }

  void _updateMusicItems(ItemBaseModel? Function(ItemBaseModel) update) {
    List<T>? patch<T extends ItemBaseModel>(List<T> row) => patchDashboardRow(row, (item) {
      final next = update(item);
      if (next == null) return null;
      return next is T ? next : item;
    });

    final playlists = patch(state.playlists);
    final albums = patch(state.recentlyAddedAlbums);
    final songs = patch(state.recentlyAddedSongs);
    final played = patch(state.recentlyPlayedSongs);
    final artists = patch(state.recentlyAddedArtists);
    final mostPlayed = patch(state.mostPlayed);
    final favourites = patch(state.recentlyFavoritedSongs);
    final filters = patchDashboardRow(state.dashboardFilters, (filter) {
      final items = patch(filter.items);
      return items == null ? filter : DashboardFilterModel(filter: filter.filter, items: items);
    });
    if (playlists == null &&
        albums == null &&
        songs == null &&
        played == null &&
        artists == null &&
        mostPlayed == null &&
        favourites == null &&
        filters == null) {
      return;
    }
    state = state.copyWith(
      playlists: playlists,
      recentlyAddedAlbums: albums,
      recentlyAddedSongs: songs,
      recentlyPlayedSongs: played,
      recentlyAddedArtists: artists,
      mostPlayed: mostPlayed,
      recentlyFavoritedSongs: favourites,
      dashboardFilters: filters,
    );
  }

  Future<void> refreshItem(String id) async {
    if (_musicItems().any((item) => item.id == id)) await _fetchChangedItem(id);
  }

  Future<void> _fetchChangedItem(String id) async {
    final current = captureSession();
    final item = await requests.fetchItem(ref, id);
    if (current() && item != null) _updateMusicItems((current) => current.id == id ? item : current);
  }

  Future<List<ItemBaseModel>> fetchTrackQueue({required MusicTrackSection section, int limit = 200}) {
    final key = (section, limit);
    final current = captureSession();
    return _queues.putIfAbsent(
      key,
      () => _query(BaseItemKind.audio, section: section, queueLimit: limit)
          .then<List<ItemBaseModel>>((result) {
            if (!current() || !result.isSuccessful) return const [];
            return result.body?.items.whereType<AudioModel>().toList() ?? const [];
          })
          .whenComplete(() {
            if (current()) _queues.remove(key);
          }),
    );
  }

  /// Null means the user left or made another choice. Only the current tap
  /// should publish a playback failure.
  Future<bool?> playTrack(AudioModel selected, {required MusicTrackSection section, BuildContext? context}) async {
    if (!mounted || context?.mounted == false || ref.read(userProvider) == null) return null;
    final session = captureSession();
    final player = ref.read(videoPlayerProvider.notifier);
    if (ref.read(videoPlayerProvider).syncPlayActive || ref.read(playBackModel)?.serverManagedQueue == true) {
      return null;
    }
    final attempt = PlaybackDiagnostics.instance.startAttempt();
    final owns = player.reservePlaybackChoice(attempt);
    bool current() => session() && context?.mounted != false && owns() && !ref.read(videoPlayerProvider).syncPlayActive;
    if (!current()) return null;
    if (selected.id.isEmpty) return false;

    try {
      List<ItemBaseModel> queue;
      try {
        queue = await fetchTrackQueue(section: section);
      } catch (_) {
        queue = const [];
      }
      if (!current()) return null;
      var index = queue.indexWhere((item) => item.id == selected.id);
      if (index < 0) {
        // The row can change between display and the larger queue query.
        queue = [selected];
        index = 0;
      }
      final model = await ref
          .read(playbackModelHelper)
          .createPlaybackModel(context, queue[index], libraryQueue: queue, diagnosticAttempt: attempt);
      if (!current()) return null;
      if (model == null || model.item.id != selected.id) return false;
      final start = await model.startDuration() ?? Duration.zero;
      if (!current()) return null;
      final loaded = await player.loadAudioPlaybackItem(model, queue, index, start, isCurrent: current);
      return current() ? loaded : null;
    } catch (_) {
      return current() ? false : null;
    }
  }

  static const _enableImageTypes = [ImageType.primary, ImageType.backdrop, ImageType.thumb, ImageType.logo];

  static const _fields = [
    ItemFields.parentid,
    ItemFields.mediastreams,
    ItemFields.mediasources,
    ItemFields.candelete,
    ItemFields.candownload,
    ItemFields.primaryimageaspectratio,
    ItemFields.overview,
    ItemFields.datecreated,
    ItemFields.tags,
  ];

  static const _posterLimit = 16;
  static const _trackLimit = 20;

  Future<Response<ServerQueryResult>> _query(
    BaseItemKind kind, {
    MusicTrackSection? section,
    int? queueLimit,
    bool mostPlayed = false,
  }) {
    final queue = queueLimit != null;
    return ref
        .read(jellyApiProvider)
        .itemsGet(
          includeItemTypes: [kind],
          sortBy: switch (section) {
            MusicTrackSection.recentlyPlayed ||
            MusicTrackSection.recentlyFavorited => [ItemSortBy.dateplayed, ItemSortBy.datecreated],
            _ => [mostPlayed ? ItemSortBy.playcount : ItemSortBy.datecreated],
          },
          sortOrder: [SortOrder.descending],
          recursive: true,
          isPlayed: section == MusicTrackSection.recentlyPlayed ? true : null,
          isFavorite: section == MusicTrackSection.recentlyFavorited ? true : null,
          enableImageTypes: queue ? null : _enableImageTypes,
          enableUserData: queue ? true : null,
          enableImages: queue ? true : null,
          imageTypeLimit: queue ? 1 : null,
          fields: queue
              ? const [
                  ItemFields.primaryimageaspectratio,
                  ItemFields.mediasources,
                  ItemFields.mediastreams,
                  ItemFields.parentid,
                  ItemFields.overview,
                ]
              : _fields,
          limit: queueLimit ?? (section == null ? _posterLimit : _trackLimit),
        );
  }

  Future<void> _fetchRows(List<_MusicRow> rows) async {
    if (rows.isEmpty) return;
    final revision = requests.startAll(rows);
    await Future.wait(
      rows.map((row) async {
        try {
          final result = await _query(row.kind, section: row.section, mostPlayed: row == _MusicRow.mostPlayed);
          final items = result.body?.items;
          if (!mounted || !requests.isLatest(row, revision) || !result.isSuccessful || items == null) return;
          state = switch (row) {
            _MusicRow.playlists => state.copyWith(playlists: items.whereType<PlaylistModel>().toList()),
            _MusicRow.albums => state.copyWith(recentlyAddedAlbums: items),
            _MusicRow.added => state.copyWith(recentlyAddedSongs: items.whereType<AudioModel>().toList()),
            _MusicRow.artists => state.copyWith(recentlyAddedArtists: items),
            _MusicRow.mostPlayed => state.copyWith(mostPlayed: items),
            _MusicRow.played => state.copyWith(recentlyPlayedSongs: items.whereType<AudioModel>().toList()),
            _MusicRow.favourites => state.copyWith(recentlyFavoritedSongs: items.whereType<AudioModel>().toList()),
          };
        } catch (_) {
          // Keep the last successful row. Other rows remain independently usable.
        }
      }),
    );
  }

  @override
  Future<void> fetchDashboardFilters() async {
    try {
      await super.fetchDashboardFilters();
    } catch (_) {
      // Saved filters can be temporarily unavailable during a refresh.
    }
  }

  Future<void> fetchMusicHome({bool silent = false}) {
    if (!mounted) return Future.value();
    final current = captureSession();
    if (!silent && !state.loading) state = state.copyWith(loading: true);
    if (!current()) return Future.value();
    _opened = true;
    return _home ??= Future.wait([_fetchRows(_MusicRow.values), fetchDashboardFilters()]).whenComplete(() {
      if (!current()) return;
      _home = null;
      if (state.loading) state = state.copyWith(loading: false);
    });
  }

  void _invalidate() {
    _generation++;
    _opened = false;
    _home = null;
    _queues.clear();
    _userDataTimer?.cancel();
    _playedChanged = _favouritesChanged = false;
    requests.clear();
  }

  void clear() {
    _invalidate();
    state = const MusicDashboardModel();
  }

  @override
  void dispose() {
    _invalidate();
    super.dispose();
  }
}
