import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' hide ConnectionState;

import 'package:background_downloader/background_downloader.dart';
import 'package:collection/collection.dart';
import 'package:drift_db_viewer/drift_db_viewer.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/api_result.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/artist_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/items/season_model.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/models/items/trick_play_model.dart';
import 'package:jms/models/syncing/database_item.dart';
import 'package:jms/models/syncing/download_stream.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/models/syncing/transcode_download_model.dart';
import 'package:jms/models/syncing/transcode_music_download_model.dart';
import 'package:jms/models/video_stream_model.dart';
import 'package:jms/profiles/default_profile.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/rewatch_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/sync/smart_download_provider.dart';
import 'package:jms/providers/video_player_provider.dart' show playBackModel;
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync/background_download_provider.dart';
import 'package:jms/providers/sync/sync_provider_media.dart';
import 'package:jms/providers/sync/sync_provider_overlay.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/util/duration_extensions.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/string_extensions.dart';
import 'package:jms/util/jms_test_profile_policy.dart';

part 'sync/smart_downloads.dart';

final syncProvider = StateNotifierProvider<SyncNotifier, SyncSettingsModel>((ref) => throw UnimplementedError());

final downloadTasksProvider = StateProvider.family<DownloadStream, String?>((ref, id) => DownloadStream.empty());

// Reuse a single stat while a row is visible. A task event invalidates only
// its own file. Explicit library refreshes also pick up external changes.
final syncFileLengthProvider = Provider.autoDispose.family<int?, SyncedItem>((ref, item) {
  if (item.path?.isNotEmpty != true || item.videoFileName?.isNotEmpty != true) return null;
  ref.watch(downloadTasksProvider(item.id));
  try {
    final stat = item.videoFile.statSync();
    return stat.type == FileSystemEntityType.file ? stat.size : null;
  } on FileSystemException {
    return null;
  }
});

final activeDownloadTasksProvider = StateProvider<List<DownloadTask>>((ref) {
  return [];
});

const syncPathKey = "syncPathKey";

Future<String?> pickSyncDirectory({required String dialogTitle, String? initialDirectory}) async {
  if (kIsWeb) return null;
  if (Platform.isAndroid) {
    // The offline downloader still needs a filesystem path for Android storage.
    return FilePickerPlatform.instance.getDirectoryPath(dialogTitle: dialogTitle, initialDirectory: initialDirectory);
  }
  final directory = await FilePicker.pickDirectory(dialogTitle: dialogTitle, initialDirectory: initialDirectory);
  return directory != null && directory.isScheme('file') ? path.normalize(directory.toFilePath()) : null;
}

class _DownloadPreparation {
  _DownloadPreparation(this.directory);
  final String directory;
  late final Future<bool?> result;
  Future<bool>? submitted;
  bool cancelled = false;
}

class _OfflineTrickPlay {
  _OfflineTrickPlay(this.isCurrentAccount);

  final _cancelled = Completer<void>();
  final bool Function() isCurrentAccount;
  http.Client? client;
  Future<bool>? enqueue;
  Future<void>? done;

  bool get isCancelled => _cancelled.isCompleted;
  bool get isCurrent => !isCancelled && isCurrentAccount();

  void cancel() {
    if (!isCancelled) _cancelled.complete();
    closeClient();
  }

  void closeClient() {
    client?.close();
    client = null;
  }

  Future<T?> requestMetadata<T>(Future<T> response) => Future.any([
        response.timeout(const Duration(seconds: 10)),
        _cancelled.future.then<T?>((_) => null),
      ]);

  Future<void> waitForCancellation() async {
    cancel();
    await enqueue?.then<void>((_) {}, onError: (Object _) {});
    await done;
  }
}

class SyncNotifier extends StateNotifier<SyncSettingsModel> {
  SyncNotifier(this.ref, this.mobileDirectory, {AppDatabase? database})
      : _db = database ?? AppDatabase(ref),
        super(SyncSettingsModel()) {
    _init();
  }

  final Ref ref;
  final AppDatabase _db;
  final Directory mobileDirectory;
  final String subPath = "Synced";

  int _offlineAccountEpoch = 0;
  final _replayingUserData = <(String, String)>{};
  final _replayRequested = <(String, String)>{};

  StreamSubscription<List<SyncedItem?>>? _subscription;
  int _queryGeneration = 0;
  final _offlineTrickPlay = <String, _OfflineTrickPlay>{};
  final _preparingDownloads = <(int, String), _DownloadPreparation>{};
  final _removing = <String>{};
  int _removalRevision = 0;

  @override
  set state(SyncSettingsModel value) {
    super.state = value;
    updateSyncStates();
  }

  bool _matchesDownloadAccount(AccountModel user, String? serverUrl) {
    if (!mounted) return false;
    final current = ref.read(userProvider);
    return current?.id == user.id &&
        current?.credentials == user.credentials &&
        ref.read(serverUrlProvider) == serverUrl;
  }

  Future<void> updateSyncStates() async {
    if (!mounted) return;
    final account = ref.read(userProvider);
    if (account == null || account.credentials.serverId.isEmpty) return;
    final server = ref.read(serverUrlProvider);
    if (server == null || server.isEmpty || ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
    final credentials = account.credentials;
    final target = (account.id, credentials.serverId);
    final epoch = _offlineAccountEpoch;

    bool isCurrent() {
      if (!mounted || epoch != _offlineAccountEpoch) return false;
      final current = ref.read(userProvider);
      return current?.id == account.id && current?.credentials == credentials && ref.read(serverUrlProvider) == server;
    }

    if (!_replayingUserData.add(target)) {
      _replayRequested.add(target);
      return;
    }

    http.Client? client;
    try {
      final headers = credentials.header(ref);
      var changedDuringReplay = false;
      do {
        _replayRequested.remove(target);
        changedDuringReplay = false;
        final rows = await _db.pendingUserData(account.id);
        if (!isCurrent()) return;
        for (final row in rows) {
          final body = await _readPendingUserData(row, credentials.serverId);
          if (!isCurrent()) return;
          if (body == null) continue;
          final uri = buildServerUriFromBase(server,
              pathSegments: ['UserItems', row.id, 'UserData'], queryParameters: {'userId': account.id});
          if (uri == null || ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
          client ??= http.Client();
          final accepted = await JellyService.postOfflineUserData(
            client: client,
            uri: uri,
            headers: headers,
            itemId: row.id,
            body: body,
          ).timeout(const Duration(seconds: 15));
          if (!isCurrent() || !accepted) return;
          final acknowledged = await _db.acknowledgeUserData(row);
          if (!isCurrent()) return;
          changedDuringReplay |= acknowledged == 0;
        }
      } while (changedDuringReplay || _replayRequested.contains(target));
    } catch (error) {
      log('Could not replay offline user data: ${error.runtimeType}');
    } finally {
      client?.close();
      _replayingUserData.remove(target);
      if (_replayRequested.remove(target) && mounted && !isCurrent()) {
        final current = ref.read(userProvider);
        if (current?.id == account.id && current?.credentials.serverId == credentials.serverId) {
          unawaited(updateSyncStates());
        }
      }
    }
  }

  Future<UserData?> _readPendingUserData(PendingUserData pending, String serverId) async {
    final directory = pending.path;
    if (directory == null) return null;
    try {
      final source = jsonDecode(await File(path.join(directory, 'data.json')).readAsString());
      if (source is! Map || source['ServerId'] != serverId) return null;
      final data = jsonDecode(pending.data);
      return data is String ? UserData.fromJson(data) : null;
    } catch (_) {
      return null;
    }
  }

  void _offlineAccountChanged() {
    _offlineAccountEpoch++;
    ref.invalidate(downloadTasksProvider);
    ref.invalidate(activeDownloadTasksProvider);
    ref.invalidate(syncFileLengthProvider);
    _cancelOfflineTrickPlayForAccountChange();
    scheduleMicrotask(() {
      if (mounted) {
        unawaited(updateSyncStates());
        unawaited(resumeSmartDownloads());
      }
    });
  }

  void _init() {
    ref.listen(
      userProvider,
      (previous, next) {
        if (previous?.id != next?.id || previous?.credentials != next?.credentials) {
          _offlineAccountChanged();
        }
        if (previous?.id != next?.id || previous?.credentials.serverId != next?.credentials.serverId) {
          _initializeQueryStream();
        }
        if (previous?.canDownload != true && next?.canDownload == true) {
          scheduleMicrotask(resumeSmartDownloads);
        }
      },
    );
    ref.listen(serverUrlProvider, (previous, next) {
      if (previous != next) _offlineAccountChanged();
    });

    ref.listen(connectivityStatusProvider, (_, next) {
      if (next != ConnectionState.offline) {
        updateSyncStates();
        // The derived offline provider may still hold the old state while
        // connectivity listeners are being notified.
        scheduleMicrotask(resumeSmartDownloads);
      }
    });
    scheduleMicrotask(resumeSmartDownloads);
    _initializeQueryStream();
  }

  void _initializeQueryStream() async {
    final generation = ++_queryGeneration;
    _subscription?.cancel();
    state = state.copyWith(items: []);

    final account = ref.read(userProvider);
    if (account == null) return;
    // Only legacy files without a known server need this ambiguity check.
    // Resolve it once per sign-in, not once per row or progress callback.
    try {
      final preferences = SharedHelper(sharedPreferences: ref.read(sharedPreferencesProvider));
      _db.sharedUserId = preferences.getAccounts().any(
        (saved) => saved.id == account.id && !saved.sameIdentity(account),
      );
    } catch (_) {
      _db.sharedUserId = true;
    }
    await cleanUpEmptyDatabaseEntries();

    if (!mounted || generation != _queryGeneration) return;
    _subscription = _db.getParentItems.watch().listen((items) {
      if (mounted && generation == _queryGeneration) state = state.copyWith(items: items.nonNulls.toList());
    });
  }

  late final JellyService api = ref.read(jellyApiProvider);

  String? get savePath => JmsTestProfilePolicy.enabled
      ? mobileDirectory.path
      : !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
      ? ref.read(clientSettingsProvider.select((value) => value.syncPath))
      : mobileDirectory.path;

  Directory get mainDirectory => Directory(path.join(savePath ?? '', subPath));

  Directory? _userDirectory(String? user) =>
      savePath == null || !validOfflineId(user) ? null : Directory(path.join(mainDirectory.path, user!));

  Directory? get saveDirectory {
    if (kIsWeb) return null;
    try {
      final folder = _userDirectory(ref.read(userProvider)?.id ?? 'UnknownUser');
      if (folder == null || !path.isAbsolute(folder.path)) return null;
      folder.createSync(recursive: true);
      File(path.join(folder.path, '.nomedia')).createSync();
      return folder;
    } on FileSystemException {
      log('Could not access the offline folder.');
      return null;
    }
  }

  String? get syncPath => saveDirectory?.path;

  Future<int> get directorySize async {
    final owner = _db.userId;
    final epoch = _offlineAccountEpoch;
    final root = savePath;
    final folder = _userDirectory(owner);
    bool current() => _currentLibrary(epoch, owner) && root == savePath;
    if (root == null || folder == null || !path.isAbsolute(folder.path)) return 0;
    if (!await _plainFolder(mainDirectory.path) || !await _plainFolder(folder.path) || !await folder.exists()) return 0;
    final hidden = <String>{};
    if (_db.serverId.isNotEmpty || _db.sharedUserId) {
      final checked = <String>{};
      if (!current()) return 0;
      for (final row in await _db.downloadLocations()) {
        if (!current()) return 0;
        final location = row.path;
        if (location == null || !path.isWithin(folder.path, location)) continue;
        if (!await _ownedFolder(root, owner, row.id, location, checked) || !current() || !_db.owns(row)) {
          hidden.add(path.canonicalize(location));
        }
      }
    }
    var bytes = 0;
    await for (final entry in folder.list(recursive: true, followLinks: false)) {
      if (!current()) return 0;
      if (entry is File && (hidden.isEmpty || !_covered(hidden, entry.path))) {
        final info = await entry.stat();
        if (info.type == FileSystemEntityType.file) bytes += info.size;
      }
    }
    return current() ? bytes : 0;
  }

  @override
  void dispose() {
    _cancelOfflineTrickPlayForAccountChange();
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    if (!mounted) return;
    ref.invalidate(syncFileLengthProvider);
    final generation = _queryGeneration;
    final items = await _db.getParentItems.get();
    if (mounted && generation == _queryGeneration) state = state.copyWith(items: items.nonNulls.toList());
  }

  bool _currentLibrary(int epoch, String user) =>
      mounted && epoch == _offlineAccountEpoch && user.isNotEmpty && _db.userId == user;

  Future<List<SyncedItem>> getNestedChildren(SyncedItem? item) => _readLibrary([?item], includeRoots: false);

  Future<List<SyncedItem>> getOfflineLibrary(List<SyncedItem> items) => _readLibrary(items, includeRoots: true);

  Future<List<SyncedItem>> _readLibrary(List<SyncedItem> items, {required bool includeRoots}) async {
    if (!mounted || items.isEmpty) return [];
    final account = _db.userId;
    final visible = state.items;
    final roots = [
      for (final (index, item) in items.indexed)
        if (item.userId == account && ((index < visible.length && identical(item, visible[index])) || _db.owns(item)))
          item,
    ];
    if (roots.isEmpty || account.isEmpty) return [];
    final epoch = _offlineAccountEpoch;
    bool current() => _currentLibrary(epoch, account);
    bool playlist(SyncedItem item) => item.itemModel?.type == FladderItemType.playlist;
    final trees = await _db.descendantsByRoot(roots.whereNot(playlist).map((item) => item.id));
    if (!current()) return [];
    final overlays = <String, List<String>>{};
    for (final root in roots.where(playlist)) {
      overlays[root.id] = await root.getPlaylistChildIdsAsync();
      if (!current()) return [];
    }
    if (overlays.isNotEmpty) {
      // Resolve each row once, even if it appears on multiple playlists and in
      // its album. Rebuild from the original IDs so repeats and ordering survive.
      final tracks = {
        for (final group in trees.values)
          for (final child in group)
            if (child.itemModel is AudioModel) child.id: child,
      };
      final missing = overlays.values.expand((ids) => ids).whereNot(tracks.containsKey).toSet();
      if (missing.isNotEmpty) {
        tracks.addAll(await _db.playlistItems(missing, current));
        if (!current()) return [];
      }
      for (final entry in overlays.entries) {
        trees[entry.key] = [
          for (final id in entry.value)
            if (tracks[id] case final track? when track.itemModel is AudioModel) track,
        ];
      }
    }
    return [for (final root in roots) ...?trees[root.id], if (includeRoots) ...roots];
  }

  Future<List<SyncedItem>> getChildren(String parentId) => _db.getChildren(parentId);

  Future<List<SyncedItem>> getChildrenForItem(SyncedItem item) async {
    final epoch = _offlineAccountEpoch;
    if (!_currentLibrary(epoch, item.userId)) return [];
    if (item.itemModel?.type == FladderItemType.playlist) return getNestedChildren(item);
    final children = await getChildren(item.id);
    return _currentLibrary(epoch, item.userId) ? children : [];
  }

  Future<List<SyncedItem>> getSiblings(SyncedItem syncedItem) async {
    if (syncedItem.parentId == null) return [];
    return getChildren(syncedItem.parentId!);
  }

  Future<SyncedItem?> getSyncedItem(String? id) async {
    if (id == null || !mounted) return null;
    final epoch = _offlineAccountEpoch;
    final item = await _db.getItem(id).getSingleOrNull();
    return mounted && epoch == _offlineAccountEpoch ? item : null;
  }

  Stream<SyncedItem?> watchItem(String id) => _db.watchItem(id);

  Future<SyncedItem> refreshSyncItem(SyncedItem item) async {
    final catalog = _OfflineCatalog(this);
    bool currentAccount() => catalog.current && catalog.owner == item.userId;
    if (!currentAccount()) return item;
    ref.invalidate(syncFileLengthProvider);
    if (ref.read(offlineStateProvider)) return await getSyncedItem(item.id) ?? item;
    final itemsToSync = [item, ...await getNestedChildren(item)];
    for (final itemToSync in itemsToSync) {
      if (!currentAccount() || ref.read(offlineStateProvider)) break;
      final response = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGetBaseItem(itemId: itemToSync.id);
      if (response.statusCode == 202 || !currentAccount()) break;
      final data = response.body;
      if (!response.isSuccessful || data == null || data.id != itemToSync.id) continue;
      final parentId = itemToSync.parentId;
      final parent = parentId == null ? null : await getSyncedItem(parentId);
      final metadata = await catalog.prepare(data, parent: parent, existing: itemToSync);
      if (!currentAccount()) break;
      if (metadata == null) continue;
      await _db.refreshMetadata(
        itemToSync,
        metadata.copyWith(userData: UserData.determineLastUserData([itemToSync.userData, metadata.userData])),
      );
    }
    return currentAccount() ? await getSyncedItem(item.id) ?? item : item;
  }

  Future<void> addSyncItem(BuildContext? context, ItemBaseModel item) async {
    final epoch = _offlineAccountEpoch;
    if (context == null) return;
    bool current() => mounted && epoch == _offlineAccountEpoch && context.mounted;
    try {
      if (saveDirectory == null) {
        final selectedDirectory = await pickSyncDirectory(dialogTitle: context.localized.syncSelectDownloadsFolder);
        if (!current()) return;
        if (selectedDirectory == null || selectedDirectory.isEmpty) {
          JmsSnack.show(context.localized.syncNoFolderSetup, context: context);
          return;
        }
        await ref.read(clientSettingsProvider.notifier).setSyncPath(selectedDirectory);
        if (!current()) return;
      }

      if (current()) {
        JmsSnack.show(context.localized.syncAddItemForSyncing(item.detailedName(context.localized) ?? "Unknown"),
            context: context);
      }
      final newSync = switch (item) {
        EpisodeModel episode => await syncSeries(item.parentBaseModel, episode: episode),
        SeasonModel season => await syncSeries(item.parentBaseModel, season: season),
        SeriesModel series => await syncSeries(series),
        MovieModel movie => await syncMovie(movie),
        AudioModel audio => await syncAudio(audio),
        AlbumModel album => await syncAlbum(album),
        ArtistModel artist => await syncArtist(artist),
        PlaylistModel playlist => await syncPlaylist(playlist),
        PhotoModel photo => await syncPhotoAlbum(photo.albumId ?? photo.parentId, photo: photo),
        PhotoAlbumModel album => await syncPhotoAlbum(album.id),
        _ => null
      };
      if (current()) {
        JmsSnack.show(
            newSync != null
                ? context.localized.startedSyncingItem(item.detailedName(context.localized) ?? "Unknown")
                : context.localized.unableToSyncItem(item.detailedName(context.localized) ?? "Unknown"),
            context: context);
      }

      return;
    } catch (_) {
      log('Could not add the item to downloads.');
      if (current()) {
        JmsSnack.show(context.localized.somethingWentWrong, context: context);
      }
    }
  }

  void viewDatabase(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (context) => DriftDbViewer(_db)));

  Future<bool> removeSync(BuildContext context, SyncedItem? item) =>
      _removeEntry(context, item, removeLinkedItems: false);

  Future<bool> removePlaylistSync(BuildContext context, SyncedItem item, {required bool removeLinkedItems}) =>
      _removeEntry(context, item, removeLinkedItems: removeLinkedItems);

  Future<bool> _removeEntry(BuildContext context, SyncedItem? item, {required bool removeLinkedItems}) async {
    final epoch = _offlineAccountEpoch;
    if (item == null || !_currentLibrary(epoch, item.userId)) return false;
    final playlist = item.itemModel is PlaylistModel;
    void mark(bool deleting) {
      if (!mounted) return;
      state = state.copyWith(
        items: [
          for (final row in state.items)
            if (row.id == item.id && row.userId == item.userId && row.path == item.path)
              row.copyWith(markedForDelete: deleting)
            else
              row,
        ],
      );
    }

    var removed = false;
    try {
      mark(true);
      final children = playlist && !removeLinkedItems ? const <SyncedItem>[] : await getNestedChildren(item);
      final rows = {for (final child in children) child.id: child, item.id: item}.values.toList();
      removed = await _deleteRows(rows, epoch);
      if (!removed) return false;
      if (playlist && removeLinkedItems) await _cleanupOrphanedMusicParents(children, epoch);
      return true;
    } catch (_) {
      if (context.mounted && _currentLibrary(epoch, item.userId)) {
        JmsSnack.show(context.localized.syncRemoveUnableToDeleteItem, context: context);
      }
      return false;
    } finally {
      if (!removed && _currentLibrary(epoch, item.userId)) mark(false);
    }
  }

  Future<bool> _plainFolder(String value) async {
    final type = await FileSystemEntity.type(value, followLinks: false);
    return type == FileSystemEntityType.directory || type == FileSystemEntityType.notFound;
  }

  Future<bool> _ownedFolder(String root, String user, String id, String folder, Set<String> checked) async {
    final account = path.join(root, subPath, user);
    if (!validOfflineId(user) ||
        !validOfflineId(id) ||
        !path.isWithin(account, folder) ||
        path.basename(folder) != id ||
        path.split(folder).contains('..')) {
      return false;
    }
    var prefix = root;
    for (final part in path.split(path.relative(folder, from: root))) {
      prefix = path.join(prefix, part);
      if (!checked.contains(prefix)) {
        if (!await _plainFolder(prefix)) return false;
        checked.add(prefix);
      }
    }
    return true;
  }

  // The database may outlive a path change. Verify every existing ancestor
  // once per batch and reject links (including a redirected Synced folder).
  Future<bool> _ownsDownloads(List<SyncedItem> rows, String? root, bool Function() current) async {
    if (root == null || !path.isAbsolute(root) || !current() || !await _db.matchDownloads(rows) || !current()) {
      return false;
    }
    final checked = <String>{};
    for (final item in rows) {
      if (item.path == null) continue;
      final file = item.videoFileName;
      if (file != null &&
          file.isNotEmpty &&
          (file == '.' ||
              file == '..' ||
              file.contains('/') ||
              file.contains(r'\') ||
              path.isAbsolute(file) ||
              path.basename(file) != file)) {
        return false;
      }
      if (!await _ownedFolder(root, item.userId, item.id, item.directory.path, checked) ||
          !current() ||
          !_db.owns(item)) {
        return false;
      }
    }
    return current();
  }

  Future<bool> _cancelMedia(SyncedItem item, bool Function() current) async {
    if (!current()) return false;
    final native = ref.read(backgroundDownloaderProvider.notifier);
    final owned = await native.existingDownload(item.id, item.directory.path);
    if (owned == false || !current()) return false;
    // A finished task can still own a persisted partial download.
    final cancelled = await ref.read(backgroundDownloaderProvider).cancelTaskWithId(item.id);
    return current() && (owned == null || cancelled);
  }

  // Use path's platform comparison rules, including case folding on Windows.
  bool _covered(Set<String> folders, String folder, {bool includeSelf = true}) {
    var cursor = path.canonicalize(includeSelf ? folder : path.dirname(folder));
    while (true) {
      if (folders.contains(cursor)) return true;
      final parent = path.dirname(cursor);
      if (parent == cursor) return false;
      cursor = parent;
    }
  }

  Future<bool> _deleteRows(List<SyncedItem> rows, int epoch, {bool mediaOnly = false}) async {
    final owner = rows.first.userId;
    final root = savePath;
    bool current() => !_clearing && _currentLibrary(epoch, owner) && savePath == root;
    if (!current() || rows.any((row) => row.userId != owner)) return false;
    if (!await _ownsDownloads(rows, root, current)) return false;
    final ids = rows.map((row) => row.id).toSet();
    if (ids.any(_removing.contains)) return false;
    _removing.addAll(ids);
    _removalRevision++;
    try {
      // A pending network response can outlive the file. Retire the intent
      // before cancelling native tasks. Wait only for submissions in progress.
      final submitted = <Future<bool>>[];
      for (final row in rows) {
        final key = (epoch, row.id);
        final job = _preparingDownloads[key];
        if (job == null || job.directory != row.path) continue;
        job.cancelled = true;
        _preparingDownloads.remove(key);
        if (job.submitted case final native?) submitted.add(native);
      }
      await Future.wait([
        for (final native in submitted) native.then<void>((_) {}, onError: (Object _) {}),
        for (final row in rows)
          if (row.path != null) _cancelOfflineTrickPlay(row.directory.path),
      ]);
      for (final row in rows) {
        if (!await _cancelMedia(row, current)) return false;
      }
      if (!await _ownsDownloads(rows, root, current)) return false;
      if (mediaOnly) {
        final row = rows.single;
        if (!await row.deleteMediaFiles(current) || !current()) return false;
        await _db.saveTrickPlay(row, null);
      } else {
        // A foreign child is absent from the visible descendants. Never erase
        // a hidden or newly added row by recursively removing its parent.
        final folders = {
          for (final row in rows)
            if (row.path != null) path.canonicalize(row.path!),
        };
        final stored = await _db.downloadLocations();
        if (stored.any((row) => !ids.contains(row.id) && row.path != null && _covered(folders, row.path!))) {
          return false;
        }
        for (final row in rows) {
          if (!current()) return false;
          if (row.path != null && await row.directory.exists()) {
            if (!current()) return false;
            await row.directory.delete(recursive: true);
          }
        }
        if (!current()) return false;
        await _db.deleteAllItems(rows);
      }
      if (current()) {
        for (final id in ids) {
          ref.read(downloadTasksProvider(id).notifier).state = DownloadStream.empty(id: id);
        }
      }
      return true;
    } finally {
      _removing.removeAll(ids);
    }
  }

  Future<void> _cleanupOrphanedMusicParents(Iterable<SyncedItem> removedTracks, int epoch) async {
    var parents = removedTracks.map((track) => track.parentId).nonNulls.toSet();
    // Delete only empty containers. Incomplete metadata may hide a child's
    // media type, and a parent may become empty only after a later pass.
    while (parents.isNotEmpty) {
      final next = <String>{};
      for (final id in parents) {
        if (!mounted || epoch != _offlineAccountEpoch) return;
        final parent = await getSyncedItem(id);
        if (parent == null || parent.itemModel is! AlbumModel && parent.itemModel is! ArtistModel) continue;
        if (!_currentLibrary(epoch, parent.userId)) return;
        if ((await getChildren(id)).isNotEmpty) continue;
        if (await _deleteRows([parent], epoch) && parent.parentId != null) next.add(parent.parentId!);
      }
      parents = next;
    }
  }

  Future<int> updateItem(SyncedItem item) async {
    final epoch = _offlineAccountEpoch;
    final pending = _preparingDownloads[(epoch, item.id)];
    SyncedItem syncedItem = item;
    try {
      await ref.read(jellyApiProvider).userItemsItemIdUserDataPost(itemId: syncedItem.id, body: syncedItem.userData);
    } catch (e) {
      log('Error updating item: ${syncedItem.id}');
      syncedItem = syncedItem.copyWith(unSyncedData: true);
    }
    if (pending?.cancelled == true || !_currentLibrary(epoch, item.userId)) return 0;
    return _db.insertItem(syncedItem);
  }

  Future<void> queueDownloads(Iterable<SyncedItem> items, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final epoch = _offlineAccountEpoch;
    final revision = _removalRevision;
    (Object, StackTrace)? firstError;
    for (final item in items) {
      if (!mounted || epoch != _offlineAccountEpoch || ref.read(userProvider)?.id != item.userId) break;
      try {
        if (revision != _removalRevision && !await _db.matchDownloads([item])) continue;
        if (epoch != _offlineAccountEpoch || _removing.contains(item.id)) continue;
        await syncSyncedItem(item, transcodeModel: transcodeModel, musicTranscodeModel: musicTranscodeModel);
      } catch (error, stack) {
        firstError ??= (error, stack);
      }
    }
    if (firstError != null) Error.throwWithStackTrace(firstError.$1, firstError.$2);
  }

  Future<void> syncSyncedItem(
    SyncedItem syncedItem, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final model = syncedItem.itemModel;

    switch (model) {
      case AudioModel audio:
        await syncAudio(audio, musicTranscodeModel: musicTranscodeModel);
        return;
      case AlbumModel album:
        await syncAlbum(album, musicTranscodeModel: musicTranscodeModel);
        return;
      case ArtistModel artist:
        await syncArtist(artist, musicTranscodeModel: musicTranscodeModel);
        return;
      case PhotoAlbumModel album:
        await syncPhotoAlbum(album.id);
        return;
      case PhotoModel _:
        await syncPhotoFile(syncedItem);
        return;
      default:
        await syncFile(
          syncedItem,
          false,
          transcodeModel: transcodeModel,
          musicTranscodeModel: musicTranscodeModel,
        );
        return;
    }
  }

  Future<SyncedItem> deleteFullSyncFiles(SyncedItem syncedItem, DownloadTask? task) async {
    final epoch = _offlineAccountEpoch;
    final root = savePath;
    bool current() => _currentLibrary(epoch, syncedItem.userId) && savePath == root;
    if (!current() || syncedItem.path == null) return syncedItem;
    final type = syncedItem.itemModel?.type;
    if (type == FladderItemType.audio || type == FladderItemType.musicAlbum) {
      final rows = [if (type == FladderItemType.musicAlbum) ...await getNestedChildren(syncedItem), syncedItem];
      if (!await _deleteRows(rows, epoch)) return syncedItem;
      await _cleanupOrphanedMusicParents(rows, epoch);
      if (current()) await refresh();
      return syncedItem;
    }

    if (!await _deleteRows([syncedItem], epoch, mediaOnly: true) || !current()) return syncedItem;
    await refresh();
    return syncedItem.copyWith(transcodeDownloadModel: null, fTrickPlayModel: null);
  }

  Future<bool?> syncFile(
    SyncedItem syncItem,
    bool skipDownload, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) {
    if (!skipDownload && ref.read(userProvider)?.canDownload == true) {
      unawaited(ref.read(smartDownloadProvider.notifier).protect(syncItem.id));
    }
    Future<bool?> prepare() => _prepareMediaDownload(syncItem, skipDownload, transcodeModel, musicTranscodeModel);
    return skipDownload ? prepare() : _downloadOnce(syncItem, prepare);
  }

  Future<bool?> _downloadOnce(SyncedItem item, Future<bool?> Function() start) {
    if (_clearing || _removing.contains(item.id) || ref.read(userProvider)?.id != item.userId) {
      return Future.value(null);
    }
    if (!_db.owns(item)) return Future.value(false);
    if (item.videoFile.existsSync()) return Future.value(true);
    final directory = item.directory.path;
    final epoch = _offlineAccountEpoch;
    final key = (epoch, item.id);
    final pending = _preparingDownloads[key];
    if (pending != null) return pending.directory == directory ? pending.result : Future.value(false);

    final job = _DownloadPreparation(directory);
    final root = savePath;
    Future<bool?> checkAndStart() async {
      final bool? existing;
      try {
        existing = await ref.read(backgroundDownloaderProvider.notifier).existingDownload(item.id, directory);
      } catch (_) {
        log('Could not check the offline download queue.');
        return false;
      }
      if (job.cancelled || !mounted || _offlineAccountEpoch != epoch || root != savePath) return null;
      return existing ?? await start();
    }

    job.result = checkAndStart().whenComplete(() {
      if (identical(job, _preparingDownloads[key])) _preparingDownloads.remove(key);
    });
    _preparingDownloads[key] = job;
    return job.result;
  }

  Future<bool?> _prepareMediaDownload(
    SyncedItem syncItem,
    bool skipDownload,
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel, {
    bool Function()? smartCurrent,
    Future<bool> Function(DownloadTask)? beginSmart,
  }) async {
    final globalTranscodeModel = ref.read(clientSettingsProvider.select((value) => value.transcodeDownloadModel));
    final globalMusicTranscodeModel =
        ref.read(clientSettingsProvider.select((value) => value.transcodeMusicDownloadModel));

    final effectiveTranscodeModel = transcodeModel ?? globalTranscodeModel;
    final effectiveMusicTranscodeModel = musicTranscodeModel ?? globalMusicTranscodeModel;

    final user = ref.read(userProvider);
    if (user == null || user.id != syncItem.userId) return null;
    final serverUrl = ref.read(serverUrlProvider);
    final epoch = _offlineAccountEpoch;
    final pending = _preparingDownloads[(epoch, syncItem.id)];
    final root = savePath;
    final revision = _removalRevision;
    bool isCurrentAccount() =>
        epoch == _offlineAccountEpoch &&
        _matchesDownloadAccount(user, serverUrl) &&
        root == savePath &&
        (pending != null ? !pending.cancelled : revision == _removalRevision) &&
        (smartCurrent?.call() ?? true);
    if (_clearing || _removing.contains(syncItem.id)) return null;

    final item = syncItem.restore(ref, _db.acceptsServer)?.itemModel;
    if (item == null) return null;
    final isAudioItem = item is AudioModel;
    final streamModel = item.streamModel;
    final transcodeEnabled = isAudioItem ? effectiveMusicTranscodeModel.enabled : effectiveTranscodeModel.enabled;
    final maxBitrate =
        isAudioItem ? effectiveMusicTranscodeModel.maxBitrate.bitRate : effectiveTranscodeModel.maxBitrate.bitRate;
    final deviceProfile = isAudioItem
        ? (effectiveMusicTranscodeModel.enabled
            ? effectiveMusicTranscodeModel.deviceProfile
            : ref.read(videoProfileProvider))
        : (effectiveTranscodeModel.enabled ? effectiveTranscodeModel.deviceProfile : ref.read(videoProfileProvider));

    final playbackResponse = await JmsSnack.showResponse(
      api
          .itemsItemIdPlaybackInfoPost(
            itemId: syncItem.id,
            body: PlaybackInfoDto(
              userId: user.id,
              enableDirectPlay: !transcodeEnabled,
              enableDirectStream: !transcodeEnabled,
              enableTranscoding: true,
              autoOpenLiveStream: true,
              maxStreamingBitrate: transcodeEnabled ? maxBitrate : null,
              deviceProfile: deviceProfile,
              mediaSourceId: streamModel?.currentVersionStream?.id,
              audioStreamIndex: streamModel?.defaultAudioStreamIndex,
              subtitleStreamIndex: streamModel?.defaultSubStreamIndex,
            ),
          )
          .apiResult,
    );

    final playbackData = playbackResponse.data;
    if (playbackData == null) {
      log('No playback information received for offline download');
      return null;
    }
    if (!isCurrentAccount()) return null;

    final directory = await Directory(syncItem.directory.path).create(recursive: true);
    if (!isCurrentAccount()) return null;

    final newState = VideoStream.fromPlayBackInfo(playbackData, ref)?.copyWith();
    final subtitles = isAudioItem
        ? <SubStreamModel>[]
        : await saveExternalSubtitles(newState?.mediaStreamsModel?.subStreams, syncItem, current: isCurrentAccount);
    if (!isCurrentAccount()) return null;

    final mediaSegments = isAudioItem ? null : (await api.mediaSegmentsGet(id: syncItem.id))?.body;
    if (!isCurrentAccount()) return null;
    final chapters = await saveChapterImages(item.overview.chapters, directory, current: isCurrentAccount);
    if (!isCurrentAccount()) return null;

    syncItem = syncItem.copyWith(
      fChapters: chapters ?? [],
      subtitles: subtitles,
      videoFileName: transcodeEnabled
          ? syncItem.videoFileName?.replaceAll(
              path.extension(syncItem.videoFileName ?? ""),
              isAudioItem
                  ? effectiveMusicTranscodeModel.container.extension
                  : effectiveTranscodeModel.container.extension,
            )
          : syncItem.videoFileName,
      mediaSegments: mediaSegments,
      transcodeDownloadModel: isAudioItem ? null : effectiveTranscodeModel,
    );

    if (isAudioItem) {
      await writeMusicOverlayFile(syncItem, effectiveMusicTranscodeModel, current: isCurrentAccount);
      if (!isCurrentAccount()) return null;
      await _saveSyncedLyrics(syncItem);
    } else {
      await writeOverlayFile(syncItem, effectiveTranscodeModel, subtitles, current: isCurrentAccount);
    }

    if (!isCurrentAccount()) return null;
    if (beginSmart != null) {
      await _db.insertItem(syncItem);
    } else {
      await updateItem(syncItem);
    }
    if (!isCurrentAccount()) return null;

    final mediaSource = playbackData.mediaSources?.firstOrNull;

    final String downloadUrl;
    int? directBytes;
    if ((mediaSource?.supportsDirectStream ?? false) || (mediaSource?.supportsDirectPlay ?? false)) {
      directBytes = mediaSource?.size;
      final directOptions = {
        'Static': 'true',
        'mediaSourceId': mediaSource!.id,
      };
      downloadUrl = buildServerUrl(
        ref,
        pathSegments: [isAudioItem ? 'Audio' : 'Videos', mediaSource.id!, 'stream'],
        queryParameters: directOptions,
      );
      log('Using direct stream for offline download');
    } else if (mediaSource != null &&
        (mediaSource.supportsTranscoding ?? false) &&
        mediaSource.transcodingUrl != null) {
      downloadUrl = buildServerUrl(ref, relativeUrl: mediaSource.transcodingUrl);
      log('Using transcoded stream for offline download');
    } else {
      log('No supported playback method found');
      return null;
    }

    try {
      if (!skipDownload) {
        final curlHeaders = {
          ...user.credentials.header(ref),
          if (transcodeEnabled)
            ...(isAudioItem
                ? effectiveMusicTranscodeModel.curlHeaders(item.overview.runTime ?? Duration.zero, item: item)
                : effectiveTranscodeModel.curlHeaders(item.overview.runTime ?? Duration.zero, item: item)),
        };

        final metadata = ref.read(backgroundDownloaderProvider.notifier).newTaskMetadata();
        final downloadTask = DownloadTask(
          taskId: syncItem.id,
          metaData: beginSmart == null ? metadata : '$metadata.${directBytes ?? 0}.smart',
          url: downloadUrl,
          directory: syncItem.directory.path,
          filename: syncItem.videoFileName,
          updates: Updates.statusAndProgress,
          baseDirectory: BaseDirectory.root,
          headers: curlHeaders,
          requiresWiFi: ref.read(clientSettingsProvider.select((value) => value.requireWifi)),
          retries: 3,
          allowPause: true,
        );

        final directoryPath = directory.path;
        final previousPreview = _offlineTrickPlay[directoryPath];
        final preview = isAudioItem ? null : _OfflineTrickPlay(() => _matchesDownloadAccount(user, serverUrl));
        if (preview != null) _offlineTrickPlay[directoryPath] = preview;
        try {
          await previousPreview?.waitForCancellation();
          if (preview?.isCurrent == false || !isCurrentAccount()) return null;
          if (beginSmart != null &&
              (syncItem.videoFile.existsSync() || !await beginSmart(downloadTask) || !isCurrentAccount())) {
            return null;
          }
          final enqueue = ref.read(backgroundDownloaderProvider.notifier).enqueueDownload(downloadTask);
          if (preview != null) preview.enqueue = enqueue;
          pending?.submitted = enqueue;
          final queued = await enqueue;
          if (queued && preview != null && preview.isCurrent) {
            preview.done = _saveOfflineTrickPlay(syncItem, item, preview);
          }
          return queued;
        } finally {
          if (preview?.done == null && identical(_offlineTrickPlay[directoryPath], preview)) {
            _offlineTrickPlay.remove(directoryPath);
          }
        }
      }
    } catch (_) {
      log('Could not enqueue offline download');
      return null;
    }

    return null;
  }

  Future<void> _cancelOfflineTrickPlay(String directory) async {
    await _offlineTrickPlay[directory]?.waitForCancellation();
  }

  void _cancelOfflineTrickPlayForAccountChange() {
    for (final preview in _offlineTrickPlay.values) {
      preview.cancel();
    }
  }

  Future<void> cancelSyncTasks(List<DownloadTask> tasks) async {
    await Future.wait(tasks.map((task) => _cancelOfflineTrickPlay(task.directory)));
    await ref.read(backgroundDownloaderProvider).cancelAll(tasks: tasks);
  }

  Future<void> _saveOfflineTrickPlay(SyncedItem syncItem, ItemBaseModel item, _OfflineTrickPlay preview) async {
    Directory? tiles;
    var saved = false;
    try {
      if (!preview.isCurrent) return;
      final previous = await _db.readTrickPlay(syncItem);
      final oldModel = previous == null ? null : TrickPlayModel.fromJson(jsonDecode(previous));
      if (oldModel != null && await _hasOfflineTrickPlay(syncItem, oldModel)) return;
      if (!preview.isCurrent) return;
      final model = (await preview.requestMetadata(api.getTrickPlay(item: item, ref: ref)))?.body;
      if (!preview.isCurrent || model == null || model.images.isEmpty) return;

      final root = await syncItem.trickPlayDirectory.create(recursive: true);
      tiles = await root.createTemp('tiles-');
      if (!preview.isCurrent) return;
      final client = preview.client = http.Client();
      final images = <String>[];
      for (final (index, url) in model.images.indexed) {
        if (!preview.isCurrent) return;
        final response = await client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
        if (!preview.isCurrent || response.statusCode != 200 || response.bodyBytes.isEmpty) return;
        final filename = 'tile_$index.jpg';
        await File(path.join(tiles.path, filename)).writeAsBytes(response.bodyBytes);
        images.add(path.relative(path.join(tiles.path, filename), from: syncItem.directory.path));
      }
      if (preview.isCurrent) {
        saved = await _db.saveTrickPlay(syncItem, model.copyWith(images: images), previous: previous) != 0;
        if (saved && oldModel != null) await _removeOldOfflineTrickPlay(root, oldModel);
      }
    } catch (error) {
      log('Failed to save offline previews for ${syncItem.id}: ${error.runtimeType}');
    } finally {
      preview.closeClient();
      if (!saved && tiles != null) {
        try {
          await tiles.delete(recursive: true);
        } on FileSystemException catch (error) {
          log('Failed to remove partial offline previews for ${syncItem.id}: ${error.runtimeType}');
        }
      }
      final directoryPath = syncItem.directory.path;
      if (identical(_offlineTrickPlay[directoryPath], preview)) _offlineTrickPlay.remove(directoryPath);
    }
  }

  Future<bool> _hasOfflineTrickPlay(SyncedItem item, TrickPlayModel model) async {
    if (model.images.isEmpty || model.images.length * model.imagesPerTile < model.thumbnailCount) return false;
    for (final image in model.images) {
      if (!await File(path.join(item.directory.path, image)).exists()) return false;
    }
    return true;
  }

  Future<void> _removeOldOfflineTrickPlay(Directory root, TrickPlayModel model) async {
    if (model.images.isEmpty) return;
    final parts = path.split(model.images.first);
    if (parts.length != 3 || parts[0] != SyncedItem.trickPlayPath || !parts[1].startsWith('tiles-')) return;
    final expected = model.images.indexed.every((tile) {
      final (index, file) = tile;
      return path.normalize(file) == path.join(SyncedItem.trickPlayPath, parts[1], 'tile_$index.jpg');
    });
    if (!expected) return;
    final directory = path.join(root.path, parts[1]);
    if (await FileSystemEntity.type(directory, followLinks: false) == FileSystemEntityType.directory) {
      await Directory(directory).delete(recursive: true);
    }
  }

  bool _clearing = false;
  int _catalogRevision = 0;

  Future<bool> removeAllSyncedData({bool allAccounts = false}) async {
    final owner = _db.userId;
    final epoch = _offlineAccountEpoch;
    final root = savePath;
    if (_clearing || root == null || !path.isAbsolute(root) || !validOfflineId(owner)) return false;
    final parent = mainDirectory;
    final target = allAccounts ? parent : _userDirectory(owner)!;
    bool current() => _currentLibrary(epoch, owner) && root == savePath;
    bool preparing() => _preparingDownloads.values.any((task) => path.isWithin(target.path, task.directory));
    if (preparing() || _removing.isNotEmpty) return false;
    _clearing = true;
    _catalogRevision++;
    try {
      if (!await _plainFolder(parent.path) || !current()) return false;
      // Changing the desktop location does not move the old files. Restrict
      // both filesystem and Drift cleanup to this confirmed folder.
      final entries = await _db.downloadLocations(allAccounts: allAccounts);
      final rows = <SyncedItem>[];
      final targets = <String>{};
      final keep = <String>{};
      final checked = <String>{};
      for (final row in entries) {
        final folder = row.path;
        if (folder == null || !path.isWithin(parent.path, folder)) continue;
        if (!current() || !validOfflineId(row.userId)) return false;
        final account = path.join(parent.path, row.userId);
        if (path.equals(account, folder)) {
          if (!await _plainFolder(account)) return false;
        } else if (!await _ownedFolder(root, row.userId, row.id, folder, checked)) {
          return false;
        }
        if (!current()) return false;
        if (!allAccounts && !_db.owns(row)) {
          keep.add(folder);
          continue;
        }
        targets.add(path.canonicalize(folder));
        rows.add(row);
      }
      if (!current() || rows.isEmpty) return current() && keep.isEmpty;

      bool selected(String folder) => _covered(targets, folder);
      // A mixed-origin tree cannot be removed by recursively deleting the parent.
      if (keep.any(selected)) return false;
      final pending = ref.read(activeDownloadTasksProvider).where((task) => selected(task.directory)).toList();
      await Future.wait(_offlineTrickPlay.keys.where(selected).toList().map(_cancelOfflineTrickPlay));
      for (final task in pending) {
        if (!current() || !await ref.read(backgroundDownloaderProvider).cancelTaskWithId(task.taskId)) return false;
      }
      if (preparing() || !current()) return false;
      checked.clear();
      for (final row in rows) {
        final folder = row.path!;
        if (_covered(targets, folder, includeSelf: false)) continue;
        final account = path.join(parent.path, row.userId);
        if (!await _plainFolder(parent.path) ||
            (path.equals(folder, account)
                ? !await _plainFolder(account)
                : !await _ownedFolder(root, row.userId, row.id, folder, checked)) ||
            !current()) {
          return false;
        }
        final directory = Directory(folder);
        if (await directory.exists()) {
          if (!current()) return false;
          await directory.delete(recursive: true);
        }
      }
      // Still finish the captured rows after an account switch. Never erase
      // rows that now belong to a replacement file at a different location.
      await _db.deleteAllItems(rows);
      if (current()) {
        ref.invalidate(syncFileLengthProvider);
        ref.invalidate(downloadTasksProvider);
        ref.invalidate(activeDownloadTasksProvider);
        await refresh();
      }
      return true;
    } on Exception {
      return false;
    } finally {
      _clearing = false;
    }
  }

  Future<void> updatePlaybackPosition({String? itemId, required Duration position}) async {
    if (itemId == null) return;

    final syncedItem = await getSyncedItem(itemId);
    if (syncedItem == null) return;

    final item = syncedItem.itemModel;
    if (item == null) return;

    final progress = position.inMilliseconds / (item.overview.runTime?.inMilliseconds ?? 0) * 100;

    final updatedItem = syncedItem.copyWith(
      userData: syncedItem.userData?.copyWith(
        playbackPositionTicks: position.toRuntimeTicks,
        progress: progress,
        played: UserData.isPlayed(position, item.overview.runTime ?? Duration.zero),
      ),
    );
    await _db.insertItem(updatedItem);
  }

  Future<void> updatePlayedItem(String? itemId,
      {DateTime? datePlayed, required bool played, bool responseSuccessful = false}) async {
    if (itemId == null) return;

    final syncedItem = _db.getItem(itemId).getSingleOrNull();
    syncedItem.then((item) async {
      if (item == null) return;
      final updatedUserData = item.userData?.copyWith(
        played: played,
        playbackPositionTicks: 0,
        progress: 0.0,
        lastPlayed: datePlayed ?? DateTime.now().toUtc(),
      );
      SyncedItem updatedItem = item.copyWith(userData: updatedUserData, unSyncedData: !responseSuccessful);

      List<SyncedItem> children = [];
      final shouldUpdateChildren = {FladderItemType.series, FladderItemType.season}.contains(item.itemModel?.type);
      if (shouldUpdateChildren) {
        // Update child items with the same played status, jellyfin server does this was well
        // when marking a series or season as played
        children = (await getNestedChildren(item))
            .map((e) => e.copyWith(
                  userData: e.userData?.copyWith(
                    played: played,
                    playbackPositionTicks: 0,
                    progress: 0.0,
                  ),
                ))
            .toList();
      }
      await _db.insertMultipleEntries([updatedItem, ...children]);
    });
  }

  Future<void> updateFavoriteItem(String? itemId, {required bool isFavorite, bool responseSuccessful = false}) async {
    if (itemId == null) return;

    final syncedItem = _db.getItem(itemId).getSingleOrNull();
    syncedItem.then((item) async {
      if (item == null) return;
      final updatedUserData = item.userData?.copyWith(isFavourite: isFavorite);
      final updatedItem = item.copyWith(userData: updatedUserData, unSyncedData: !responseSuccessful);
      await _db.insertItem(updatedItem);
    });
  }

  Future<void> _saveSyncedLyrics(SyncedItem syncItem) async {
    try {
      final response = await api.audioItemIdLyricsGet(itemId: syncItem.id);
      final lyrics = response.body;
      if (lyrics == null) {
        if (syncItem.lyricsFile.existsSync()) {
          await syncItem.lyricsFile.delete();
        }
        return;
      }

      await syncItem.lyricsFile.writeAsString(jsonEncode(lyrics.toJson()));
    } catch (e) {
      log('Error saving lyrics for item ${syncItem.id}: ${e.toString()}');
    }
  }

  /// Removes database entries whose sync folder no longer exists on disk.
  Future<void> cleanUpEmptyDatabaseEntries() async {
    try {
      if (kIsWeb) return;
      final epoch = _offlineAccountEpoch;
      final root = _userDirectory(_db.userId);
      if (root == null || !path.isAbsolute(root.path) || !root.existsSync()) return;
      final entries = await _db.downloadLocations();
      if (!mounted || epoch != _offlineAccountEpoch || _userDirectory(_db.userId)?.path != root.path) return;
      final missingEntries = entries
          .where(
            (entry) => entry.path != null && path.isWithin(root.path, entry.path!) && !entry.directory.existsSync(),
          )
          .toList();
      if (missingEntries.isEmpty) return;
      await _db.deleteAllItems(missingEntries);
    } catch (e) {
      log('Error cleaning up empty database entries: ${e.toString()}');
    }
  }
}

// All rows and files in one import belong to the same account and folder.
// Never let an earlier request resume in a later login, even for the same ID.
class _OfflineCatalog {
  _OfflineCatalog(this.sync)
    : epoch = sync._offlineAccountEpoch,
      revision = sync._catalogRevision,
      owner = sync._db.userId,
      root = sync.savePath;

  final SyncNotifier sync;
  final int epoch;
  final int revision;
  final String owner;
  final String? root;
  final _checked = <String>{};
  Directory? _account;

  bool get current =>
      !sync._clearing &&
      sync._catalogRevision == revision &&
      sync._currentLibrary(epoch, owner) &&
      root != null &&
      path.isAbsolute(root!) &&
      sync.savePath == root;

  JellyService get api => sync.ref.read(jellyApiProvider);
  final _parents = <String, SyncedItem>{};

  Future<BaseItemDto?> details(String? id) async {
    if (!current || !validOfflineId(id)) return null;
    final response = await api.usersUserIdItemsItemIdGetBaseItem(itemId: id);
    final data = response.body;
    return response.isSuccessful && data != null && data.id == id && accepts(data) ? data : null;
  }

  Future<SyncedItem?> parent(String? id, {bool album = false}) async {
    if (!current || id == null) return null;
    if (_parents[id] case final saved?) return saved;
    final data = await details(id);
    if (data == null) return null;
    final artist = album ? await parent(data.parentId) : null;
    final row = await prepare(data, parent: artist);
    if (row == null || !current) return null;
    await sync._db.insertItem(row);
    return _parents[id] = row;
  }

  static const fields = [
    ItemFields.mediastreams,
    ItemFields.mediasources,
    ItemFields.overview,
    ItemFields.path,
    ItemFields.parentid,
    ItemFields.sortname,
  ];

  Future<Iterable<String>> children(String id, BaseItemKind kind) async {
    if (!current) return const [];
    final result = await api.itemsGet(
      parentId: id,
      includeItemTypes: [kind],
      recursive: false,
      enableUserData: true,
      fields: fields,
    );
    return result.body?.items.map((e) => e.id).toSet() ?? const <String>{};
  }

  // Limit metadata and artwork fan-out. Future.wait keeps server ordering.
  Future<List<SyncedItem>> rows<T>(Iterable<T> items, Future<SyncedItem?> Function(T) build) async {
    final output = <SyncedItem>[];
    for (final group in items.slices(4)) {
      if (!current) return const [];
      output.addAll((await Future.wait(group.map(build))).nonNulls);
    }
    return output;
  }

  Future<void> enqueue(Iterable<SyncedItem> items, Future<bool?> Function(SyncedItem) start) async {
    final revision = sync._removalRevision;
    for (final group in items.slices(3)) {
      if (!current) return;
      await Future.wait(
        group.map((row) async {
          if (!current) return;
          try {
            if (revision != sync._removalRevision && !await sync._db.matchDownloads([row])) return;
            if (current && !sync._removing.contains(row.id)) await start(row);
          } catch (_) {
            log('Could not prepare one offline download.');
          }
        }),
      );
    }
  }

  Future<bool> commit(Iterable<SyncedItem> items) async {
    if (!current) return false;
    await sync._db.insertMultipleEntries(items.toList());
    return current;
  }

  Future<Map<String?, List<BaseItemDto>>?> seriesEpisodes(String id, List<ItemFields> fields) async {
    if (!current) return null;
    try {
      // A truncated list or unsupported request falls back to individual seasons.
      const limit = 200;
      final response = await api.showsSeriesIdEpisodesGet(
        seriesId: id,
        fields: fields,
        isMissing: false,
        enableUserData: true,
        limit: limit,
        allowOfflineFallback: false,
      );
      final page = response.body;
      final episodes = page?.items;
      if (!current ||
          !response.isSuccessful ||
          episodes == null ||
          page?.totalRecordCount != episodes.length ||
          (page?.startIndex ?? 0) != 0 ||
          episodes.isEmpty ||
          episodes.any((e) => e.seasonId == null || (e.seriesId != null && e.seriesId != id))) {
        return null;
      }
      return groupBy(episodes, (e) => e.seasonId);
    } on Exception {
      return null;
    } on StateError {
      return null;
    }
  }

  bool accepts(BaseItemDto data) {
    if (!current || !validOfflineId(data.id)) return false;
    final server = sync.ref.read(userProvider)?.credentials.serverId;
    return data.serverId?.isNotEmpty != true || server == null || server.isEmpty || data.serverId == server;
  }

  Future<bool> owns(SyncedItem row) async =>
      current &&
      row.userId == owner &&
      !row.markedForDelete &&
      row.path != null &&
      await sync._ownedFolder(root!, owner, row.id, row.path!, _checked) &&
      current &&
      sync._db.owns(row);

  Future<SyncedItem?> prepare(BaseItemDto data, {SyncedItem? parent, SyncedItem? existing}) async {
    if (!accepts(data) || (parent != null && !await owns(parent))) return null;
    final id = data.id!;
    if (existing == null) {
      // The existing primary key is (user, item). An occupied key from a
      // different server is not a new slot and must never be overwritten.
      final matches = await sync._db.getItem(id).get();
      if (!current) return null;
      if (matches.isNotEmpty) {
        final cached = matches.single;
        return cached != null && await owns(cached) ? _withFile(cached, data) : null;
      }
    } else if (existing.id != id || !await owns(existing)) {
      return null;
    }
    final item = ItemBaseModel.fromBaseDto(data, sync.ref);
    if (item.id != id) return null;
    final account = path.join(root!, sync.subPath, owner);
    final target = existing?.path ?? path.join(parent?.path ?? account, id);
    if (!await sync._ownedFolder(root!, owner, id, target, _checked) || !current) return null;
    if (existing == null) {
      _account ??= sync.saveDirectory;
      if (_account == null || !path.equals(account, _account!.path)) return null;
    }
    final directory = Directory(target);
    if (existing == null) {
      if (await directory.exists() && !sync._db.owns(SyncedItem(id: id, userId: owner, path: target))) {
        return null;
      }
      if (!current) return null;
      await directory.create(recursive: true);
    } else if (!await directory.exists()) {
      return null;
    }
    if (!current) return null;
    final images = item is AudioModel
        ? sync._audioImageDataFromParent(parent: parent, directory: directory)
        : await sync.saveImageData(
            item is PhotoModel ? item.thumbnail : item.images,
            directory,
            current: () => current,
          );
    if (!current) return null;
    final row = SyncedItem(
      id: id,
      parentId: parent?.id,
      sortName: data.sortName,
      fImages: images,
      userId: owner,
      path: target,
      userData: item.userData,
    );
    final source = data.toJson();
    final server = sync._db.serverId;
    if (server.isNotEmpty && data.serverId?.isNotEmpty != true) source['ServerId'] = server;
    if (!await replaceOfflineAsset(row.dataFile, utf8.encode(jsonEncode(source)), () => current) || !current) {
      return null;
    }
    return existing == null ? _withFile(row, data) : row;
  }

  SyncedItem _withFile(SyncedItem item, BaseItemDto data) => item.copyWith(
    fileSize: item.fileSize ?? data.mediaSources?.firstOrNull?.size ?? 0,
    videoFileName: item.videoFileName ?? data.path?.universalBasename ?? '',
  );
}

extension SyncNotifierHelpers on SyncNotifier {
  Future<SyncedItem> createSyncItem(BaseItemDto response, {SyncedItem? parent}) async {
    final row = await _OfflineCatalog(this).prepare(response, parent: parent);
    if (row == null) throw StateError('The offline item is no longer available in this library.');
    return row;
  }

  ImagesData? _audioImageDataFromParent({required SyncedItem? parent, required Directory directory}) {
    final parentImages = parent?.fImages;
    final parentDirectory = parent?.directory;

    if (parentImages == null || parentDirectory == null) return null;

    ImageData? rebasePath(ImageData? image) {
      final imagePath = image?.path;
      if (imagePath == null || imagePath.isEmpty) return null;

      final absoluteParentPath = path.join(parentDirectory.path, imagePath);
      final relativePath = path.relative(absoluteParentPath, from: directory.path);

      return image?.copyWith(path: relativePath);
    }

    return parentImages.copyWith(
      primary: () => rebasePath(parentImages.primary),
      logo: () => rebasePath(parentImages.logo),
      backDrop: () => (parentImages.backDrop ?? []).map((image) => rebasePath(image)).whereType<ImageData>().toList(),
    );
  }

  Future<SyncedItem?> syncMovie(
    ItemBaseModel item, {
    bool skipDownload = false,
    TranscodeDownloadModel? transcodeModel,
  }) async {
    final catalog = _OfflineCatalog(this);
    final data = await catalog.details(item.id);
    if (data == null) return null;
    final movie = await catalog.prepare(data);
    if (movie == null || !catalog.current) return null;
    await _db.insertItem(movie);
    if (!catalog.current) return null;
    await syncFile(movie, skipDownload, transcodeModel: transcodeModel);
    return catalog.current ? movie : null;
  }

  Future<SyncedItem?> syncAudio(
    AudioModel item, {
    bool skipDownload = false,
    SyncedItem? parent,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) => _song(_OfflineCatalog(this), item, skipDownload, musicTranscodeModel, parent);

  Future<SyncedItem?> _song(
    _OfflineCatalog catalog,
    AudioModel item,
    bool skip,
    TranscodeMusicDownloadModel? format, [
    SyncedItem? parent,
  ]) async {
    if (!catalog.current) return null;
    final local = await getSyncedItem(item.id);
    if (local != null && await catalog.owns(local) && await local.videoFile.exists()) {
      return catalog.current ? local : null;
    }
    final data = await catalog.details(item.id);
    if (data == null) return null;
    final album = parent ?? await catalog.parent(data.albumId, album: true);
    final song = await catalog.prepare(data, parent: album);
    if (song == null || !catalog.current) return null;
    await _db.insertItem(song);
    if (!catalog.current) return null;
    await syncFile(song, skip, musicTranscodeModel: format);
    return catalog.current ? song : null;
  }

  Future<SyncedItem?> syncAlbum(
    AlbumModel item, {
    bool skipDownload = false,
    SyncedItem? parent,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) => _musicLibrary(item, skipDownload, musicTranscodeModel, parent);

  Future<SyncedItem?> syncArtist(
    ArtistModel item, {
    bool skipDownload = false,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) => _musicLibrary(item, skipDownload, musicTranscodeModel, null);

  Future<SyncedItem?> _musicLibrary(
    ItemBaseModel item,
    bool skip,
    TranscodeMusicDownloadModel? format,
    SyncedItem? parent,
  ) async {
    final catalog = _OfflineCatalog(this);
    final data = await catalog.details(item.id);
    if (data == null) return null;
    final artist = item is ArtistModel;
    if (!artist) parent ??= await catalog.parent(data.parentId);
    final root = await catalog.prepare(data, parent: parent);
    if (root == null || !catalog.current) return null;
    final items = {root.id: root};
    final queue = <SyncedItem>[];
    final albums = artist ? await catalog.children(root.id, BaseItemKind.musicalbum) : [root.id];
    for (final id in albums) {
      if (!catalog.current) return null;
      var album = root;
      if (artist) {
        final dto = await catalog.details(id);
        if (dto == null) continue;
        final entry = await catalog.prepare(dto, parent: root);
        if (entry == null) continue;
        items[id] = album = entry;
      }
      final songs = await catalog.children(id, BaseItemKind.audio);
      final tracks = await catalog.rows(songs.where((song) => !items.containsKey(song)), (song) async {
        final track = await catalog.details(song);
        return track == null ? null : catalog.prepare(track, parent: album);
      });
      for (final track in tracks) {
        items[track.id] = track;
        if (!skip && !await track.videoFile.exists()) queue.add(track);
      }
    }
    if (!await catalog.commit(items.values)) return null;
    unawaited(catalog.enqueue(queue, (track) => syncFile(track, false, musicTranscodeModel: format)));
    return root;
  }

  Future<SyncedItem?> syncPlaylist(
    PlaylistModel item, {
    bool skipDownload = false,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final catalog = _OfflineCatalog(this);
    final data = await catalog.details(item.id);
    if (data == null) return null;
    final playlist = await catalog.prepare(data);
    if (playlist == null || !catalog.current) return null;
    await _db.insertItem(playlist);
    if (!catalog.current) return null;
    final response = await catalog.api.playlistsPlaylistIdItemsGet(
      playlistId: item.id,
      enableUserData: true,
      fields: _OfflineCatalog.fields,
    );
    final tracks = response.body?.items.whereType<AudioModel>();
    if (tracks == null || !response.isSuccessful) return null;
    // Download once, but retain repeated songs and their exact order for playback.
    final ids = <String>[];
    final seen = <String>{};
    for (final song in tracks) {
      if (!catalog.current) return null;
      ids.add(song.id);
      if (seen.add(song.id)) await _song(catalog, song, skipDownload, musicTranscodeModel);
    }
    if (!catalog.current) return null;
    await writePlaylistChildrenOverlay(playlist, ids, current: () => catalog.current);
    return catalog.current ? playlist : null;
  }

  Future<SyncedItem?> syncSeries(
    SeriesModel item, {
    SeasonModel? season,
    EpisodeModel? episode,
    TranscodeDownloadModel? transcodeModel,
  }) async {
    final catalog = _OfflineCatalog(this);
    final data = await catalog.details(item.id);
    if (data == null) return null;
    final series = await catalog.prepare(data);
    if (series == null || !catalog.current) return null;
    const fields = [
      ..._OfflineCatalog.fields,
      ItemFields.mediasourcecount,
      ItemFields.airtime,
      ItemFields.datecreated,
      ItemFields.datelastmediaadded,
      ItemFields.datelastrefreshed,
      ItemFields.seasonuserdata,
      ItemFields.externalurls,
      ItemFields.genres,
      ItemFields.chapters,
      ItemFields.trickplay,
    ];
    final response = await catalog.api.showsSeriesIdSeasonsGet(
      seriesId: item.id,
      isMissing: false,
      enableUserData: true,
      fields: fields,
    );
    final seasons = response.body?.items ?? const <BaseItemDto>[];
    final grouped = seasons.length > 1 ? await catalog.seriesEpisodes(item.id, fields) : null;
    final items = {series.id: series};
    for (final dto in seasons) {
      if (!catalog.current) return null;
      if (items.containsKey(dto.id) || (dto.seriesId != null && dto.seriesId != series.id)) continue;
      final parent = await catalog.prepare(dto, parent: series);
      if (parent == null || !catalog.current) return null;
      items[parent.id] = parent;
      final episodes =
          grouped?[parent.id] ??
          (await catalog.api.showsSeriesIdEpisodesGet(
            seriesId: series.id,
            seasonId: parent.id,
            fields: fields,
            isMissing: false,
            enableUserData: true,
          )).body?.items ??
          const <BaseItemDto>[];
      final unique = {
        for (final ep in episodes)
          if (ep.seasonId == parent.id &&
              (ep.seriesId == null || ep.seriesId == series.id) &&
              !items.containsKey(ep.id))
            ep.id: ep,
      };
      for (final row in await catalog.rows(unique.values, (ep) => catalog.prepare(ep, parent: parent))) {
        items[row.id] = row;
      }
    }
    if (!await catalog.commit(items.values)) return null;
    if (episode != null) {
      final target = items[episode.id];
      if (target != null) await syncFile(target, false, transcodeModel: transcodeModel);
    } else if (season != null) {
      final children = await getChildren(season.id);
      if (!catalog.current) return null;
      await queueDownloads(children.where((entry) => entry.itemModel is EpisodeModel), transcodeModel: transcodeModel);
    }
    return catalog.current ? series : null;
  }

  Future<SyncedItem?> syncPhotoAlbum(String? albumId, {PhotoModel? photo}) async {
    final catalog = _OfflineCatalog(this);
    final data = await catalog.details(albumId);
    if (data == null) return null;
    final album = await catalog.prepare(data);
    if (album == null || !catalog.current) return null;
    final Iterable<String> ids;
    if (photo != null) {
      ids = [photo.id];
    } else {
      final response = await catalog.api.itemsGet(
        parentId: album.id,
        includeItemTypes: [BaseItemKind.photo, BaseItemKind.video],
        recursive: true,
      );
      ids = response.body?.items.whereType<PhotoModel>().map((e) => e.id).toSet() ?? const <String>{};
    }
    final photos = await catalog.rows(ids, (id) async {
      final dto = await catalog.details(id);
      if (dto == null) return null;
      final row = await catalog.prepare(dto, parent: album);
      return row == null ? null : _withPhotoFileName(row, dto);
    });
    if (!await catalog.commit([album, ...photos])) return null;
    unawaited(catalog.enqueue(photos, syncPhotoFile));
    return catalog.current ? album : null;
  }

  SyncedItem _withPhotoFileName(SyncedItem item, BaseItemDto dto) {
    if (item.videoFileName?.isNotEmpty == true) return item;
    final container = dto.container?.split(',').firstOrNull?.trim();
    final extension = container != null && RegExp(r'^[A-Za-z0-9]{1,16}$').hasMatch(container)
        ? container
        : (dto.type == BaseItemKind.video ? 'mp4' : 'jpg');
    return item.copyWith(videoFileName: '${item.id}.$extension');
  }

  Future<bool?> syncPhotoFile(SyncedItem photoItem) => _downloadOnce(photoItem, () => _preparePhotoDownload(photoItem));

  Future<bool?> _preparePhotoDownload(SyncedItem photoItem) async {
    final user = ref.read(userProvider);
    if (user == null || user.id != photoItem.userId) return null;
    final serverUrl = ref.read(serverUrlProvider);

    final epoch = _offlineAccountEpoch;
    final pending = _preparingDownloads[(epoch, photoItem.id)];
    final root = savePath;
    final fileName = photoItem.videoFileName;
    if (fileName == null || fileName.isEmpty) return null;

    try {
      await photoItem.directory.create(recursive: true);

      if (!_matchesDownloadAccount(user, serverUrl) ||
          epoch != _offlineAccountEpoch ||
          root != savePath ||
          pending?.cancelled == true) {
        return null;
      }
      final downloadTask = DownloadTask(
        taskId: photoItem.id,
        metaData: ref.read(backgroundDownloaderProvider.notifier).newTaskMetadata(),
        url: buildServerUrl(ref, pathSegments: ['Items', photoItem.id, 'Download']),
        directory: photoItem.directory.path,
        filename: fileName,
        updates: Updates.statusAndProgress,
        baseDirectory: BaseDirectory.root,
        headers: user.credentials.header(ref),
        requiresWiFi: ref.read(clientSettingsProvider.select((value) => value.requireWifi)),
        retries: 3,
        allowPause: true,
      );

      final enqueue = ref.read(backgroundDownloaderProvider.notifier).enqueueDownload(downloadTask);
      pending?.submitted = enqueue;
      return await enqueue;
    } catch (_) {
      log('Offline photo download could not be queued.');
      return null;
    }
  }
}
