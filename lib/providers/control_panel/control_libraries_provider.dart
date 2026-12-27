import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as jelly;
import 'package:jms/models/view_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/control_panel/library_path_changes.dart';
import 'package:jms/providers/control_panel/library_session.dart';
import 'package:jms/providers/service_provider.dart';

part 'control_libraries_provider.freezed.dart';
part 'control_libraries_provider.g.dart';

enum LibraryTypeLoad { ready, loading, failed }

enum LibrarySaveResult { saved, failed, stale, unverified }

@riverpod
class ControlLibraries extends _$ControlLibraries {
  JellyService get api => ref.read(jellyApiProvider);

  int _refresh = 0;
  int _selection = 0;
  jelly.VirtualFolderInfo? _original;
  Set<String>? _unverified;

  void _clearEdits() {
    _original = null;
    _unverified = null;
  }

  bool get _dirty => _original != null;

  LibraryPathChanges? get pathChanges {
    final folder = state.activeFolder, original = _original;
    if (folder == null || original == null || state.newVirtualFolder != null) return null;
    final changes = LibraryPathChanges(original, folder);
    return changes.added.isEmpty && changes.removed.isEmpty ? null : changes;
  }

  @override
  ControlLibrariesModel build() {
    void retire() {
      _refresh++;
      _selection++;
      _clearEdits();
    }

    ref.onDispose(retire);
    listenForLibrarySessionChanges(ref, () {
      retire();
      state = ControlLibrariesModel();
    });
    return ControlLibrariesModel();
  }

  Future<void> fetchInfo({bool clearSelected = false}) async {
    if (clearSelected) {
      _selection++;
      _clearEdits();
      state = state.copyWith(
        selectedLibrary: null,
        newVirtualFolder: null,
        availableOptions: null,
        virtualFolders: [],
        typeLoad: LibraryTypeLoad.ready,
      );
    }
    final request = ++_refresh;
    final selection = _selection;
    bool current() => ref.mounted && _refresh == request;
    try {
      final cultures = (await api.localizationCulturesGet()).body ?? [];
      if (!current()) return;
      final countries = (await api.localizationCountriesGet()).body ?? [];
      if (!current()) return;
      final listing = await api.libraryVirtualFoldersGet();
      final folders = listing.body;
      if (!current() || !listing.isSuccessful || folders == null) return;
      final libraries = folders.map((folder) => ViewModel.fromVirtualFolder(folder, ref)).toList();
      state = state.copyWith(availableLibraries: libraries, cultures: cultures, countries: countries);

      // A refresh must not discard an open draft or undo a newer tap.
      if (selection != _selection || _dirty || state.newVirtualFolder != null || state.selectedLibrary == null) return;
      final view = libraries.firstWhereOrNull((v) => v.id == state.selectedLibrary!.id);
      if (view == null) {
        _selection++;
        state = state.copyWith(selectedLibrary: null, virtualFolders: [], availableOptions: null);
        return;
      }
      final result = await api.librariesAvailableOptionsGet();
      final options = result.body;
      if (current() && selection == _selection && !_dirty && result.isSuccessful && options != null) {
        state = state.copyWith(selectedLibrary: view, virtualFolders: folders, availableOptions: options);
      }
    } catch (_) {
      if (current()) rethrow;
    }
  }

  bool ownsView(ViewModel view) => ref.mounted && state.availableLibraries.any((entry) => identical(entry, view));

  Future<bool?> selectLibrary(ViewModel library) async {
    if (!ownsView(library)) return null;
    final selection = ++_selection;
    bool current() => ref.mounted && selection == _selection;
    try {
      final result = await api.libraryVirtualFoldersGet();
      if (!current()) return null;
      final folders = result.body;
      if (!result.isSuccessful || folders == null || folders.where((f) => f.itemId == library.id).length != 1) {
        return false;
      }
      final availableOptions = await api.librariesAvailableOptionsGet();
      if (!current()) return null;
      if (!availableOptions.isSuccessful || availableOptions.body == null) return false;
      _refresh++;
      _clearEdits();
      state = state.copyWith(
        selectedLibrary: library,
        virtualFolders: folders,
        availableOptions: availableOptions.body,
        newVirtualFolder: null,
        typeLoad: LibraryTypeLoad.ready,
      );
      return true;
    } catch (_) {
      return current() ? false : null;
    }
  }

  Future<void> updateLibraryLocations(String? libraryId, List<String> locations) async {
    final current = state.activeFolder;
    if (current != null && current.itemId == libraryId) {
      _replace(current.copyWith(locations: locations));
    }
  }

  Future<void> updateSelectedLibraryOptions(jelly.LibraryOptions? options) async {
    final current = state.activeFolder;
    if (current != null && options != null) _replace(current.copyWith(libraryOptions: options));
  }

  void _replace(jelly.VirtualFolderInfo updated) {
    _original ??= state.activeFolder;
    if (state.newVirtualFolder != null) {
      state = state.copyWith(newVirtualFolder: updated);
    } else {
      state = state.copyWith(
        virtualFolders: [for (final f in state.virtualFolders) f.itemId == updated.itemId ? updated : f],
      );
    }
  }

  Future<void> updateNewFolder(jelly.VirtualFolderInfo? folder) async {
    if (state.newVirtualFolder == null) return;
    if (folder == null) _selection++;
    state = state.copyWith(newVirtualFolder: folder);
  }

  Future<LibrarySaveResult> commitLibraryOptions(
    String? libraryId,
    jelly.LibraryOptions? options, {
    jelly.VirtualFolderInfo? confirmed,
  }) async {
    final folder = state.activeFolder;
    if (folder == null || folder.itemId != libraryId || options == null || !identical(options, folder.libraryOptions)) {
      return LibrarySaveResult.stale;
    }
    if (!state.isSaveAble) return LibrarySaveResult.failed;
    final creating = state.newVirtualFolder != null;
    if (!creating && (libraryId == null || libraryId.isEmpty)) return LibrarySaveResult.failed;
    final selection = _selection;
    bool current() => ref.mounted && _selection == selection && identical(state.activeFolder, folder);
    // A failed or interrupted path operation may already have changed the server.
    // Only the same reviewed target can be retried until the user reloads.
    if (_unverified != null && !setEquals(_unverified, folder.locations?.toSet())) return LibrarySaveResult.unverified;
    final changes = pathChanges;
    if (changes != null && !identical(confirmed, folder)) return LibrarySaveResult.stale;
    try {
      if (changes != null) {
        _unverified = folder.locations?.toSet();
        final verified = await changes.apply(api, current);
        if (!current()) return LibrarySaveResult.stale;
        if (verified == null) return LibrarySaveResult.unverified;
        _refresh++;
        _replace(verified);
        _clearEdits();
        return LibrarySaveResult.saved;
      }
      final response = await (creating
          ? api.virtualFoldersPost(newFolder: folder, refreshLibrary: true)
          : api.virtualFoldersUpdate(id: libraryId!, libraryOptions: options));
      if (!current()) return LibrarySaveResult.stale;
      if (!response.isSuccessful) return LibrarySaveResult.failed;
    } catch (_) {
      if (!current()) return LibrarySaveResult.stale;
      return changes != null ? LibrarySaveResult.unverified : LibrarySaveResult.failed;
    }
    _refresh++;
    _clearEdits();
    if (creating) {
      // Creating the folder already succeeded. A failed list refresh must
      // not trigger another create or an unhandled background exception.
      await fetchInfo(clearSelected: true).catchError((Object _) {});
    }
    return LibrarySaveResult.saved;
  }

  Future<void> createNewLibrary() async {
    _selection++;
    _clearEdits();
    state = state.copyWith(
      selectedLibrary: null,
      availableOptions: null,
      typeLoad: LibraryTypeLoad.ready,
      newVirtualFolder: const jelly.VirtualFolderInfo(libraryOptions: jelly.LibraryOptions(enabled: true)),
    );
  }

  Future<void> updateNewLibraryType(CollectionTypeOptions selectedType) async {
    if (state.newVirtualFolder == null) return;
    final selection = ++_selection;
    state = state.copyWith(typeLoad: LibraryTypeLoad.loading);
    jelly.LibraryOptionsResultDto? availableOptions;
    try {
      final response = await api.librariesAvailableOptionsGet(
        libraryContentType: switch (selectedType) {
          CollectionTypeOptions.swaggerGeneratedUnknown =>
            LibrariesAvailableOptionsGetLibraryContentType.swaggerGeneratedUnknown,
          CollectionTypeOptions.movies => LibrariesAvailableOptionsGetLibraryContentType.movies,
          CollectionTypeOptions.tvshows => LibrariesAvailableOptionsGetLibraryContentType.tvshows,
          CollectionTypeOptions.music => LibrariesAvailableOptionsGetLibraryContentType.music,
          CollectionTypeOptions.musicvideos => LibrariesAvailableOptionsGetLibraryContentType.musicvideos,
          CollectionTypeOptions.homevideos => LibrariesAvailableOptionsGetLibraryContentType.homevideos,
          CollectionTypeOptions.boxsets => LibrariesAvailableOptionsGetLibraryContentType.boxsets,
          CollectionTypeOptions.books => LibrariesAvailableOptionsGetLibraryContentType.books,
          CollectionTypeOptions.mixed => LibrariesAvailableOptionsGetLibraryContentType.folders,
        },
        isNewLibrary: true,
      );
      if (response.isSuccessful) availableOptions = response.body;
    } catch (_) {
      // Keep the draft editable and require a successful type selection before save.
    }
    if (!ref.mounted || selection != _selection || state.newVirtualFolder == null) return;
    if (availableOptions == null) {
      state = state.copyWith(typeLoad: LibraryTypeLoad.failed);
      return;
    }
    state = state.copyWith(
      typeLoad: LibraryTypeLoad.ready,
      newVirtualFolder: state.newVirtualFolder!.copyWith(
        collectionType: selectedType,
        libraryOptions: state.newVirtualFolder?.libraryOptions?.copyWith(
          subtitleFetcherOrder: availableOptions.subtitleFetchers?.map((e) => e.name).nonNulls.toList(),
          localMetadataReaderOrder: availableOptions.metadataReaders?.map((e) => e.name).nonNulls.toList(),
          metadataSavers: [
            ...?availableOptions.metadataSavers?.where((e) => e.defaultEnabled == true).map((e) => e.name).nonNulls,
          ],
          disabledLocalMetadataReaders: [
            ...?availableOptions.metadataReaders?.where((e) => e.defaultEnabled == false).map((e) => e.name).nonNulls,
          ],
          typeOptions: availableOptions.typeOptions
              ?.map(
                (e) => jelly.TypeOptions(
                  type: e.type,
                  metadataFetchers: e.metadataFetchers
                      ?.map((e) => e.defaultEnabled == true ? e.name : null)
                      .nonNulls
                      .toList(),
                  metadataFetcherOrder: e.metadataFetchers?.map((e) => e.name).nonNulls.toList(),
                  imageFetcherOrder: e.imageFetchers?.map((e) => e.name).nonNulls.toList(),
                  imageFetchers: e.imageFetchers
                      ?.map((e) => e.defaultEnabled == true ? e.name : null)
                      .nonNulls
                      .toList(),
                ),
              )
              .toList(),
        ),
      ),
      availableOptions: availableOptions,
    );
  }
}

@Freezed(copyWith: true)
abstract class ControlLibrariesModel with _$ControlLibrariesModel {
  const ControlLibrariesModel._();

  factory ControlLibrariesModel({
    @Default(LibraryTypeLoad.ready) LibraryTypeLoad typeLoad,
    @Default([]) List<ViewModel> availableLibraries,
    ViewModel? selectedLibrary,
    jelly.VirtualFolderInfo? newVirtualFolder,
    @Default([]) List<jelly.CultureDto> cultures,
    @Default([]) List<jelly.CountryInfo> countries,
    @Default([]) List<jelly.VirtualFolderInfo> virtualFolders,
    jelly.LibraryOptionsResultDto? availableOptions,
  }) = _ControlLibrariesModel;

  jelly.VirtualFolderInfo? get activeFolder =>
      newVirtualFolder ??
      (selectedLibrary == null ? null : virtualFolders.firstWhereOrNull((f) => f.itemId == selectedLibrary!.id));

  bool get isSaveAble {
    if (typeLoad != LibraryTypeLoad.ready) return false;
    if (newVirtualFolder != null) {
      final locations = newVirtualFolder?.locations;
      if (locations == null || locations.isEmpty) {
        return false;
      }
      if (currentCollectionType == null) {
        return false;
      }
      if (newVirtualFolder?.name?.trim().isNotEmpty != true) {
        return false;
      }
      if (newVirtualFolder?.libraryOptions == null) {
        return false;
      }
      return true;
    }
    return true;
  }

  List<String> get metadataSaverNames => <String>{
    ...?availableOptions?.metadataSavers?.map((saver) => saver.name).nonNulls,
    ...?activeFolder?.libraryOptions?.metadataSavers,
  }.where((name) => name.trim().isNotEmpty).toList();

  CollectionType? get currentCollectionType {
    if (typeLoad != LibraryTypeLoad.ready) return null;
    if (newVirtualFolder == null) return selectedLibrary?.collectionType;
    return switch (newVirtualFolder?.collectionType) {
      CollectionTypeOptions.movies => CollectionType.movies,
      CollectionTypeOptions.tvshows => CollectionType.tvshows,
      CollectionTypeOptions.music => CollectionType.music,
      CollectionTypeOptions.musicvideos => CollectionType.musicvideos,
      CollectionTypeOptions.homevideos => CollectionType.homevideos,
      CollectionTypeOptions.boxsets => CollectionType.boxsets,
      CollectionTypeOptions.books => CollectionType.books,
      CollectionTypeOptions.mixed => CollectionType.folders,
      CollectionTypeOptions.swaggerGeneratedUnknown || null => null,
    };
  }
}
