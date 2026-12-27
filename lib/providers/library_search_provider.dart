import 'dart:developer';

import 'package:material_ui/material_ui.dart';

import 'package:async/async.dart';
import 'package:auto_route/auto_route.dart';
import 'package:chopper/chopper.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/boxset_model.dart';
import 'package:jms/models/collection_types.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/folder_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/photo_queue_source.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/library_filter_model.dart';
import 'package:jms/models/library_filters_model.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/library_filters_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/util/list_extensions.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/map_bool_helper.dart';
import 'package:jms/util/request_limiter.dart';

final librarySearchProvider =
    StateNotifierProvider.family.autoDispose<LibrarySearchNotifier, LibrarySearchModel, Key>((ref, id) {
  ref.watch(userProvider.select((user) => (user?.id, user?.credentials)));
  ref.watch(serverUrlProvider);
  return LibrarySearchNotifier(ref);
});

const _libraryMusicInitialQueueLimit = 5;
const _libraryMusicRefillLimit = 100;
const _libraryPhotoFetchLimit = 100;
const _globalSearchPage = '';

class LibrarySearchNotifier extends StateNotifier<LibrarySearchModel> {
  LibrarySearchNotifier(this.ref) : super(const LibrarySearchModel());

  final Ref ref;

  int get pageSize => ref.read(clientSettingsProvider).libraryPageSize ?? 500;

  LibraryFiltersProvider get filterProvider => libraryFiltersProvider(state.currentIds);

  late final JellyService api = ref.read(jellyApiProvider);

  set loading(bool loading) => state = state.copyWith(loading: loading);

  bool loadedFilters = false;
  bool wasInitialized = false;
  int _refreshGeneration = 0;
  final _librarySlots = RequestLimiter(6);
  LibrarySearchModel? _requestedSearch;
  List<String>? _savedFilterIds;

  bool get loading => state.loading;
  bool get needsRefresh => _requestedSearch?.shouldRefresh(state) ?? false;

  bool _isCurrent(int generation) => mounted && generation == _refreshGeneration;

  Future<void> initRefresh({
    required List<String> parentIds,
    LibraryFilterModel? filters,
    bool savedFilter = false,
  }) async {
    if (!mounted) return;
    if (savedFilter) _savedFilterIds = parentIds;
    final generation = ++_refreshGeneration;
    loading = true;
    state = state.resetLazyLoad();

    try {
      if (!wasInitialized) {
        final views = await loadViews(parentIds);
        if (!_isCurrent(generation)) return;
        final isFolder = parentIds.isNotEmpty && !views.keys.any((view) => parentIds.contains(view.id));
        if (isFolder) {
          await _loadFolders(parentIds, generation);
          if (!_isCurrent(generation)) return;
        } else {
          state = state.copyWith(views: views);
        }
      }

      final firstView = state.views.included.firstWhereOrNull((element) => parentIds.contains(element.id));
      final findFavouriteFilter = ref.read(filterProvider).firstWhereOrNull((element) => element.isFavourite);
      final defaultOrFavourite =
          !savedFilter && filters?.isDefault == true && findFavouriteFilter != null ? findFavouriteFilter.filter : filters;
      final activeFilter = defaultOrFavourite ?? firstView?.collectionType.defaultFilters ?? const LibraryFilterModel();

      if (firstView != null) {
        await _loadFilterOptions(activeFilter, generation);
        if (!_isCurrent(generation)) return;
      }

      if (!wasInitialized) {
        wasInitialized = true;
        state = state.copyWith(filters: state.filters.loadModel(activeFilter, keepSavedValues: _savedFilterIds != null));
      }
      await _loadMore(generation);
    } finally {
      if (_isCurrent(generation)) loading = false;
    }
  }

  Future<void> loadMore() async {
    if (!mounted || loading || needsRefresh || state.allDoneFetching) return;
    final generation = _refreshGeneration;
    loading = true;
    try {
      await _loadMore(generation);
    } finally {
      if (_isCurrent(generation)) loading = false;
    }
  }

  Future<void> _loadMore(int generation) async {
    _requestedSearch = state;
    bool isCurrent() => _isCurrent(generation) && !needsRefresh;

    final newLastIndices = Map<String, int>.from(state.lastIndices);
    final newLibraryItemCounts = Map<String, int>.from(state.libraryItemCounts);
    final isEmpty = newLastIndices.isEmpty;

    void recordPage(String id, ServerQueryResult response, {bool paged = true}) {
      final next = (newLastIndices[id] ?? 0) + response.items.length;
      final total = response.totalRecordCount;
      newLastIndices[id] = next;
      if (!paged || response.items.isEmpty || (total != null && total <= next)) {
        newLibraryItemCounts[id] = next;
      } else if (total != null) {
        newLibraryItemCounts[id] = total;
      }
    }

    final folders = state.folderOverwrite;
    final views = state.views.included;
    if (folders.isEmpty && views.isEmpty) {
      if (_savedFilterIds?.isNotEmpty == true ||
          (_savedFilterIds == null && state.filters.searchQuery.isEmpty && state.filters.favourites != true)) {
        state = state.copyWith(posters: []);
      } else {
        final start = newLastIndices[_globalSearchPage] ?? 0;
        final random = state.filters.sortingOption == SortingOptions.random;
        final response = await _loadLibrary(
          recursive: true,
          limit: pageSize > 0 ? pageSize : 500,
          startIndex: start,
          enableTotalRecordCount: true,
          // A fresh server-side shuffle for each offset can repeat or omit items.
          sortBy: random ? [ItemSortBy.sortname, ItemSortBy.datecreated] : null,
        );
        if (!isCurrent() || response == null) return;
        final items = random ? response.items.shuffled() : response.items;
        recordPage(_globalSearchPage, response);
        state = state.copyWith(
          posters: isEmpty ? items : [...state.posters, ...items],
          lastIndices: newLastIndices,
          libraryItemCounts: newLibraryItemCounts,
        );
      }
      return;
    }

    // Folder paging uses the number of configured folders, even if some are disabled.
    final count = folders.isNotEmpty ? folders.length : views.length;
    final size = pageSize;
    final limit = size <= 0 ? 0 : (size ~/ count).clamp(1, size);
    Future<ServerQueryResult?> load(String id, [ViewModel? view]) => _librarySlots.run(() async {
      if (!isCurrent()) return null;
      final start = newLastIndices[id];
      final total = newLibraryItemCounts[id];
      if (total != null && start != null && total <= start) return null;

      final result = await _loadLibrary(id: id, viewModel: view, startIndex: start, limit: limit);
      if (result != null) recordPage(id, result, paged: limit > 0);
      return result;
    });

    final results = await Future.wait(
      folders.isNotEmpty ? folders.included.map((folder) => load(folder.id)) : views.map((view) => load(view.id, view)),
    );
    if (!isCurrent()) return;
    final posters = _mergePages(results, count);
    state = state.copyWith(
      posters: isEmpty ? posters : [...state.posters, ...posters],
      lastIndices: newLastIndices,
      libraryItemCounts: newLibraryItemCounts,
    );
  }

  List<ItemBaseModel> _mergePages(Iterable<ServerQueryResult?> pages, int count, {bool shuffle = false}) {
    final posters = pages.nonNulls.expand((page) => page.items).toList();
    final filters = state.filters;
    if (count > 1) {
      if (shuffle || filters.sortingOption == SortingOptions.random) {
        posters.shuffle();
      } else {
        posters.sort((a, b) => sortItems(a, b, filters.sortingOption, filters.sortOrder));
      }
    }
    return posters;
  }

  Future<Map<ViewModel, bool>> loadViews(
    List<String>? viewModelId,
  ) async {
    try {
      final response = await api.usersUserIdViewsGet(includeHidden: false);
      final selected = viewModelId?.toSet();
      final views = response.body?.items?.map((e) => ViewModel.fromBodyDto(e, ref));
      return {for (final view in views ?? const <ViewModel>[]) view: selected?.contains(view.id) ?? false};
    } catch (e) {
      log('Unable to load library views (${e.runtimeType})');
      return {};
    }
  }

  Future<void> _loadFolders(List<String> folderIds, int generation) async {
    final response = await api.itemsGet(
      ids: folderIds,
      sortBy: state.filters.sortingOption.toSortBy,
      sortOrder: [state.filters.sortOrder.sortOrder],
      fields: [
        ItemFields.parentid,
        ItemFields.primaryimageaspectratio,
      ],
    );

    if (!_isCurrent(generation)) return;
    state = state.copyWith(
      folderOverwrite: {for (final item in response.body?.items ?? const <ItemBaseModel>[]) item: true},
    );
  }

  Future<void> _loadFilterOptions(LibraryFilterModel filters, int generation) async {
    if (loadedFilters) return;

    final disabledYearTypes = {FladderItemType.photo, FladderItemType.photoAlbum, FladderItemType.video};

    final itemIds = state.currentIds.toSet();

    final enabledCollections = state.views.included.map((e) => e.collectionType.itemKinds).expand((element) => element);
    final disableYearFetching =
        state.folderOverwrite.isNotEmpty || enabledCollections.any((e) => disabledYearTypes.contains(e));

    Future<List<T>> collect<T>(Future<List<T>> Function(String) load) async {
      final parts = await Future.wait(
        itemIds.map(
          (id) => _librarySlots.run(() async {
            if (!_isCurrent(generation)) return <T>[];
            return load(id);
          }),
        ),
      );
      return parts.expand((items) => items).toSet().toList();
    }

    final (tags, studios, genres, years) = await (
      collect(_loadTags),
      collect(_loadStudios),
      collect(_loadGenres),
      disableYearFetching ? Future.value(<int>[]) : collect(_loadYears),
    ).wait;
    if (!_isCurrent(generation)) return;
    loadedFilters = true;

    tags.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    var tempState = state.copyWith();
    var tempFilters = tempState.filters;

    tempState = tempState.copyWith(
      filters: tempFilters.copyWith(
        searchQuery: filters.searchQuery,
        types: filters.types.isEmpty
            ? tempFilters.types.setAll(false).setKeys(enabledCollections, true)
            : tempFilters.types.replaceMap(filters.types),
        genres: {for (var element in genres) element.name: false}.replaceMap(filters.genres),
        studios: {for (var element in studios) element: false}.replaceMap(filters.studios),
        itemFilters: {
          for (var element in {ItemFilter.isplayed, ItemFilter.isunplayed, ItemFilter.isresumable}) element: false,
        }.replaceMap(filters.itemFilters),
        years: {for (var element in years) element: false}.replaceMap(filters.years),
        tags: {for (var element in tags) element: false}.replaceMap(filters.tags),
      ),
    );

    state = tempState;
  }

  Future<List<String>> _loadTags(String id) async => (await api.itemsFilters2Get(parentId: id)).body?.tags ?? const [];

  Future<List<Studio>> _loadStudios(String id) async {
    final response = await api.studiosGet(parentId: id);
    return response.body?.items?.map((e) => Studio(id: e.id ?? "", name: e.name ?? "")).toList() ?? [];
  }

  Future<List<GenreItems>> _loadGenres(String id) async {
    final response = await api.genresGet(parentId: id);
    return response.body?.items?.map((e) => GenreItems(id: e.id ?? "", name: e.name ?? "")).toList() ?? [];
  }

  Future<List<int>> _loadYears(String id) async {
    final response = await api.yearsGet(
      parentId: id,
    );
    return response.body?.items?.map((e) => int.tryParse(e.name.toString())).whereType<int>().toList() ?? [];
  }

  Future<ServerQueryResult?> _loadLibrary(
      {ViewModel? viewModel,
      bool? recursive,
      bool? shuffle,
      String? id,
      int? limit,
      int? startIndex,
      bool? enableTotalRecordCount,
      List<ItemSortBy>? sortBy,
      String? searchTerm}) =>
      queryLibraryItems(
        api,
        state.filters,
        parentId: viewModel?.id ?? id,
        recursive: recursive,
        shuffle: shuffle,
        limit: limit,
        startIndex: startIndex,
        enableTotalRecordCount: enableTotalRecordCount,
        sortBy: sortBy,
        searchTerm: searchTerm,
        includeChildCount: viewModel?.collectionType == CollectionType.tvshows,
      );

  Future<ServerQueryResult?> _loadPlaylistItems({ViewModel? viewModel, String? id, int? startIndex, int? limit}) async {
    final response = await api.playlistsPlaylistIdItemsGet(
      playlistId: viewModel?.id ?? id,
      limit: (limit ?? 0) > 0 ? limit : null,
      startIndex: (limit ?? 0) > 0 ? startIndex : null,
      fields: {
        ItemFields.genres,
        ItemFields.parentid,
        ItemFields.tags,
        ItemFields.datecreated,
        ItemFields.datelastmediaadded,
        ItemFields.overview,
        ItemFields.originaltitle,
        ItemFields.customrating,
        ItemFields.primaryimageaspectratio,
        if (viewModel?.collectionType == CollectionType.tvshows) ItemFields.childcount,
      }.toList(),
    );
    return response.body;
  }

  final _suggestionSlots = RequestLimiter(4);
  final _suggestions = <int, Future<List<ItemBaseModel>>>{};
  String? _term;
  LibrarySearchModel? _suggestionScope;
  int _suggestionRefresh = -1;
  int _revision = 0;

  Future<List<ItemBaseModel>> fetchSuggestions(String searchTerm, {int limit = 25}) {
    final term = searchTerm.trim();
    if (!mounted || term.isEmpty) return Future.value(const []);
    final scope = state;
    final generation = _refreshGeneration;
    if (term != _term || _suggestionRefresh != generation || _suggestionScope?.shouldRefresh(scope) != false) {
      _revision++;
      _suggestions.clear();
      _term = term;
      _suggestionScope = scope;
      _suggestionRefresh = generation;
    }
    final active = _suggestions[limit];
    if (active != null) return active;

    final revision = _revision;
    bool current() => _isCurrent(generation) && revision == _revision && !scope.shouldRefresh(state);
    Future<ServerQueryResult?> page({String? id, ViewModel? view}) => _suggestionSlots.run(() async {
      if (!current()) return null;
      return _loadLibrary(id: id, viewModel: view, limit: limit, searchTerm: term);
    });

    Future<List<ItemBaseModel>> request() async {
      final folders = scope.folderOverwrite;
      final views = scope.views.included;
      final pages = await Future.wait(
        folders.isNotEmpty
            ? folders.included.map((folder) => page(id: folder.id))
            : views.isEmpty
            ? [page()]
            : views.map((view) => page(view: view)),
      );
      if (!current()) return const [];
      if (pages.isNotEmpty && pages.nonNulls.isEmpty) throw Exception('Suggestions unavailable');
      return pages.nonNulls.expand((page) => page.items).toList();
    }

    late final Future<List<ItemBaseModel>> task;
    task = request().whenComplete(() {
      if (identical(_suggestions[limit], task)) {
        _suggestions.remove(limit);
        if (_suggestions.isEmpty) {
          _term = null;
          _suggestionScope = null;
        }
      }
    });
    return _suggestions[limit] = task;
  }

  void setSearch(String query) {
    final value = query.trim();
    if (value == state.filters.searchQuery) return;
    state = state.copyWith(filters: state.filters.copyWith(searchQuery: value));
    ref.read(userProvider.notifier).addSearchQuery(value);
  }

  void setFavourites(bool? value) => state = state.copyWith(filters: state.filters.copyWith(favourites: value));
  void toggleRecursive() =>
      state = state.copyWith(filters: state.filters.copyWith(recursive: state.filters.recursive == false));
  void toggleType(FladderItemType type) => setTypes(state.filters.types.toggleKey(type));
  void toggleView(ViewModel view) => state = state.copyWith(views: state.views.toggleKey(view));
  void toggleGenre(String genre) => setGenres(state.filters.genres.toggleKey(genre));
  void toggleStudio(Studio studio) => setStudios(state.filters.studios.toggleKey(studio));
  void toggleTag(String tag) => setTags(state.filters.tags.toggleKey(tag));
  void toggleRatings(String rating) => setRatings(state.filters.officialRatings.toggleKey(rating));
  void toggleYears(int year) => setYears(state.filters.years.toggleKey(year));
  void toggleFilters(ItemFilter filter) => setFilters(state.filters.itemFilters.toggleKey(filter));

  void setViews(Map<ViewModel, bool> views) {
    loadedFilters = false;
    state = state.copyWith(views: views);
  }

  void setGenres(Map<String, bool> genres) => state = state.copyWith(filters: state.filters.copyWith(genres: genres));
  void setStudios(Map<Studio, bool> studios) =>
      state = state.copyWith(filters: state.filters.copyWith(studios: studios));
  void setTags(Map<String, bool> tags) => state = state.copyWith(filters: state.filters.copyWith(tags: tags));
  void setTypes(Map<FladderItemType, bool> types) =>
      state = state.copyWith(filters: state.filters.copyWith(types: types));
  void setRatings(Map<String, bool> officialRatings) =>
      state = state.copyWith(filters: state.filters.copyWith(officialRatings: officialRatings));
  void setYears(Map<int, bool> years) => state = state.copyWith(filters: state.filters.copyWith(years: years));
  void setFilters(Map<ItemFilter, bool> filters) =>
      state = state.copyWith(filters: state.filters.copyWith(itemFilters: filters));

  void setSortBy(SortingOptions e) => state = state.copyWith(filters: state.filters.copyWith(sortingOption: e));

  void setSortOrder(SortingOrder e) => state = state.copyWith(filters: state.filters.copyWith(sortOrder: e));

  void toggleEmptyShows() =>
      state = state.copyWith(filters: state.filters.copyWith(hideEmptyShows: !state.filters.hideEmptyShows));
  void setGroupBy(GroupBy groupBy) => state = state.copyWith(filters: state.filters.copyWith(groupBy: groupBy));

  void clearAllFilters() {
    state = state.copyWith(
      filters: state.filters.clear(),
    );
  }

  void toggleSelectMode() => state = state.copyWith(selecteMode: !state.selecteMode, selectedPosters: []);

  void toggleSelection(ItemBaseModel item) {
    final selected = state.selectedPosters.toList();
    final key = item.libraryKey;
    selected.removeWhere((poster) => poster.libraryKey == key);
    if (selected.length == state.selectedPosters.length) selected.add(item);
    state = state.copyWith(selectedPosters: selected);
  }

  LibrarySearchModel selectAll(bool select) => state = state.copyWith(selectedPosters: select ? state.posters : []);

  Future<void> setSelectedAsFavorite(bool enabled) =>
      _updateSelection(enabled, ref.read(userProvider.notifier).setAsFavorite);

  Future<void> setSelectedAsWatched(bool enabled) =>
      _updateSelection(enabled, ref.read(userProvider.notifier).markAsPlayed);

  Future<void> _updateSelection(bool enabled, Future<Response<UserData>?> Function(bool, String) update) async {
    final ids = {
      for (final item in state.selectedPosters)
        if (item.id.isNotEmpty) item.id,
    };
    final changes = <String, UserData>{};
    for (final id in ids) {
      if (!mounted) return;
      final data = (await update(enabled, id))?.bodyOrThrow;
      if (data != null) changes[id] = data;
    }
    if (mounted) await updateMultiUserData(changes);
  }

  Future<Response?> removeSelectedFromCollection() => removeFromCollection(items: state.selectedPosters);
  Future<Response?> removeSelectedFromPlaylist() => removeFromPlaylist(items: state.selectedPosters);

  Future<Response?> removeFromCollection({required List<ItemBaseModel> items}) => _remove(items, playlist: false);
  Future<Response?> removeFromPlaylist({required List<ItemBaseModel> items}) => _remove(items, playlist: true);

  ItemBaseModel? get currentFolder => mounted ? state.folderOverwrite.included.firstOrNull : null;

  Future<Response?> _remove(List<ItemBaseModel> items, {required bool playlist}) async {
    final folder = currentFolder;
    if (folder == null || folder.id.isEmpty || items.isEmpty) return null;
    if (playlist ? folder is! PlaylistModel : folder is! BoxSetModel) return null;
    String? target(ItemBaseModel item) => playlist ? item.playlistId : item.id;
    final requested = items.map(target).toSet();
    if (requested.contains(null) || requested.contains('')) return null;
    final ids = requested.cast<String>().toList();
    final generation = _refreshGeneration;
    final response = playlist
        ? await api.playlistsPlaylistIdItemsDelete(playlistId: folder.id, entryIds: ids)
        : await api.collectionsCollectionIdItemsDelete(collectionId: folder.id, ids: ids);
    if (response.isSuccessful && _isCurrent(generation) && currentFolder?.id == folder.id) {
      _removeWhere((item) => requested.contains(target(item)));
    }
    return response;
  }

  Future<void> updateMultiUserData(Map<String, UserData?> newData) async {
    if (newData.isEmpty) return;
    final pending = Map.of(newData);
    final posters = state.posters;
    List<ItemBaseModel>? updated;
    // Playlists can repeat IDs. As in a single update, change only the first match.
    for (var i = 0; i < posters.length && pending.isNotEmpty; i++) {
      final item = posters[i];
      if (!pending.containsKey(item.id)) continue;
      updated ??= posters.toList();
      updated[i] = item.copyWith(userData: pending.remove(item.id));
    }
    if (updated != null) state = state.copyWith(posters: updated);
  }

  Future<void> updateUserData(String id, UserData? newData) => updateMultiUserData({id: newData});

  void updateUserDataMain(UserData? userData) {
    state = state.copyWith(
      folderOverwrite: state.folderOverwrite.map((key, value) {
        if (value == true) {
          return MapEntry(key.copyWith(userData: userData), value);
        }
        return MapEntry(key, value);
      }),
    );
  }

  void updateParentItem(ItemBaseModel item) {
    state = state.copyWith(folderOverwrite: state.folderOverwrite.map((key, value) {
      if (value == true) {
        return MapEntry(item, value);
      }
      return MapEntry(key, value);
    }));
  }

  void removeFromPosters(List<String> ids) {
    final removed = ids.toSet();
    _removeWhere((item) => removed.contains(item.id));
  }

  void _removeWhere(bool Function(ItemBaseModel) remove) {
    state = state.copyWith(
      posters: state.posters.whereNot(remove).toList(),
      selectedPosters: state.selectedPosters.whereNot(remove).toList(),
    );
  }

  void updateItem(ItemBaseModel item) {
    state = state.copyWith(posters: state.posters.replace(item));
  }

  Future<List<ItemBaseModel>> _loadAllItems({bool shuffle = false, int? limit}) async {
    List<ItemBaseModel> itemsToPlay;
    if (state.folderOverwrite.isNotEmpty) {
      final folder = state.folderOverwrite.included.last;
      final result = folder is PlaylistModel ? await _loadPlaylistItems(id: folder.id) : await _loadLibrary(id: folder.id);
      itemsToPlay = result?.items ?? [];
    } else if (state.views.hasEnabled) {
      final views = state.views.included;
      final pages = await Future.wait(views.map((view) => _loadLibrary(shuffle: shuffle, viewModel: view, limit: limit)));
      itemsToPlay = _mergePages(pages, views.length, shuffle: shuffle);
    } else {
      if (state.filters.searchQuery.isEmpty && state.filters.favourites == false) {
        itemsToPlay = [];
      } else {
        final response = await _loadLibrary(recursive: true, shuffle: shuffle);
        itemsToPlay = response?.items ?? [];
      }
    }

    return itemsToPlay;
  }

  Future<void> playLibraryItems(BuildContext context, WidgetRef ref, {bool shuffle = false}) async {
    List<ItemBaseModel> itemsToPlay = [];

    if (state.selectedPosters.isNotEmpty) {
      itemsToPlay = shuffle ? state.selectedPosters.shuffled() : state.selectedPosters;
    } else {
      itemsToPlay = await showLoadingOverlay(context, callBack: _loadAllItems(shuffle: shuffle));
    }

    //Only try to load video items
    itemsToPlay = itemsToPlay.where((element) => FladderItemType.playable.contains(element.type)).toList();

    if (itemsToPlay.isNotEmpty) {
      await itemsToPlay.playLibraryItems(context, ref, shuffle: shuffle);
    } else {
      JmsSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
    }
  }

  Future<void> playMusicItems(BuildContext context, WidgetRef ref, {bool shuffle = false}) async {
    if (state.selectedPosters.isEmpty) {
      final queueSource = _createMusicQueueSource(shuffle: shuffle);
      if (queueSource != null) {
        final started = await _playMusicFromQueueSource(context, ref, queueSource);
        if (started) {
          return;
        } else {
          JmsSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
        }
      }
    } else {
      final selected = state.selectedPosters;
      final itemsToPlay = (shuffle ? selected.shuffled() : selected)
          .where((element) => FladderItemType.musicPlayable.contains(element.type))
          .toList();

      if (itemsToPlay.isNotEmpty) {
        await itemsToPlay.playMusicItems(context, ref, shuffle: shuffle);
      } else {
        JmsSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
      }
    }
  }

  PlaybackQueueSource? _createMusicQueueSource({required bool shuffle}) {
    if (state.folderOverwrite.isNotEmpty) {
      final currentItem = state.folderOverwrite.keys.last;
      if (currentItem is PlaylistModel) {
        return PlaylistAudioQueueSource(
          playlistId: currentItem.id,
          limit: _libraryMusicRefillLimit,
          shuffle: shuffle,
        );
      }

      return _buildLibraryMusicQueueSource(
        parentId: state.folderOverwrite.keys.map((e) => e.id).toList(),
        recursive: true,
        shuffle: shuffle,
      );
    }

    if (state.views.hasEnabled) {
      return _buildLibraryMusicQueueSource(
        parentId: state.views.included.map((e) => e.id).toList(),
        recursive: true,
        shuffle: shuffle,
      );
    }

    return _buildLibraryMusicQueueSource(
      parentId: [],
      recursive: true,
      shuffle: shuffle,
    );
  }

  LibraryMusicQueueSource _buildLibraryMusicQueueSource({
    required List<String> parentId,
    required bool? recursive,
    required bool shuffle,
  }) {
    return LibraryMusicQueueSource(
      libraryState: state,
      parentId: parentId,
      recursive: recursive,
      shuffle: shuffle,
      limit: _libraryMusicRefillLimit,
    );
  }

  PhotoQueueSource? createPhotoQueueSource({required bool shuffle}) {
    final recursive = state.filters.searchQuery.isNotEmpty ? true : state.filters.recursive;

    if (state.folderOverwrite.isNotEmpty) {
      return _buildPhotoQueueSource(
        parentId: state.folderOverwrite.included.map((e) => e.id).toList(),
        recursive: recursive,
        shuffle: shuffle,
      );
    }

    if (state.views.hasEnabled) {
      return _buildPhotoQueueSource(
        parentId: state.views.included.map((e) => e.id).toList(),
        recursive: recursive,
        shuffle: shuffle,
      );
    }

    if (state.filters.searchQuery.isEmpty && state.filters.favourites == false) {
      return null;
    }

    return _buildPhotoQueueSource(
      parentId: null,
      recursive: true,
      shuffle: shuffle,
    );
  }

  PhotoQueueSource _buildPhotoQueueSource({
    required List<String>? parentId,
    required bool? recursive,
    required bool shuffle,
  }) {
    return PhotoQueueSource(
      libraryState: state,
      parentIds: parentId,
      recursive: recursive,
      shuffle: shuffle,
      limit: _libraryPhotoFetchLimit,
    );
  }

  Future<bool> _playMusicFromQueueSource(
    BuildContext context,
    WidgetRef ref,
    PlaybackQueueSource queueSource,
  ) async {
    await ref.read(videoPlayerProvider.notifier).init();

    final result = await showLoadingOverlay(
      context,
      callBack: Future(() async {
        final initialQueue = await queueSource.fetchQueue(
          ref.read,
          limit: _libraryMusicInitialQueueLimit,
          startIndex: 0,
        );

        if (initialQueue.isEmpty) return null;

        final model = await ref.read(playbackModelHelper).createPlaybackModel(
              context,
              initialQueue.firstOrNull,
              libraryQueue: initialQueue,
              queueSource: queueSource,
            );
        if (model == null) return null;

        return (model, initialQueue);
      }),
    );

    if (result == null) {
      return false;
    }

    final model = result.$1;
    final queue = result.$2;
    final currentIndex = queue.indexWhere((element) => element.id == model.item.id).clamp(0, queue.length - 1);
    final actualStartPosition = await model.startDuration() ?? Duration.zero;

    await ref.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
          model,
          queue,
          currentIndex,
          actualStartPosition,
        );
    return true;
  }

  Future<List<PhotoModel>> fetchGallery({bool shuffle = false}) async {
    try {
      List<ItemBaseModel> itemsToPlay = [];

      if (state.selectedPosters.isNotEmpty) {
        itemsToPlay = shuffle ? state.selectedPosters.shuffled() : state.selectedPosters;
      } else {
        itemsToPlay = await _loadAllItems(shuffle: shuffle);
      }

      List<PhotoModel> albumItems = [];

      if (!state.filters.types.included.containsAny([FladderItemType.video, FladderItemType.photo]) &&
          state.filters.recursive == true) {
        for (var album in itemsToPlay.where(
          (element) => element is PhotoAlbumModel || element is FolderModel,
        )) {
          try {
            final fetchedAlbumContent = await api.itemsGet(
              parentId: album.id,
              includeItemTypes: state.filters.types.included.map((e) => e.dtoKind).expand((e) => e).toList(),
              recursive: true,
              fields: {
                ItemFields.genres,
                ItemFields.parentid,
                ItemFields.tags,
                ItemFields.datecreated,
                ItemFields.datelastmediaadded,
                ItemFields.overview,
                ItemFields.originaltitle,
                ItemFields.customrating,
                ItemFields.primaryimageaspectratio,
              }.toList(),
              isFavorite: state.filters.favourites,
              filters: state.filters.itemFilters.included,
              sortBy: shuffle ? [ItemSortBy.random] : null,
            );
            albumItems.addAll(fetchedAlbumContent.body?.items.whereType<PhotoModel>() ?? []);
          } catch (e) {
            log('Unable to load album (${e.runtimeType})');
          }
        }
      }

      final galleryItems = itemsToPlay.whereType<PhotoModel>().toList();

      if (shuffle) {
        albumItems = albumItems.random();
      }

      final allItems = {...albumItems.whereType<PhotoModel>(), ...galleryItems}.toList();

      return allItems;
    } catch (e) {
      log('Unable to load gallery (${e.runtimeType})');
    }
    return [];
  }

  Future<void> viewGallery(BuildContext context, WidgetRef ref, {PhotoModel? selected, bool shuffle = false}) async {
    List<PhotoModel> allItems = state.activePosters.whereType<PhotoModel>().toList();
    if (allItems.isNotEmpty) {
      final newItemList = shuffle ? allItems.shuffled() : allItems;
      final photoSource = state.selectedPosters.isEmpty ? createPhotoQueueSource(shuffle: shuffle) : null;
      final loadPhotos = shuffle ? (await photoSource?.fetchPhotos(ref.read))?.items : newItemList;
      await context.pushRoute(
        PhotoViewerRoute(
          items: loadPhotos,
          selected: selected?.id,
          photoQueueSource: photoSource,
        ),
      );
    } else {
      JmsSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
    }
  }

  Future<T> showLoadingOverlay<T>(
    BuildContext context, {
    required Future<T> callBack,
  }) async {
    state = state.copyWith(fetchingItems: true);
    BuildContext? dialogContext;
    var cancelAble = CancelableOperation<T>.fromFuture(callBack);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        dialogContext = context;
        return Center(
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 16,
                children: [
                  const CircularProgressIndicator(),
                  Text(context.localized.fetchingLibrary, style: Theme.of(context).textTheme.titleMedium),
                  IconButton(
                    onPressed: () {
                      cancelAble.cancel();
                      context.pop();
                    },
                    icon: const Icon(IconsaxPlusLinear.close_square),
                  )
                ],
              ),
            ),
          ),
        );
      },
    );

    try {
      return await cancelAble.value;
    } finally {
      state = state.copyWith(fetchingItems: false);
      if (dialogContext != null && Navigator.of(dialogContext!).canPop()) {
        Navigator.of(dialogContext!).pop();
      }
    }
  }

  Future<void> openRandom(BuildContext context) async {
    final items = await _loadAllItems(shuffle: true, limit: 1);
    if (items.isNotEmpty) {
      items.firstOrNull?.navigateTo(context);
    }
  }

  void updateEverything() {
    state = state.copyWith();
  }

  void loadModel(LibraryFiltersModel model) {
    state = state.copyWith(
      filters: state.filters.loadModel(model.filter),
    );
  }

  void saveFilter(LibraryFiltersModel model) => ref.read(filterProvider.notifier).saveFilter(
        model.copyWith(
          viewNames: state.folderOverwrite.isNotEmpty
              ? state.folderOverwrite.included.map((e) => e.name).toList()
              : state.views.included.map((e) => e.name).toList(),
        ),
      );

  void saveFiltersNew(String newName) => ref.read(filterProvider.notifier).saveFilter(
        LibraryFiltersModel.fromLibrarySearch(
          newName,
          state,
        ),
      );

  void updateFilterName(LibraryFiltersModel model) {
    ref.read(filterProvider.notifier).saveFilter(model);
  }

  void updateFilter(LibraryFiltersModel model) {
    ref.read(filterProvider.notifier).saveFilter(
          model.copyWith(
            name: model.name,
            filter: state.filters,
            isFavourite: model.isFavourite,
            id: model.id,
            viewNames: state.folderOverwrite.isNotEmpty
                ? state.folderOverwrite.included.map((e) => e.name).toList()
                : state.views.included.map((e) => e.name).toList(),
          ),
        );
  }

  void setYearsRange(int? first, int? last) {
    state = state.copyWith(
      filters: state.filters.copyWith(
        years: state.filters.years.replaceMap(
          {for (var i = first ?? 0; i <= (last ?? 0); i++) i: true},
        ),
      ),
    );
  }

  void setFolderOverwrite(Map<ItemBaseModel, bool> value) async {
    loadedFilters = false;
    state = state.copyWith(folderOverwrite: value);
  }
}

Future<ServerQueryResult?> queryLibraryItems(
  JellyService api,
  LibraryFilterModel filters, {
  String? parentId,
  bool? recursive,
  bool? shuffle,
  int? limit,
  int? startIndex,
  bool? enableTotalRecordCount,
  List<ItemSortBy>? sortBy,
  String? searchTerm,
  bool includeChildCount = false,
}) async {
  final searchString = searchTerm ?? (filters.searchQuery.isNotEmpty ? filters.searchQuery : null);
  final response = await api.itemsGet(
    parentId: parentId,
    searchTerm: searchString,
    genres: filters.genres.included,
    tags: filters.tags.included,
    recursive: searchString?.isNotEmpty == true ? true : recursive ?? filters.recursive,
    officialRatings: filters.officialRatings.included,
    years: filters.years.included,
    isMissing: false,
    limit: (limit ?? 0) > 0 ? limit : null,
    startIndex: (limit ?? 0) > 0 ? startIndex : null,
    enableTotalRecordCount: enableTotalRecordCount,
    collapseBoxSetItems: false,
    studioIds: filters.studios.included.map((e) => e.id).toList(),
    sortBy: sortBy ?? (shuffle == true ? [ItemSortBy.random] : filters.sortingOption.toSortBy),
    sortOrder: [filters.sortOrder.sortOrder],
    fields: {
      ItemFields.genres,
      ItemFields.parentid,
      ItemFields.tags,
      ItemFields.datecreated,
      ItemFields.datelastmediaadded,
      ItemFields.overview,
      ItemFields.originaltitle,
      ItemFields.customrating,
      ItemFields.primaryimageaspectratio,
      if (includeChildCount) ItemFields.childcount,
    }.toList(),
    isFavorite: filters.favourites,
    filters: filters.itemFilters.included,
    includeItemTypes: filters.types.included.map((e) => e.dtoKind).expand((e) => e).toList(),
  );
  return response.isSuccessful ? response.body : null;
}

extension SimpleSorter on List<ItemBaseModel> {
  List<ItemBaseModel> hideEmptyChildren(bool hide) {
    if (hide) {
      return where((element) {
        if (element.childCount == null) {
          return true;
        }
        return (element.childCount ?? 0) > 0;
      }).toList();
    } else {
      return this;
    }
  }
}
