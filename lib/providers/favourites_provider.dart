import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/favourites_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';

final favouritesProvider = StateNotifierProvider<FavouritesNotifier, FavouritesModel>((ref) {
  ref.watch(userProvider.select((user) => (user?.id, user?.credentials.serverId, user?.credentials.url)));
  return FavouritesNotifier(ref);
});

class FavouritesNotifier extends StateNotifier<FavouritesModel> {
  FavouritesNotifier(this.ref) : super(FavouritesModel()) {
    ref.onAccountReset(clear);
    ref.listen(jellyfinWebSocketProvider, (previous, next) {
      next.whenData(_handleWebSocketEvent);
    });
  }

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);
  int _refreshGeneration = 0;

  bool _isCurrent(int generation) => mounted && generation == _refreshGeneration;

  bool _fetched = false;
  Timer? _refreshTimer;

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  void _handleWebSocketEvent(JellyfinWebSocketEvent event) {
    if (!_fetched) return;
    final favouriteIds = [...state.favourites.values.expand((items) => items), ...state.people].map((item) => item.id);
    final affected = switch (event) {
      JellyfinUserDataChanged() => event.isForUser(ref.read(userProvider)?.id) &&
          event.userDataByItemId.entries.any((entry) => entry.value.isFavourite != favouriteIds.contains(entry.key)),
      JellyfinLibraryChanged() => favouriteIds.any({...event.updatedIds, ...event.removedIds}.contains),
      JellyfinWebSocketReconnected() => true,
    };
    if (!affected) return;
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 750), () => unawaited(fetchFavourites()));
  }

  Future<void> fetchFavourites() async {
    if (!mounted || state.loading) return;
    final generation = ++_refreshGeneration;
    state = state.copyWith(loading: true);
    try {
      if (!_isCurrent(generation)) return;
      _fetched = true;
      await Future.wait([_fetchMediaFavourites(generation), _fetchPeople(generation)]);
    } finally {
      if (_isCurrent(generation)) state = state.copyWith(loading: false);
    }
  }

  Future<void> _fetchMediaFavourites(int generation) async {
    const kinds = [
      BaseItemKind.movie,
      BaseItemKind.episode,
      BaseItemKind.series,
      BaseItemKind.video,
      BaseItemKind.photo,
      BaseItemKind.book,
      BaseItemKind.photoalbum,
      BaseItemKind.musicalbum,
      BaseItemKind.audio,
    ];
    final rows = await Future.wait(kinds.map(_fetchType));
    if (_isCurrent(generation)) {
      state = state.copyWith(favourites: rows.expand((row) => row).toList().groupedItems);
    }
  }

  Future<List<ItemBaseModel>> _fetchType(BaseItemKind kind) async {
    return (await api.itemsGet(
          isFavorite: true,
          recursive: true,
          limit: 15,
          enableTotalRecordCount: false,
          fields: [
            ItemFields.overview,
            ItemFields.genres,
            ItemFields.parentid,
          ],
          includeItemTypes: [kind],
          sortOrder: [SortOrder.ascending],
          sortBy: [ItemSortBy.seriessortname, ItemSortBy.sortname, ItemSortBy.datelastcontentadded],
        ))
            .body
            ?.items ??
        [];
  }

  Future<void> _fetchPeople(int generation) async {
    final response = await api.personsGet(
      limit: 20,
      isFavorite: true,
    );
    if (_isCurrent(generation)) {
      final people = [...?response.body]..sort((a, b) {
          final byName = a.name.compareTo(b.name);
          return byName == 0 ? a.id.compareTo(b.id) : byName;
        });
      state = state.copyWith(people: people);
    }
  }

  void setSearch(String value) {
    state = state.copyWith(searchQuery: value);
  }

  void clear() {
    _refreshGeneration++;
    _fetched = false;
    _refreshTimer?.cancel();
    state = FavouritesModel();
  }
}
