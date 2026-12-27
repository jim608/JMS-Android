import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:jms/models/home_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/library_filters_model.dart';
import 'package:jms/models/settings/home_settings_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/home_saved_filters_provider.dart';
import 'package:jms/providers/library_filters_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/live_tv_provider.dart';
import 'package:jms/providers/rewatch_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/views_provider.dart';

final dashboardProvider = StateNotifierProvider<DashboardNotifier, HomeModel>((ref) {
  return DashboardNotifier(ref);
});

class DashboardNotifier extends StateNotifier<HomeModel> {
  DashboardNotifier(this.ref) : super(HomeModel()) {
    ref.listen(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) => clear());
    ref.listen(serverUrlProvider, (_, _) => clear());
    ref.listen(rewatchProvider, (previous, next) {
      if (state.loading) {
        _refreshRequested = true;
      } else {
        unawaited(refreshNextUpAndResume());
      }
    });
    ref.listen(jellyfinWebSocketProvider, (previous, next) {
      next.whenData(_handleWebSocketEvent);
    });
  }

  final Ref ref;
  final requests = LatestRequests();
  bool _refreshRequested = false;

  late final JellyService api = ref.read(jellyApiProvider);
  int _refreshGeneration = 0;

  Timer? _userDataTimer;

  void _refreshPinnedFilters([bool Function(LibraryFiltersModel)? affected]) {
    final filters = ref.read(libraryFiltersByKeyProvider(FilterSortKey.dashboard));
    for (final filter in filters) {
      if (affected?.call(filter) ?? true) ref.invalidate(homeSavedFilterPreviewProvider(filter.id));
    }
  }

  void _handleWebSocketEvent(JellyfinWebSocketEvent event) {
    switch (event) {
      case JellyfinUserDataChanged():
        if (!event.isForUser(ref.read(userProvider)?.id)) return;
        final userData = event.userDataByItemId;
        requests.invalidate(userData.keys);
        _updateDashboardItems((item) {
          final data = userData[item.id];
          return data == null ? item : item.copyWith(userData: data);
        });
        _userDataTimer?.cancel();
        _userDataTimer = Timer(const Duration(seconds: 1), () {
          refreshNextUpAndResume();
          _refreshPinnedFilters((filter) => filter.usesUserData);
        });
      case JellyfinLibraryChanged():
        if (event.removedIds.isNotEmpty) {
          requests.invalidate(event.removedIds);
          _updateDashboardItems((item) => event.removedIds.contains(item.id) ? null : item);
        }
        if (event.updatedIds.isNotEmpty) {
          final loaded = _dashboardItems().map((item) => item.id).where(event.updatedIds.contains).toSet();
          for (final id in event.updatedIds.where(loaded.contains)) {
            unawaited(_fetchChangedItem(id));
          }
        }
        if (event.addedIds.isNotEmpty) {
          if (state.loadedSections.contains(DashboardSorting.recentlyAdded)) {
            unawaited(ref.read(viewsProvider.notifier).fetchRecentlyAdded(libraryIds: event.libraryIds));
          }
          final libraryIds = {...event.libraryIds, ...event.folderIds};
          _refreshPinnedFilters((filter) => filter.includesLibrary(libraryIds));
        }
      case JellyfinWebSocketReconnected():
        unawaited(refreshLoadedSections());
    }
  }

  Iterable<ItemBaseModel> _dashboardItems() sync* {
    yield* state.resumeVideo;
    yield* state.resumeAudio;
    yield* state.resumeBooks;
    yield* state.activePrograms;
    yield* state.nextUp;
    yield* state.dashboardFilters.expand((filter) => filter.items);
    yield* ref.read(viewsProvider).dashboardViews.expand((view) => view.recentlyAdded);
  }

  void _updateDashboardItems(ItemBaseModel? Function(ItemBaseModel) update) {
    final video = patchDashboardRow(state.resumeVideo, update);
    final audio = patchDashboardRow(state.resumeAudio, update);
    final books = patchDashboardRow(state.resumeBooks, update);
    final programs = patchDashboardRow(state.activePrograms, update);
    final next = patchDashboardRow(state.nextUp, update);
    final filters = patchDashboardRow(state.dashboardFilters, (filter) {
      final items = patchDashboardRow(filter.items, update);
      return items == null ? filter : DashboardFilterModel(filter: filter.filter, items: items);
    });
    if (video != null || audio != null || books != null || programs != null || next != null || filters != null) {
      state = state.copyWith(
        resumeVideo: video,
        resumeAudio: audio,
        resumeBooks: books,
        activePrograms: programs,
        nextUp: next,
        dashboardFilters: filters,
      );
    }
    ref.read(viewsProvider.notifier).updateRecentlyAddedItems((view) => patchDashboardRow(view.recentlyAdded, update));
  }

  Future<void> refreshItem(String id) async {
    await Future.wait([
      if (_dashboardItems().any((item) => item.id == id)) _fetchChangedItem(id),
      refreshNextUpAndResume(),
    ]);
  }

  Future<void> refreshNextUpAndResume() async {
    if (!mounted || state.loading || !state.loadedSections.contains(DashboardSorting.nextUp)) return;
    try {
      await _fetchNextUpAndResume();
    } catch (_) {}
  }

  Future<void> _fetchChangedItem(String id) async {
    final generation = _refreshGeneration;
    final item = await requests.fetchItem(ref, id);
    if (item != null && _isCurrentRefresh(generation)) {
      _updateDashboardItems((current) => current.id == id ? item : current);
    }
  }

  Set<DashboardSorting> _visibleSections() {
    final sorting = ref.read(userProvider)?.userSettings?.dashboardSorting ?? DashboardSorting.defaultSorting;
    return {
      if (ref.read(homeSettingsProvider).homeBanner != HomeBanner.hide) DashboardSorting.nextUp,
      for (final entry in sorting.entries)
        if (entry.value) entry.key,
    };
  }

  Future<void> refreshLoadedSections() async {
    if (!mounted || state.loading) return;
    final sections = _visibleSections();
    if (!state.loadedSections.containsAll(sections)) return refreshDashboard();
    if (state.loadedSections.length != sections.length) {
      state = state.copyWith(loadedSections: sections);
    }
    try {
      if (sections.contains(DashboardSorting.filters)) _refreshPinnedFilters();
      await Future.wait([
        if (sections.contains(DashboardSorting.liveTV)) _fetchLiveTV(),
        if (sections.contains(DashboardSorting.nextUp)) _fetchNextUpAndResume(),
        if (sections.contains(DashboardSorting.recentlyAdded)) ref.read(viewsProvider.notifier).fetchRecentlyAdded(),
      ]);
    } catch (_) {}
  }

  Future<void> refreshDashboard() async {
    if (!mounted) return;
    if (state.loading) {
      _refreshRequested = true;
      return;
    }
    final generation = ++_refreshGeneration;
    state = state.copyWith(loading: true);
    try {
      if (!_isCurrentRefresh(generation)) return;
      await ref.read(viewsProvider.notifier).fetchViews();
      if (!_isCurrentRefresh(generation)) return;

      final sections = _visibleSections();
      // Trim rows no longer requested; a later re-enable must fetch fresh data.
      state = state.copyWith(loadedSections: state.loadedSections.intersection(sections));
      await Future.wait(
        sections.map((section) async {
          if (!_isCurrentRefresh(generation)) return;
          try {
            switch (section) {
              case DashboardSorting.liveTV:
                await _fetchLiveTV();
              case DashboardSorting.nextUp:
                await _fetchNextUpAndResume(parallel: true);
              case DashboardSorting.recentlyAdded:
                await ref.read(viewsProvider.notifier).fetchRecentlyAdded();
              case DashboardSorting.filters:
                _refreshPinnedFilters();
            }
          } catch (_) {
            // Preserve previously loaded content. The ordered home layout must
            // still be able to reveal subsequent rows after a failed section.
          }
          if (_isCurrentRefresh(generation) && !state.loadedSections.contains(section)) {
            state = state.copyWith(loadedSections: {...state.loadedSections, section});
          }
        }),
      );
    } finally {
      if (_isCurrentRefresh(generation)) state = state.copyWith(loading: false);
    }

    if (_isCurrentRefresh(generation) && _refreshRequested) {
      _refreshRequested = false;
      await refreshDashboard();
    }
  }

  bool _isCurrentRefresh(int generation) => mounted && generation == _refreshGeneration;

  Future<void> fetchNextUpAndResume() async {
    if (!mounted || state.loading) return;
    final generation = ++_refreshGeneration;
    state = state.copyWith(loading: true);
    try {
      if (!_isCurrentRefresh(generation)) return;
      final channels = _hasLiveTV ? await _readLiveTV(generation) : const <ChannelModel>[];
      if (channels == null || !_isCurrentRefresh(generation)) return;
      final refreshed = await _readNextUp(generation);
      if (refreshed != null && _isCurrentRefresh(generation)) {
        state = refreshed(state).copyWith(activePrograms: channels, loading: false);
      }
    } finally {
      if (_isCurrentRefresh(generation) && state.loading) state = state.copyWith(loading: false);
    }
  }

  bool get _hasLiveTV =>
      ref.read(viewsProvider).dashboardViews.any((view) => view.collectionType == CollectionType.livetv);

  static const _limit = 16;

  static const _imagesToFetch = [
    ImageType.logo,
    ImageType.thumb,
    ImageType.primary,
    ImageType.backdrop,
    ImageType.banner,
  ];

  static const _fieldsToFetch = [
    ItemFields.parentid,
    ItemFields.mediastreams,
    ItemFields.mediasources,
    ItemFields.candelete,
    ItemFields.candownload,
    ItemFields.primaryimageaspectratio,
    ItemFields.overview,
    ItemFields.airtime,
  ];

  Future<void> refreshLiveTV() async {
    if (!mounted || state.loading || !state.loadedSections.contains(DashboardSorting.liveTV)) return;
    try {
      await _fetchLiveTV();
    } catch (_) {}
  }

  Future<void> _fetchLiveTV() async {
    final generation = _refreshGeneration;
    final revision = requests.start(DashboardSorting.liveTV);
    final channels = await _readLiveTV(generation);
    if (channels != null && _isCurrentRefresh(generation) && requests.isLatest(DashboardSorting.liveTV, revision)) {
      state = state.copyWith(activePrograms: channels);
    }
  }

  Future<List<ChannelModel>?> _readLiveTV(int generation) async {
    if (!_hasLiveTV) return [];
    final response = await api.liveTvChannelsGet(limit: _limit);
    if (!_isCurrentRefresh(generation)) return null;
    final channels = response.body?.items?.map((e) => ChannelModel.fromBaseDto(e, ref)).toList() ?? <ChannelModel>[];

    return Future.wait(channels.map((channel) async {
      final programs = await ref.read(liveTvProvider.notifier).fetchProgramsForChannel(channel);
      return channel.copyChannelWith(programs: programs);
    }));
  }

  Future<List<ItemBaseModel>?> _fetchResume(MediaType mediaType, int generation) async {
    final response = await api.usersUserIdItemsResumeGet(
      enableImageTypes: _imagesToFetch,
      fields: _fieldsToFetch,
      mediaTypes: [mediaType],
      enableTotalRecordCount: false,
      limit: _limit,
    );
    return _isCurrentRefresh(generation)
        ? response.body?.items?.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList()
        : null;
  }

  Future<void> _fetchNextUpAndResume({bool parallel = false}) async {
    final generation = _refreshGeneration;
    final revision = requests.start(DashboardSorting.nextUp);
    final refreshed = await _readNextUp(generation, parallel: parallel);
    if (refreshed != null && _isCurrentRefresh(generation) && requests.isLatest(DashboardSorting.nextUp, revision)) {
      state = refreshed(state);
    }
  }

  Future<List<ItemBaseModel>?> _fetchNext(int generation) async {
    final days = ref.read(clientSettingsProvider).nextUpDateCutoff ?? const Duration(days: 28);
    final response = await api.showsNextUpGet(
      nextUpDateCutoff: DateTime.now().subtract(days),
      fields: _fieldsToFetch,
      enableImageTypes: _imagesToFetch,
      imageTypeLimit: 1,
      limit: _limit,
    );
    if (!_isCurrentRefresh(generation) || !response.isSuccessful) return null;
    return response.body?.items?.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList() ?? [];
  }

  Future<HomeModel Function(HomeModel)?> _readNextUp(int generation, {bool parallel = false}) async {
    final viewTypes = {for (final view in ref.read(viewsProvider).dashboardViews) view.collectionType};
    final [resumeVideo, resumeAudio, resumeBooks, earlyNext] = await Future.wait<List<ItemBaseModel>?>([
      viewTypes.contains(CollectionType.movies) || viewTypes.contains(CollectionType.tvshows)
          ? _fetchResume(MediaType.video, generation)
          : Future.value(null),
      viewTypes.contains(CollectionType.music) ? _fetchResume(MediaType.audio, generation) : Future.value(null),
      viewTypes.contains(CollectionType.books) ? _fetchResume(MediaType.book, generation) : Future.value(null),
      parallel ? _fetchNext(generation) : Future.value(null),
    ], eagerError: true);
    if (!_isCurrentRefresh(generation)) return null;
    final next = parallel ? earlyNext : await _fetchNext(generation);
    if (!_isCurrentRefresh(generation) || next == null) return null;
    final rewatches = await ref.read(rewatchProvider.notifier).fetch(api, fields: _fieldsToFetch);
    if (!_isCurrentRefresh(generation)) return null;
    // Merge into the latest home state so concurrent channel and section
    // updates are preserved even when several requests finish in one frame.
    return (HomeModel current) => current.copyWith(
      resumeVideo: resumeVideo == null ? null : mergeRewatch(rewatches, resumeVideo, resume: true),
      resumeAudio: resumeAudio,
      resumeBooks: resumeBooks,
      nextUp: mergeRewatch(rewatches, next),
    );
  }

  void clear() {
    _refreshGeneration++;
    _refreshRequested = false;
    _userDataTimer?.cancel();
    requests.clear();
    state = HomeModel();
  }

  @override
  void dispose() {
    _userDataTimer?.cancel();
    super.dispose();
  }
}
