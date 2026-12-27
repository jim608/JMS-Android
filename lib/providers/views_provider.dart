import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/models/views_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/request_limiter.dart';

//Known supported collection types
const enableCollectionTypes = {
  CollectionType.movies,
  CollectionType.books,
  CollectionType.tvshows,
  CollectionType.homevideos,
  CollectionType.boxsets,
  CollectionType.playlists,
  CollectionType.photos,
  CollectionType.livetv,
  CollectionType.folders,
  CollectionType.music,
  CollectionType.musicvideos,
};

final viewsProvider = StateNotifierProvider<ViewsNotifier, ViewsModel>((ref) {
  return ViewsNotifier(ref);
});

/// A null replacement removes an entry. Return null when the whole row is unchanged.
List<T>? patchDashboardRow<T extends Object>(List<T> row, T? Function(T) update) {
  List<T>? result;
  for (var i = 0; i < row.length; i++) {
    final item = row[i];
    final next = update(item);
    // Models can compare equal by ID even after their progress changes.
    if (result == null && identical(item, next)) continue;
    result ??= <T>[...row.take(i)];
    if (next != null) result.add(next);
  }
  return result;
}

class ViewsNotifier extends StateNotifier<ViewsModel> {
  ViewsNotifier(this.ref) : super(ViewsModel()) {
    ref.onAccountReset(clear);
    ref.listen(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) => clear());
    ref.listen(serverUrlProvider, (_, _) => clear());
  }

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);
  int _generation = 0;

  final _requests = LatestRequests();
  // Pull-to-refresh and WebSocket updates share the same request budget.
  final _recentRequests = RequestLimiter(4);

  Future<List<ViewModel>?> fetchLibraryList() async => (await fetchViews())?.views;

  Future<ViewsModel?>? _listing;

  Future<ViewsModel?> fetchViews() {
    if (!mounted) return Future.value();
    final generation = _generation;
    return _listing ??= _fetchViews(generation).whenComplete(() {
      if (generation == _generation) _listing = null;
    });
  }

  Future<ViewsModel?> _fetchViews(int generation) async {
    try {
      final response = await api.usersUserIdViewsGet();
      if (!mounted || generation != _generation) return null;
      if (!response.isSuccessful) return state;
      final showAllCollections = ref.read(clientSettingsProvider).showAllCollectionTypes;
      final previousViews = {for (final view in state.views) view.id: view};
      final newList = response.body?.items
              ?.map((e) => ViewModel.fromBodyDto(e, ref))
              .where((view) => showAllCollections || enableCollectionTypes.contains(view.collectionType))
              .map((e) => e.copyWith(recentlyAdded: previousViews[e.id]?.recentlyAdded))
              .toList() ??
          [];

      if (!mounted || generation != _generation) return null;
      final ordered = _applyLibraryOrdering(newList);
      final hidden = ref.read(userProvider)?.latestItemsExcludes.toSet();
      state = state.copyWith(
        views: ordered,
        dashboardViews: hidden == null ? [] : ordered.where((view) => !hidden.contains(view.id)).toList(),
        loading: false,
      );
      return state;
    } catch (e) {
      if (!mounted || generation != _generation) return null;
      return state.copyWith(loading: false);
    }
  }

  Future<void> fetchRecentlyAdded({Set<String> libraryIds = const {}}) async {
    if (!mounted) return;
    final generation = _generation;
    final showAllCollections = ref.read(clientSettingsProvider.select((value) => value.showAllCollectionTypes));
    final views = state.dashboardViews.where((view) => libraryIds.isEmpty || libraryIds.contains(view.id));
    if (views.isEmpty) return;
    final revision = _requests.startAll(views.map((view) => view.id));
    final recentlyAdded = <String, List<ItemBaseModel>>{};
    Timer? batch;

    bool current(String id) => mounted && generation == _generation && _requests.isLatest(id, revision);

    void publish() {
      batch = null;
      recentlyAdded.removeWhere((id, _) => !current(id));
      if (recentlyAdded.isEmpty) return;
      updateRecentlyAddedItems((view) => recentlyAdded[view.id]);
      recentlyAdded.clear();
    }

    Future<void> load(ViewModel view) async {
      if (!current(view.id)) return;
      try {
        final recents = await api.usersUserIdItemsLatestGet(
          parentId: view.id,
          imageTypeLimit: 1,
          limit: 16,
          includeItemTypes:
              (view.collectionType == CollectionType.books && !showAllCollections) ? [BaseItemKind.book] : null,
          enableImageTypes: [
            ImageType.primary,
            ImageType.backdrop,
            ImageType.thumb,
          ],
          fields: [
            ItemFields.parentid,
            ItemFields.mediastreams,
            ItemFields.mediasources,
            ItemFields.candelete,
            ItemFields.candownload,
            ItemFields.primaryimageaspectratio,
            ItemFields.overview,
          ],
        );
        final items = recents.body;
        if (!current(view.id) || !recents.isSuccessful || items == null) return;
        recentlyAdded[view.id] = items.map((item) => ItemBaseModel.fromBaseDto(item, ref)).toList();
        batch ??= Timer(const Duration(milliseconds: 16), publish);
      } catch (_) {
        // Keep this library's previous row if the request or conversion failed.
      }
    }

    await Future.wait(views.map((view) => _recentRequests.run(() => load(view))));
    batch?.cancel();
    publish();
  }

  void updateRecentlyAddedItems(List<ItemBaseModel>? Function(ViewModel) update) {
    // A library shared by both lists should only be processed once.
    final cache = Map<ViewModel, ViewModel>.identity();
    ViewModel apply(ViewModel view) => cache.putIfAbsent(view, () {
          final items = update(view);
          return items == null ? view : view.copyWith(recentlyAdded: items);
        });
    final views = patchDashboardRow(state.views, apply);
    final dashboardViews = patchDashboardRow(state.dashboardViews, apply);
    if (views != null || dashboardViews != null) {
      state = state.copyWith(views: views, dashboardViews: dashboardViews);
    }
  }

  List<ViewModel> _applyLibraryOrdering(List<ViewModel> views) {
    final orderedViews = ref.read(userProvider)?.userConfiguration?.orderedViews ?? [];
    if (orderedViews.isEmpty) return views;

    final viewMap = {for (var v in views) v.id: v};
    final ordered = <ViewModel>[];

    for (final id in orderedViews) {
      final view = viewMap.remove(id);
      if (view != null) ordered.add(view);
    }
    ordered.addAll(viewMap.values);
    return ordered;
  }

  void clear() {
    _generation++;
    _listing = null;
    _requests.clear();
    state = ViewsModel();
  }
}
