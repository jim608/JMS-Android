import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/request_limiter.dart';

/// A mixed selection can only add missing items. Removing requires unambiguous
/// target entry IDs, which may differ from the source playlist's entry IDs.
class ListMembership {
  final int selected;
  final List<String> ids;
  final bool remove;
  const ListMembership(this.selected, this.ids, {this.remove = false});

  bool get needsEntryChoice => remove && ids.isEmpty;
  bool? get checked => remove
      ? true
      : ids.length == selected
      ? false
      : null;
}

typedef MediaLists<T extends ItemBaseModel> = AsyncValue<List<T>>;

abstract class MediaListsNotifier<T extends ItemBaseModel> extends StateNotifier<MediaLists<T>> {
  MediaListsNotifier(this.ref, this._kind, this._decode) : super(const AsyncLoading<Never>()) {
    ref.watch(userProvider.select((user) => (user?.id, user?.credentials)));
    ref.watch(serverUrlProvider);
    ref.watch(offlineStateProvider);
  }

  final Ref ref;
  final BaseItemKind _kind;
  final T Function(BaseItemDto, Ref) _decode;
  late final _api = ref.read(jellyApiProvider);
  final _slots = RequestLimiter(4);
  final _lookups = <String, Future<ListMembership?>>{};
  final _writing = <String>{};
  Future<void>? _catalog;
  List<String> _ids = const [];
  final _wanted = <String, Set<String?>>{};
  int _generation = 0;

  bool get _playlist => _kind == BaseItemKind.playlist;
  bool get _online => mounted && ref.mounted && ref.read(userProvider) != null && !ref.read(offlineStateProvider);
  int get generation => _generation;

  void release(int generation) {
    if (_generation != generation) return;
    _generation++;
    _lookups.clear();
    _ids = const [];
    _wanted.clear();
  }

  Future<void> setItems(List<ItemBaseModel> items) {
    if (!mounted) return Future.value();
    release(_generation);
    // Preserve selection order for playlists, including distinct occurrences.
    _ids = List.unmodifiable([
      for (final item in items)
        if ((_wanted[item.id] ??= {}).add(_playlist && item.playlistId?.isNotEmpty == true ? item.playlistId : null))
          item.id,
    ]);
    state = const AsyncLoading<Never>();
    return _catalog ??= _loadCatalog().whenComplete(() => _catalog = null);
  }

  Future<void> _loadCatalog() async {
    try {
      if (!_online) throw const FormatException();
      final response = await _api.usersUserIdItemsGet(recursive: true, includeItemTypes: [_kind]);
      if (!mounted) return;
      final rows = response.body?.items;
      if (!response.isSuccessful || rows == null) throw const FormatException();
      final groups = <String, T>{};
      for (final row in rows) {
        final id = row.id;
        if (id != null && id.isNotEmpty) groups.putIfAbsent(id, () => _decode(row, ref));
      }
      state = AsyncData(List.unmodifiable(groups.values));
    } catch (_) {
      if (mounted) state = AsyncError(StateError('Unable to load lists'), StackTrace.empty);
    }
  }

  /// Only visible rows request membership. New selections and closed dialogs
  /// invalidate queued work even if music navigation still owns the catalog.
  Future<ListMembership?> membership(T group, {bool retry = false}) {
    final id = group.id;
    if (retry) _lookups.remove(id);
    final generation = _generation;
    return _lookups[id] ??= _slots.run(() async {
      if (!_online || generation != _generation || _ids.isEmpty || _wanted.containsKey('')) return null;
      try {
        if (_playlist) {
          final result = await _api.playlistsPlaylistIdItemsGet(
            playlistId: id,
            enableImages: false,
            enableUserData: false,
            fields: const [],
          );
          final page = result.body;
          if (!_online ||
              generation != _generation ||
              !result.isSuccessful ||
              page == null ||
              (page.totalRecordCount ?? page.items.length) != page.items.length ||
              (page.startIndex ?? 0) != 0) {
            return null;
          }
          return _matchPlaylist(page.items);
        }
        final result = await _api.usersUserIdItemsGet(parentId: id);
        final rows = result.body?.items;
        if (!_online ||
            generation != _generation ||
            !result.isSuccessful ||
            rows == null ||
            (result.body?.totalRecordCount ?? rows.length) != rows.length ||
            (result.body?.startIndex ?? 0) != 0) {
          return null;
        }
        final present = <String>{};
        for (final row in rows) {
          final key = row.id;
          if (key == null || key.isEmpty) return null;
          if (_wanted.containsKey(key)) present.add(key);
        }
        if (present.isEmpty) return ListMembership(_ids.length, _ids);
        final missing = _ids.where((id) => !present.contains(id)).toList();
        return missing.isNotEmpty
            ? ListMembership(_ids.length, missing)
            : ListMembership(_ids.length, _ids, remove: true);
      } catch (_) {
        return null;
      }
    });
  }

  ListMembership? _matchPlaylist(List<ItemBaseModel> entries) {
    final targets = <String, List<String?>>{};
    for (final row in entries) {
      if (row.id.isEmpty) return null;
      if (_wanted.containsKey(row.id)) (targets[row.id] ??= []).add(row.playlistId);
    }
    if (targets.isEmpty) return ListMembership(_ids.length, _ids);

    final available = targets.map((id, entries) => MapEntry(id, entries.length));
    final missing = <String>[];
    for (final id in _ids) {
      final remaining = available[id] ?? 0;
      if (remaining == 0) {
        missing.add(id);
      } else {
        available[id] = remaining - 1;
      }
    }
    if (missing.isNotEmpty) return ListMembership(_ids.length, missing);

    final removals = <String>{};
    for (final entry in targets.entries) {
      final wanted = _wanted[entry.key]!;
      // Extra copies must match explicit entries, never an arbitrary sibling.
      final ids = entry.value.nonNulls;
      removals.addAll(entry.value.length == wanted.length ? ids : ids.where(wanted.contains));
    }
    if (removals.length != _ids.length || removals.contains('')) {
      return ListMembership(_ids.length, const [], remove: true);
    }
    return ListMembership(_ids.length, removals.toList(), remove: true);
  }

  Future<bool?> apply(T group, Future<ListMembership?> lookup) async {
    final id = group.id;
    if (!_online || _lookups[id] != lookup || !_writing.add(id)) return null;
    try {
      final change = await lookup;
      if (!_online || change == null || change.needsEntryChoice || _lookups[id] != lookup) return null;
      final ids = change.ids;
      final result = switch ((_playlist, change.remove)) {
        (true, true) => await _api.playlistsPlaylistIdItemsDelete(playlistId: id, entryIds: ids),
        (true, false) => await _api.playlistsPlaylistIdItemsPost(playlistId: id, ids: ids),
        (false, true) => await _api.collectionsCollectionIdItemsDelete(collectionId: id, ids: ids),
        (false, false) => await _api.collectionsCollectionIdItemsPost(collectionId: id, ids: ids),
      };
      if (!_online || _lookups[id] != lookup) return null;
      _lookups.remove(id);
      return result.isSuccessful;
    } catch (_) {
      if (_lookups[id] != lookup || !_online) return null;
      _lookups.remove(id);
      return false;
    } finally {
      _writing.remove(id);
    }
  }

  Future<bool?> create(String value) async {
    final name = value.trim();
    final generation = _generation;
    if (!_online || name.isEmpty || _ids.isEmpty || _wanted.containsKey('') || !_writing.add('')) {
      return null;
    }
    try {
      final ids = _ids;
      final result = _playlist
          ? await _api.playlistsPost(name: name, ids: ids, body: null)
          : await _api.collectionsPost(name: name, ids: ids);
      if (!_online || generation != _generation) return null;
      if (result.isSuccessful) {
        _lookups.clear();
        await _loadCatalog();
      }
      return result.isSuccessful;
    } catch (_) {
      return generation == _generation && _online ? false : null;
    } finally {
      _writing.remove('');
    }
  }
}
