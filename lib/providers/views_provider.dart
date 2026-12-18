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

class ViewsNotifier extends StateNotifier<ViewsModel> {
  ViewsNotifier(this.ref) : super(ViewsModel());

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);
  int _generation = 0;

  final _requests = LatestRequests();
  // Pull-to-refresh and WebSocket updates share the same request budget.
  final _recentRequests = RequestLimiter(4);

  Future<List<ViewModel>?> fetchLibraryList() async => (await fetchViews())?.views;

  Future<ViewsModel?> fetchViews() async {
    if (!mounted || state.loading) return null;
    final generation = _generation;
    try {
      final showAllCollections = ref.read(clientSettingsProvider.select((value) => value.showAllCollectionTypes));
      final response = await api.usersUserIdViewsGet();
      if (!mounted || generation != _generation) return null;
      if (!response.isSuccessful) return state;
      final previousViews = {for (final view in state.views) view.id: view};
      final newList = response.body?.items
              ?.map((e) => ViewModel.fromBodyDto(e, ref))
              .where((element) => showAllCollections ? true : enableCollectionTypes.contains(element.collectionType))
              .map((e) => e.copyWith(recentlyAdded: previousViews[e.id]?.recentlyAdded))
              .toList() ??
          [];

      if (!mounted || generation != _generation) return null;
      state = state.copyWith(
          views: _applyLibraryOrdering(newList), dashboardViews: _dashboardViews(newList), loading: false);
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
      ViewModel withRecents(ViewModel view) =>
          recentlyAdded.containsKey(view.id) ? view.copyWith(recentlyAdded: recentlyAdded[view.id]) : view;

      state = state.copyWith(
        views: state.views.map(withRecents).toList(),
        dashboardViews: state.dashboardViews.map(withRecents).toList(),
      );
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

  void updateRecentlyAddedItems(ItemBaseModel Function(ItemBaseModel) update) {
    ViewModel updateView(ViewModel view) => view.copyWith(recentlyAdded: view.recentlyAdded.map(update).toList());

    state = state.copyWith(
      views: state.views.map(updateView).toList(),
      dashboardViews: state.dashboardViews.map(updateView).toList(),
    );
  }

  void removeRecentlyAddedItems(Set<String> ids) {
    if (ids.isEmpty) return;
    ViewModel removeFromView(ViewModel view) =>
        view.copyWith(recentlyAdded: view.recentlyAdded.where((item) => !ids.contains(item.id)).toList());

    state = state.copyWith(
      views: state.views.map(removeFromView).toList(),
      dashboardViews: state.dashboardViews.map(removeFromView).toList(),
    );
  }

  List<ViewModel> _dashboardViews(List<ViewModel> views) => _applyLibraryOrdering(
      views.where((element) => !(ref.read(userProvider)?.latestItemsExcludes.contains(element.id) ?? true)).toList());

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
    _requests.clear();
    state = ViewsModel();
  }
}
