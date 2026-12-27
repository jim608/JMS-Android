import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/control_panel/library_session.dart';
import 'package:jms/providers/service_provider.dart';

part 'directory_browser_provider.freezed.dart';
part 'directory_browser_provider.g.dart';

@riverpod
class DirectoryBrowser extends _$DirectoryBrowser {
  JellyService get api => ref.read(jellyApiProvider);

  int _request = 0;

  @override
  DirectoryBrowserModel build() {
    listenForLibrarySessionChanges(ref, () {
      _request++;
      state = const DirectoryBrowserModel();
    });
    ref.onDispose(() => _request++);
    return const DirectoryBrowserModel();
  }

  Future<void> fetchFolders(String? parent) => _browse(parent, root: false);
  Future<void> moveToRoot() => _browse(null, root: true);

  Future<void> _browse(String? path, {required bool root}) async {
    final request = ++_request;
    bool current() => ref.mounted && request == _request;
    state = state.copyWith(loading: true);
    try {
      String? parent;
      var drives = true;
      if (!root) {
        if (path == null || path.isEmpty) {
          path = (await api.defaultDirectoryGet()).body?.path;
        } else {
          drives = false;
          if (path != '/') {
            final response = await api.parentPathGet(path);
            parent = response.body;
            if (parent != null &&
                parent.trimLeft().startsWith('"') &&
                response.headers['content-type']?.toLowerCase().contains('application/json') == true) {
              try {
                final decoded = jsonDecode(parent);
                if (decoded is String) parent = decoded;
              } on FormatException {
                // Some servers return a plain path even for a JSON response.
              }
            }
          }
        }
        if (!current()) return;
      }
      final entries =
          (await (drives ? api.getDriveLocations() : api.directoryContentsGet(path: path, includeDirectories: true)))
              .body;
      if (!current()) return;
      state = DirectoryBrowserModel(
        parentFolder: drives ? entries?.firstOrNull?.path : parent,
        currentPath: path,
        paths: entries?.map((e) => e.path ?? '').toList() ?? [],
      );
    } catch (_) {
      if (!current()) return;
      state = state.copyWith(loading: false);
      rethrow;
    }
  }
}

@Freezed(copyWith: true)
abstract class DirectoryBrowserModel with _$DirectoryBrowserModel {
  const factory DirectoryBrowserModel({
    String? parentFolder,
    String? currentPath,
    @Default([]) List<String> paths,
    @Default(false) bool loading,
  }) = _DirectoryBrowserModel;
}
