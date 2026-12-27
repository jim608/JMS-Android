import 'package:flutter/foundation.dart';

import 'package:chopper/chopper.dart';
import 'package:collection/collection.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/service_provider.dart';

/// One explicit, reviewed change to an existing library. The path endpoints
/// address a library by name, so verify that name still maps uniquely to its ID.
class LibraryPathChanges {
  LibraryPathChanges(this.original, this.draft);

  final VirtualFolderInfo original;
  final VirtualFolderInfo draft;

  late final _from = {...?original.locations};
  late final _to = {...?draft.locations};
  late final added = _to.difference(_from);
  late final removed = _from.difference(_to);

  Future<VirtualFolderInfo?> apply(JellyService api, bool Function() current) async {
    final name = draft.name;
    final id = draft.itemId;
    if (name == null ||
        name.trim().isEmpty ||
        name != original.name ||
        id == null ||
        id.isEmpty ||
        id != original.itemId ||
        original.locations == null ||
        _to.any((path) => path.trim().isEmpty)) {
      return null;
    }

    Future<VirtualFolderInfo?> readBack() async {
      if (!current()) return null;
      final response = await api.libraryVirtualFoldersGet();
      if (!current() || !response.isSuccessful) return null;
      final folder = response.body
          ?.where((f) => f.itemId == id || f.name?.toLowerCase() == name.toLowerCase())
          .singleOrNull;
      return folder?.itemId == id && folder?.name == name && folder?.locations != null ? folder : null;
    }

    // Reconcile a lost reply or partial success before any retry. Never remove
    // an unexpected path, or try to re-add one another administrator removed.
    var live = await readBack();
    if (live == null || !current()) return null;
    final paths = live.locations!.toSet();
    if (!paths.containsAll(_from.intersection(_to)) || !_from.union(_to).containsAll(paths)) return null;
    LibraryOptions? settings(VirtualFolderInfo f) => f.libraryOptions?.copyWith(pathInfos: const []);
    final wanted = settings(draft);
    if (wanted == null || settings(live) == null) return null;
    if (settings(live) != wanted) {
      if (settings(live) != settings(original) || wanted == settings(original)) return null;
      final result = await api.virtualFoldersUpdate(
        id: id,
        libraryOptions: wanted.copyWith(pathInfos: live.libraryOptions?.pathInfos),
      );
      if (!result.isSuccessful) return null;
      live = await readBack();
      if (live == null || settings(live) != wanted || !setEquals(live.locations?.toSet(), paths)) return null;
    }

    // Add first. Even a 204 is insufficient to unlink the previous location
    // until the server has returned the expected set of paths.
    for (final path in [..._to.difference(paths), ...paths.difference(_to)]) {
      if (!current()) return null;
      final add = _to.contains(path);
      final client = api.api.client;
      final request = Request(
        add ? 'POST' : 'DELETE',
        Uri.parse('/Library/VirtualFolders/Paths'),
        client.baseUrl,
        parameters: add ? const {} : {'name': name, 'path': path},
        body: add
            ? {
                'Name': name,
                'PathInfo': {'Path': path},
              }
            : null,
      );
      final result = await client.send<dynamic, dynamic>(request);
      if (!result.isSuccessful) return null;
      add ? paths.add(path) : paths.remove(path);
      live = await readBack();
      if (live == null || settings(live) != wanted || !setEquals(live.locations?.toSet(), paths)) return null;
    }
    return current() ? live : null;
  }
}
