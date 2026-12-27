import 'dart:async';
import 'dart:developer';
import 'dart:math' show Random;

import 'package:material_ui/material_ui.dart';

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
import 'package:jms/services/playback_diagnostics.dart';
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
  int? _singleStart;
  final _librarySlots = RequestLimiter(6);
  LibrarySearchModel? _requestedSearch;
  List<String>? _savedFilterIds;
  VoidCallback? _cancelLoad;

  @override
  void dispose() {
    _cancelLoad?.call();
    super.dispose();
  }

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
    final global = folders.isEmpty && views.isEmpty;
    if (global && !_canSearchAll) {
      state = state.copyWith(posters: []);
      return;
    }

    // Folder paging uses the number of configured folders, even if some are disabled.
    final selectedFolders = folders.included;
    final count = global ? 1 : (folders.isNotEmpty ? folders.length : views.length);
    final singleSource = folders.isNotEmpty ? selectedFolders.length == 1 : views.length <= 1;
    final size = pageSize;
    final limit = size <= 0 ? (global ? 500 : 0) : (size ~/ count).clamp(1, size);
    // A fresh server shuffle at each offset can repeat or omit items.
    final random = limit > 0 && state.filters.sortingOption == SortingOptions.random;
    final order = random ? const [ItemSortBy.sortname, ItemSortBy.datecreated] : null;
    if (isEmpty) _singleStart = null;

    Future<ServerQueryResult?> load(String id, [ViewModel? view]) => _librarySlots.run(() async {
      if (!isCurrent()) return null;
      final start = newLastIndices[id];
      var total = newLibraryItemCounts[id];
      if (total != null && start != null && total <= start) return null;

      // A page of one cannot be shuffled locally. Choose one circular starting
      // point, only for that setting. Servers without totals still page in order.
      final parent = global ? null : id;
      if (random && size == 1 && singleSource && start == null) {
        try {
          final info = await queryLibraryItems(
            api,
            state.filters,
            parentId: parent,
            recursive: global ? true : null,
            sortBy: order,
            countOnly: true,
          );
          total = info?.totalRecordCount;
        } catch (_) {
          // Counting is optional. Older servers may reject a zero-length query.
        }
        if (!isCurrent()) return null;
        if (total != null && total > 0) {
          _singleStart = Random().nextInt(total);
          newLibraryItemCounts[id] = total;
        }
      }
      final origin = _singleStart;
      final rotate = origin != null && total != null && total > 0;
      final index = start ?? 0;
      final result = await _loadLibrary(
        id: parent,
        viewModel: view,
        recursive: global ? true : null,
        startIndex: rotate ? (origin + index) % total : (global ? index : start),
        limit: rotate ? limit.clamp(1, total - index) : limit,
        enableTotalRecordCount: global ? true : null,
        sortBy: order,
      );
      if (result != null) recordPage(id, result, paged: limit > 0);
      return result;
    });

    final results = await Future.wait([
      if (global)
        load(_globalSearchPage)
      else if (folders.isNotEmpty)
        for (final folder in selectedFolders) load(folder.id)
      else
        for (final view in views) load(view.id, view),
    ]);
    if (!isCurrent() || global && results.single == null) return;
    final posters = _mergePages(results, count);
    if (random && count == 1) posters.shuffle();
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

  // A playlist can contain the same song several times. Pick an entry by
  // offset, preserving that weighting. Some offline servers return every row.
  Future<ServerQueryResult?> _randomPlaylistEntry(String id, bool Function() active) async {
    final first = await _loadPlaylistItems(id: id, startIndex: 0, limit: 1);
    if (first == null || first.items.isEmpty || !active()) return first;
    final total = first.totalRecordCount;
    if (total != null && total > first.items.length) {
      final index = Random().nextInt(total);
      if (index == 0) return first;
      final page = await _loadPlaylistItems(id: id, startIndex: index, limit: 1);
      if (page?.items.isEmpty != false) return first;
      return page;
    }
    if (total == 1) return first;
    final all = total == null && first.items.length == 1 ? await _loadPlaylistItems(id: id) : first;
    final entries = all?.items;
    return entries == null || entries.isEmpty
        ? first
        : ServerQueryResult(items: [entries[Random().nextInt(entries.length)]]);
  }

  Future<List<ItemBaseModel>> _loadAllItems(
    bool Function() active, {
    bool shuffle = false,
    bool pickOne = false,
  }) async {
    final limit = pickOne ? 1 : null;
    final folders = state.folderOverwrite.included;
    final views = state.views.included;
    Future<ServerQueryResult?> load({ItemBaseModel? folder, ViewModel? view}) => _librarySlots.run(() async {
      if (!active()) return null;
      if (folder is PlaylistModel) {
        return pickOne ? _randomPlaylistEntry(folder.id, active) : _loadPlaylistItems(id: folder.id);
      }
      return _loadLibrary(id: folder?.id, viewModel: view, shuffle: shuffle, limit: limit);
    });

    if (state.folderOverwrite.isNotEmpty || views.isNotEmpty) {
      final useFolders = state.folderOverwrite.isNotEmpty;
      final pages = await Future.wait(
        useFolders ? folders.map((folder) => load(folder: folder)) : views.map((view) => load(view: view)),
      );
      return active() ? _mergePages(pages, pages.length, shuffle: shuffle) : [];
    }
    if (!_canSearchAll) return [];
    final response = await _loadLibrary(recursive: true, shuffle: shuffle, limit: limit);
    return response?.items ?? [];
  }

  Future<void> playLibraryItems(BuildContext context, WidgetRef ref, {bool shuffle = false}) async {
    if (!_canStart(context)) return;
    final selected = state.selectedPosters;
    final items = selected.isEmpty
        ? await showLoadingOverlay(context, callBack: (active) => _loadAllItems(active, shuffle: shuffle))
        : (shuffle ? selected.shuffled() : selected);
    if (items == null || !mounted || !context.mounted) return;

    final videos = items.where((item) => FladderItemType.playable.contains(item.type)).toList();
    if (videos.isNotEmpty) {
      await videos.playLibraryItems(context, ref, shuffle: shuffle);
    } else {
      JmsSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
    }
  }

  Future<void> playMusicItems(BuildContext context, WidgetRef ref, {bool shuffle = false}) async {
    if (!_canStart(context)) return;
    if (state.selectedPosters.isEmpty) {
      final queueSource = _createMusicQueueSource(shuffle: shuffle);
      if (queueSource == null) {
        JmsSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
        return;
      }
      await _playMusicFromQueueSource(context, ref, queueSource);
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

  bool get _canSearchAll =>
      state.folderOverwrite.isEmpty &&
      (_savedFilterIds?.isEmpty ?? (state.filters.searchQuery.isNotEmpty || state.filters.favourites == true));

  PlaybackQueueSource? _createMusicQueueSource({required bool shuffle}) {
    final ids = state.currentIds;
    if (ids.isEmpty && !_canSearchAll) return null;
    if (state.folderOverwrite.isNotEmpty && ids.length == 1 && state.folderOverwrite.included.single is PlaylistModel) {
      return PlaylistAudioQueueSource(playlistId: ids.single, limit: _libraryMusicRefillLimit, shuffle: shuffle);
    }
    return LibraryMusicQueueSource(
      libraryState: state,
      parentId: ids.isEmpty ? const [null] : ids,
      recursive: true,
      shuffle: shuffle,
      limit: _libraryMusicRefillLimit,
    );
  }

  PhotoQueueSource? createPhotoQueueSource({required bool shuffle}) {
    final ids = state.currentIds;
    if (ids.isEmpty && !_canSearchAll) return null;
    return PhotoQueueSource(
      libraryState: state,
      parentIds: ids.isEmpty ? null : ids,
      recursive: ids.isEmpty || state.filters.searchQuery.isNotEmpty ? true : state.filters.recursive,
      shuffle: shuffle,
      limit: _libraryPhotoFetchLimit,
    );
  }

  Future<void> _playMusicFromQueueSource(BuildContext context, WidgetRef ref, PlaybackQueueSource queueSource) async {
    final player = ref.read(videoPlayerProvider.notifier);
    bool inRoom() =>
        ref.read(videoPlayerProvider).syncPlayActive || ref.read(playBackModel)?.serverManagedQueue == true;
    if (inRoom()) return;
    // Reserve the choice without stopping the current track on a slow or cancelled lookup.
    final attempt = PlaybackDiagnostics.instance.startAttempt();
    final owns = player.reservePlaybackChoice(attempt);
    bool current() => mounted && context.mounted && owns() && !inRoom();

    final result = await showLoadingOverlay(
      context,
      callBack: (active) async {
        bool allowed() => active() && current();
        final queue = await queueSource.fetchQueue(
          _readerWhile(allowed),
          limit: _libraryMusicInitialQueueLimit,
          startIndex: 0,
        );
        if (!allowed()) return null;
        final model = queue.isEmpty
            ? null
            : await ref
                  .read(playbackModelHelper)
                  .createPlaybackModel(
                    context,
                    queue.first,
                    libraryQueue: queue,
                    queueSource: queueSource,
                    diagnosticAttempt: attempt,
                  );
        if (!allowed()) return null;
        return (model, queue, await model?.startDuration() ?? Duration.zero);
      },
    );
    if (result == null || !current() || !_canStart(context)) return;
    final (model, queue, start) = result;
    if (queue.isEmpty) {
      JmsSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
      return;
    }
    if (model != null && model.item.id == queue.first.id) {
      try {
        if (await player.loadAudioPlaybackItem(model, queue, 0, start, isCurrent: current)) return;
      } catch (_) {
        // Keep private server and file details out of the user-facing error.
      }
    }
    if (current()) JmsSnack.show(context.localized.errorOpeningMedia, context: context);
  }

  Future<void> viewGallery(BuildContext context, WidgetRef ref, {PhotoModel? selected, bool shuffle = false}) async {
    if (!_canStart(context)) return;
    final source = state.selectedPosters.isEmpty ? createPhotoQueueSource(shuffle: shuffle) : null;
    var photos = state.activePosters.whereType<PhotoModel>().toList();
    if (shuffle && source != null && photos.isNotEmpty) {
      final page = await showLoadingOverlay(context, callBack: (active) => source.fetchPhotos(_readerWhile(active)));
      if (page == null || !mounted || !context.mounted) return;
      photos = page.items;
    } else if (shuffle) {
      photos.shuffle();
    }
    if (photos.isEmpty) {
      JmsSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
      return;
    }
    await context.pushRoute(PhotoViewerRoute(items: photos, selected: selected?.id, photoQueueSource: source));
  }

  // Queue sources can make several requests. A late count must not start a page after cancellation.
  ProviderReader _readerWhile(bool Function() active) => <T>(provider) {
    if (!active()) throw StateError('Library operation ended');
    return ref.read(provider);
  };

  bool _canStart(BuildContext context) =>
      mounted && context.mounted && _cancelLoad == null && ModalRoute.of(context)?.isCurrent != false;

  /// The work starts only after this screen owns a dialog. A null result stops playback.
  Future<T?> showLoadingOverlay<T>(
    BuildContext context, {
    required Future<T> Function(bool Function() active) callBack,
  }) async {
    if (!_canStart(context)) return null;
    final owner = ModalRoute.of(context);
    final navigator = Navigator.of(context, rootNavigator: true);
    final generation = _refreshGeneration;
    final scope = state;
    final cancelled = Completer<void>();
    void cancel() {
      if (!cancelled.isCompleted) cancelled.complete();
    }

    final dialog = DialogRoute<void>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierDismissible: false,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 16,
            children: [
              const CircularProgressIndicator(),
              Flexible(child: Text(context.localized.fetchingLibrary, style: Theme.of(context).textTheme.titleMedium)),
              IconButton(
                tooltip: context.localized.cancel,
                onPressed: cancel,
                icon: const Icon(IconsaxPlusLinear.close_square),
              ),
            ],
          ),
        ),
      ),
    );
    bool active() =>
        !cancelled.isCompleted &&
        _isCurrent(generation) &&
        context.mounted &&
        !scope.shouldRefresh(state) &&
        owner?.isActive != false &&
        dialog.isCurrent;

    _cancelLoad = cancel;
    state = state.copyWith(fetchingItems: true);
    try {
      unawaited(navigator.push(dialog).whenComplete(cancel));
      final result = await Future.any<T?>([callBack(active), cancelled.future.then((_) => null)]);
      return active() ? result : null;
    } catch (_) {
      if (active()) JmsSnack.show(context.localized.errorOpeningMedia, context: context);
      return null;
    } finally {
      if (dialog.isActive) navigator.removeRoute(dialog);
      _cancelLoad = null;
      if (mounted) state = state.copyWith(fetchingItems: false);
    }
  }

  Future<void> openRandom(BuildContext context) async {
    final items = await showLoadingOverlay(
      context,
      callBack: (active) => _loadAllItems(active, shuffle: true, pickOne: true),
    );
    if (items == null || !_canStart(context)) return;
    if (items.isEmpty) {
      JmsSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
      return;
    }
    await items.first.navigateTo(context);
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
  bool countOnly = false,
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
    limit: countOnly ? 0 : ((limit ?? 0) > 0 ? limit : null),
    startIndex: (limit ?? 0) > 0 ? startIndex : null,
    enableTotalRecordCount: countOnly ? true : enableTotalRecordCount,
    enableImages: countOnly ? false : null,
    enableUserData: countOnly ? false : null,
    collapseBoxSetItems: false,
    studioIds: filters.studios.included.map((e) => e.id).toList(),
    sortBy: sortBy ?? (shuffle == true ? [ItemSortBy.random] : filters.sortingOption.toSortBy),
    sortOrder: [filters.sortOrder.sortOrder],
    fields: countOnly
        ? const []
        : {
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
