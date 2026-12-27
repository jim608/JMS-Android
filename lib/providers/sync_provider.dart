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

  StreamSubscription<List<SyncedItem>>? _subscription;
  int _queryGeneration = 0;
  final _offlineTrickPlay = <String, _OfflineTrickPlay>{};
  final _preparingDownloads = <(int, String), ({String directory, Future<bool?> result})>{};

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
        if (previous?.id != next?.id) _initializeQueryStream();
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

    if (ref.read(userProvider) == null) return;

    await cleanUpEmptyDatabaseEntries();

    if (!mounted || generation != _queryGeneration) return;
    _subscription = _db.getParentItems.watch().listen((items) {
      if (mounted && generation == _queryGeneration) state = state.copyWith(items: items);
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
    final folder = _userDirectory(owner);
    if (folder == null || !path.isAbsolute(folder.path)) return 0;
    if (!await _plainFolder(mainDirectory.path) || !await _plainFolder(folder.path) || !await folder.exists()) return 0;
    var bytes = 0;
    await for (final entry in folder.list(recursive: true, followLinks: false)) {
      if (!_currentLibrary(epoch, owner)) return 0;
      if (entry is File) {
        final info = await entry.stat();
        if (info.type == FileSystemEntityType.file) bytes += info.size;
      }
    }
    return bytes;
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
    if (mounted && generation == _queryGeneration) state = state.copyWith(items: items);
  }

  bool _currentLibrary(int epoch, String user) =>
      mounted && epoch == _offlineAccountEpoch && user.isNotEmpty && _db.userId == user;

  Future<List<SyncedItem>> getNestedChildren(SyncedItem? item) => _readLibrary([?item], includeRoots: false);

  Future<List<SyncedItem>> getOfflineLibrary(List<SyncedItem> items) => _readLibrary(items, includeRoots: true);

  Future<List<SyncedItem>> _readLibrary(List<SyncedItem> items, {required bool includeRoots}) async {
    if (!mounted || items.isEmpty) return [];
    final account = _db.userId;
    final roots = items.where((item) => item.userId == account).toList();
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
    if (id == null) return null;
    return await _db.getItem(id).getSingleOrNull();
  }

  Stream<SyncedItem?> watchItem(String id) => _db.watchItem(id);

  Future<SyncedItem> refreshSyncItem(SyncedItem item) async {
    final epoch = _offlineAccountEpoch;
    bool currentAccount() => mounted && epoch == _offlineAccountEpoch && ref.read(userProvider)?.id == item.userId;
    if (!currentAccount()) return item;
    ref.invalidate(syncFileLengthProvider);
    if (ref.read(offlineStateProvider)) return await getSyncedItem(item.id) ?? item;
    final itemsToSync = [item, ...await getNestedChildren(item)];
    for (final itemToSync in itemsToSync) {
      if (!currentAccount() || ref.read(offlineStateProvider)) break;
      final itemResponse = await api.usersUserIdItemsItemIdGetBaseItem(
        itemId: itemToSync.id,
      );
      if (itemResponse.statusCode == 202 || !currentAccount()) break;
      final itemModel = ItemBaseModel.fromBaseDto(itemResponse.bodyOrThrow, ref);
      if (!await itemToSync.directory.exists()) continue;
      final parentId = itemToSync.parentId;
      final parent = parentId == null ? null : await getSyncedItem(parentId);
      final metadata = await _syncItemData(parent, itemModel, itemResponse.bodyOrThrow, directory: itemToSync.directory);
      if (!currentAccount()) break;
      await _db.refreshMetadata(itemToSync, metadata.copyWith(
        userData: UserData.determineLastUserData([itemToSync.userData, itemModel.userData]),
      ));
    }
    return currentAccount() ? await getSyncedItem(item.id) ?? item : item;
  }

  Future<void> addSyncItem(BuildContext? context, ItemBaseModel item) async {
    try {
      if (context == null) return;

      if (saveDirectory == null) {
        final selectedDirectory = await pickSyncDirectory(dialogTitle: context.localized.syncSelectDownloadsFolder);
        if (selectedDirectory?.isEmpty == true && context.mounted) {
          JmsSnack.show(context.localized.syncNoFolderSetup, context: context);
          return;
        }
        ref.read(clientSettingsProvider.notifier).setSyncPath(selectedDirectory);
      }

      if (context.mounted) {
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
      if (context.mounted) {
        JmsSnack.show(
            newSync != null
                ? context.localized.startedSyncingItem(item.detailedName(context.localized) ?? "Unknown")
                : context.localized.unableToSyncItem(item.detailedName(context.localized) ?? "Unknown"),
            context: context);
      }

      return;
    } catch (e) {
      log('Error adding sync item: ${e.toString()}');
      if (context?.mounted == true) {
        JmsSnack.show(context!.localized.somethingWentWrong, context: context);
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
      final folder = item.directory.path;
      final account = path.join(root, subPath, item.userId);
      if (!validOfflineId(item.userId) ||
          !validOfflineId(item.id) ||
          !path.isWithin(account, folder) ||
          path.basename(folder) != item.id ||
          path.split(folder).contains('..')) {
        return false;
      }
      var pathSoFar = root;
      for (final part in path.split(path.relative(folder, from: root))) {
        pathSoFar = path.join(pathSoFar, part);
        if (checked.add(pathSoFar) && !await _plainFolder(pathSoFar)) return false;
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

  Future<bool> _deleteRows(List<SyncedItem> rows, int epoch) async {
    final owner = rows.first.userId;
    final root = savePath;
    bool current() => _currentLibrary(epoch, owner) && savePath == root;
    if (!current() || rows.any((row) => row.userId != owner)) return false;
    if (!await _ownsDownloads(rows, root, current)) return false;
    await Future.wait([
      for (final row in rows)
        if (row.path != null) _cancelOfflineTrickPlay(row.directory.path),
    ]);
    for (final row in rows) {
      if (!await _cancelMedia(row, current)) return false;
    }
    if (!await _ownsDownloads(rows, root, current)) return false;
    for (final row in rows) {
      if (!current()) return false;
      if (row.path != null && await row.directory.exists()) {
        if (!current()) return false;
        await row.directory.delete(recursive: true);
      }
      if (current()) ref.read(downloadTasksProvider(row.id).notifier).state = DownloadStream.empty(id: row.id);
    }
    if (!current()) return false;
    await _db.deleteAllItems(rows);
    return true;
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
    SyncedItem syncedItem = item;
    try {
      await ref.read(jellyApiProvider).userItemsItemIdUserDataPost(itemId: syncedItem.id, body: syncedItem.userData);
    } catch (e) {
      log('Error updating item: ${syncedItem.id}');
      syncedItem = syncedItem.copyWith(unSyncedData: true);
    }
    return _db.insertItem(syncedItem);
  }

  Future<void> queueDownloads(Iterable<SyncedItem> items, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final epoch = _offlineAccountEpoch;
    (Object, StackTrace)? firstError;
    for (final item in items) {
      if (!mounted || epoch != _offlineAccountEpoch || ref.read(userProvider)?.id != item.userId) break;
      try {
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

    if (!await _ownsDownloads([syncedItem], root, current)) return syncedItem;
    await _cancelOfflineTrickPlay(syncedItem.directory.path);
    if (!await _cancelMedia(syncedItem, current)) return syncedItem;
    if (!await _ownsDownloads([syncedItem], root, current)) return syncedItem;
    if (!await syncedItem.deleteMediaFiles(current) || !current()) return syncedItem;
    await _db.saveTrickPlay(syncedItem, null);
    if (!current()) return syncedItem;
    syncedItem = syncedItem.copyWith(transcodeDownloadModel: null, fTrickPlayModel: null);
    await updateItem(syncedItem);
    if (current()) {
      ref.read(downloadTasksProvider(syncedItem.id).notifier).state = DownloadStream.empty(id: syncedItem.id);
      await refresh();
    }
    return syncedItem;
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
    if (item.videoFile.existsSync()) return Future.value(true);
    if (ref.read(userProvider)?.id != item.userId) return Future.value(null);
    final directory = item.directory.path;
    final epoch = _offlineAccountEpoch;
    final key = (epoch, item.id);
    final pending = _preparingDownloads[key];
    if (pending != null) return pending.directory == directory ? pending.result : Future.value(false);

    Future<bool?> checkAndStart() async {
      final bool? existing;
      try {
        existing = await ref.read(backgroundDownloaderProvider.notifier).existingDownload(item.id, directory);
      } catch (_) {
        log('Could not check the offline download queue.');
        return false;
      }
      if (!mounted || _offlineAccountEpoch != epoch) return null;
      return existing ?? await start();
    }

    final result = checkAndStart().whenComplete(() {
      _preparingDownloads.remove(key);
    });
    _preparingDownloads[key] = (directory: directory, result: result);
    return result;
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
    bool isCurrentAccount() =>
        epoch == _offlineAccountEpoch && _matchesDownloadAccount(user, serverUrl) && (smartCurrent?.call() ?? true);

    final item = syncItem.createItemModel(ref);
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
      await writeMusicOverlayFile(syncItem, effectiveMusicTranscodeModel);
      if (!isCurrentAccount()) return null;
      await _saveSyncedLyrics(syncItem);
    } else {
      await writeOverlayFile(syncItem, effectiveTranscodeModel, subtitles);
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

  Future<bool> removeAllSyncedData({bool allAccounts = true}) async {
    final owner = _db.userId;
    final epoch = _offlineAccountEpoch;
    final root = savePath;
    if (_clearing || root == null || !path.isAbsolute(root) || !validOfflineId(owner)) return false;
    final parent = mainDirectory;
    final target = allAccounts ? parent : _userDirectory(owner)!;
    bool current() => _currentLibrary(epoch, owner) && root == savePath;
    bool inside(String folder) => path.isWithin(target.path, folder);
    bool preparing() => _preparingDownloads.values.any((entry) => inside(entry.directory));
    Future<bool> valid() async =>
        !preparing() && current() && await _plainFolder(parent.path) && await _plainFolder(target.path) && current();

    _clearing = true;
    try {
      if (!await valid()) return false;
      final pending = ref.read(activeDownloadTasksProvider).where((task) => inside(task.directory)).toList();
      await Future.wait(_offlineTrickPlay.keys.where(inside).toList().map(_cancelOfflineTrickPlay));
      for (final task in pending) {
        if (!current() || !await ref.read(backgroundDownloaderProvider).cancelTaskWithId(task.taskId)) return false;
      }
      if (preparing() || !current()) return false;
      if (await target.exists()) {
        if (!await valid()) return false;
        await target.delete(recursive: true);
      }
      // Finish the database half using the captured scope even when switching
      // during the filesystem operation. Never replace the new user's view.
      await _db.clearDatabase(owner: allAccounts ? null : owner);
      if (current()) {
        ref.invalidate(syncFileLengthProvider);
        ref.invalidate(downloadTasksProvider);
        ref.invalidate(activeDownloadTasksProvider);
        state = state.copyWith(items: []);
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

    final syncedItem = await _db.getItem(itemId).getSingleOrNull();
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
      if (!mainDirectory.existsSync()) return;
      final entries = await _db.downloadLocations();
      final missingEntries = entries.where((entry) => !entry.directory.existsSync()).toList();
      if (missingEntries.isEmpty) return;
      await _db.deleteAllItems(missingEntries);
    } catch (e) {
      log('Error cleaning up empty database entries: ${e.toString()}');
    }
  }
}

extension SyncNotifierHelpers on SyncNotifier {
  Future<SyncedItem> createSyncItem(BaseItemDto response, {SyncedItem? parent}) async {
    final ItemBaseModel item = ItemBaseModel.fromBaseDto(response, ref);

    final syncItem = await getSyncedItem(item.id) ?? await _syncItemData(parent, item, response);

    return syncItem.copyWith(
      fileSize: syncItem.fileSize ?? response.mediaSources?.firstOrNull?.size ?? 0,
      videoFileName: syncItem.videoFileName ?? response.path?.universalBasename ?? "",
    );
  }

  Future<SyncedItem> _syncItemData(SyncedItem? parent, ItemBaseModel item, BaseItemDto response, {Directory? directory}) async {
    final Directory? parentDirectory = parent?.directory;

    directory ??= await Directory(path.joinAll([(parentDirectory ?? saveDirectory)?.path ?? "", item.id])).create(recursive: true);

    File dataFile = File(path.joinAll([directory.path, 'data.json']));
    await dataFile.writeAsString(jsonEncode(response.toJson()));
    final imageData = switch (item) {
      AudioModel _ => _audioImageDataFromParent(parent: parent, directory: directory),
      PhotoModel photo => await saveImageData(photo.thumbnail, directory),
      _ => await saveImageData(item.images, directory),
    };

    SyncedItem syncItem = SyncedItem(
      id: item.id,
      parentId: parent?.id,
      sortName: response.sortName,
      fImages: imageData,
      userId: ref.read(userProvider)?.id ?? "",
      path: directory.path,
      userData: item.userData,
    );
    return syncItem;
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
    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) return null;

    SyncedItem syncItem = await createSyncItem(itemBaseModel);

    if (!syncItem.directory.existsSync()) return null;

    await _db.insertItem(syncItem);

    await syncFile(syncItem, skipDownload, transcodeModel: transcodeModel);

    return syncItem;
  }

  Future<SyncedItem?> syncAudio(
    AudioModel item, {
    bool skipDownload = false,
    SyncedItem? parent,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final existingSyncedItem = await getSyncedItem(item.id);
    if (existingSyncedItem != null && existingSyncedItem.videoFile.existsSync()) {
      return existingSyncedItem;
    }

    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) return null;

    SyncedItem? albumParent = parent;
    if (albumParent == null && itemBaseModel.albumId != null) {
      final albumResponse = await api.usersUserIdItemsItemIdGetBaseItem(
        itemId: itemBaseModel.albumId!,
      );
      if (albumResponse.body != null) {
        SyncedItem? artistItem;
        if (albumResponse.body!.parentId != null) {
          final artistResponse = await api.usersUserIdItemsItemIdGetBaseItem(
            itemId: albumResponse.body!.parentId!,
          );
          if (artistResponse.body != null) {
            artistItem = await createSyncItem(artistResponse.bodyOrThrow);
            await _db.insertItem(artistItem);
          }
        }
        final albumItem = await createSyncItem(albumResponse.bodyOrThrow, parent: artistItem);
        await _db.insertItem(albumItem);
        albumParent = albumItem;
      }
    }

    SyncedItem syncItem = await createSyncItem(itemBaseModel, parent: albumParent);

    if (!syncItem.directory.existsSync()) return null;

    await _db.insertItem(syncItem);

    await syncFile(syncItem, skipDownload, musicTranscodeModel: musicTranscodeModel);

    return syncItem;
  }

  Future<SyncedItem?> syncAlbum(
    AlbumModel item, {
    bool skipDownload = false,
    SyncedItem? parent,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) return null;

    SyncedItem? artistItem = parent;
    if (artistItem == null && itemBaseModel.parentId != null) {
      final artistResponse = await api.usersUserIdItemsItemIdGetBaseItem(
        itemId: itemBaseModel.parentId!,
      );
      if (artistResponse.body != null) {
        artistItem = await createSyncItem(artistResponse.bodyOrThrow);
        await _db.insertItem(artistItem);
      }
    }

    final albumItem = await createSyncItem(itemBaseModel, parent: artistItem);
    if (!albumItem.directory.existsSync()) return null;

    final tracksResponse = await api.itemsGet(
      parentId: item.id,
      includeItemTypes: [BaseItemKind.audio],
      recursive: false,
      enableUserData: true,
      fields: [
        ItemFields.mediastreams,
        ItemFields.mediasources,
        ItemFields.overview,
        ItemFields.path,
        ItemFields.parentid,
        ItemFields.sortname,
      ],
    );

    final tracks = tracksResponse.body?.items ?? [];

    final Map<String, SyncedItem> newItems = {albumItem.id: albumItem};
    final Map<String, SyncedItem> itemsToDownload = {};

    for (var i = 0; i < tracks.length; i++) {
      final track = tracks[i];
      final trackDto = await api.usersUserIdItemsItemIdGetBaseItem(itemId: track.id);
      if (trackDto.body == null) continue;
      final syncedTrack = await createSyncItem(trackDto.bodyOrThrow, parent: albumItem);
      newItems[syncedTrack.id] = syncedTrack;
      if (!await syncedTrack.videoFile.exists()) {
        itemsToDownload[syncedTrack.id] = syncedTrack;
      }
    }

    await _db.insertMultipleEntries(newItems.values.toList());

    if (!skipDownload) {
      for (var i = 0; i < itemsToDownload.length; i++) {
        final track = itemsToDownload.values.elementAt(i);
        syncFile(track, false, musicTranscodeModel: musicTranscodeModel);
      }
    }

    return albumItem;
  }

  Future<SyncedItem?> syncArtist(
    ArtistModel item, {
    bool skipDownload = false,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) return null;

    final artistItem = await createSyncItem(itemBaseModel);
    if (!artistItem.directory.existsSync()) return null;

    final albumsResponse = await api.itemsGet(
      parentId: item.id,
      includeItemTypes: [BaseItemKind.musicalbum],
      recursive: false,
      enableUserData: true,
      fields: [
        ItemFields.mediastreams,
        ItemFields.mediasources,
        ItemFields.overview,
        ItemFields.path,
        ItemFields.parentid,
        ItemFields.sortname,
      ],
    );

    final albums = albumsResponse.body?.items ?? [];

    final Map<String, SyncedItem> newItems = {artistItem.id: artistItem};
    final Map<String, SyncedItem> itemsToDownload = {};

    for (var i = 0; i < albums.length; i++) {
      final album = albums[i];
      final albumDto = await api.usersUserIdItemsItemIdGetBaseItem(itemId: album.id);
      if (albumDto.body == null) continue;
      final syncedAlbum = await createSyncItem(albumDto.bodyOrThrow, parent: artistItem);
      newItems[syncedAlbum.id] = syncedAlbum;

      final tracksResponse = await api.itemsGet(
        parentId: album.id,
        includeItemTypes: [BaseItemKind.audio],
        recursive: false,
        enableUserData: true,
        fields: [
          ItemFields.mediastreams,
          ItemFields.mediasources,
          ItemFields.overview,
          ItemFields.path,
          ItemFields.parentid,
          ItemFields.sortname,
        ],
      );

      final tracks = tracksResponse.body?.items ?? [];

      for (var j = 0; j < tracks.length; j++) {
        final track = tracks[j];
        final trackDto = await api.usersUserIdItemsItemIdGetBaseItem(itemId: track.id);
        if (trackDto.body == null) continue;
        final syncedTrack = await createSyncItem(trackDto.bodyOrThrow, parent: syncedAlbum);
        newItems[syncedTrack.id] = syncedTrack;
        if (!await syncedTrack.videoFile.exists()) {
          itemsToDownload[syncedTrack.id] = syncedTrack;
        }
      }
    }

    await _db.insertMultipleEntries(newItems.values.toList());

    if (!skipDownload) {
      for (var i = 0; i < itemsToDownload.length; i++) {
        final track = itemsToDownload.values.elementAt(i);
        syncFile(track, false, musicTranscodeModel: musicTranscodeModel);
      }
    }

    return artistItem;
  }

  Future<SyncedItem?> syncPlaylist(
    PlaylistModel item, {
    bool skipDownload = false,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) return null;

    final playlistItem = await createSyncItem(itemBaseModel);
    if (!playlistItem.directory.existsSync()) return null;

    await _db.insertItem(playlistItem);

    final tracksResponse = await api.playlistsPlaylistIdItemsGet(
      playlistId: item.id,
      enableUserData: true,
      fields: [
        ItemFields.mediastreams,
        ItemFields.mediasources,
        ItemFields.overview,
        ItemFields.path,
        ItemFields.parentid,
        ItemFields.sortname,
      ],
    );

    final playlistTracks = tracksResponse.body?.items.whereType<AudioModel>().toList() ?? [];

    final childIds = playlistTracks.map((e) => e.id).whereType<String>().toList();

    for (final track in playlistTracks) {
      await syncAudio(track, skipDownload: skipDownload, musicTranscodeModel: musicTranscodeModel);
    }

    await writePlaylistChildrenOverlay(playlistItem, childIds);

    return playlistItem;
  }

  Future<SyncedItem?> syncSeries(
    SeriesModel item, {
    SeasonModel? season,
    EpisodeModel? episode,
    TranscodeDownloadModel? transcodeModel,
  }) async {
    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    List<SyncedItem> newItems = [];

    SyncedItem seriesItem = await createSyncItem(response.bodyOrThrow);
    newItems.add(seriesItem);
    if (!seriesItem.directory.existsSync()) return null;

    final seasonsResponse = await api.showsSeriesIdSeasonsGet(
      seriesId: item.id,
      isMissing: false,
      enableUserData: true,
      fields: [
        ItemFields.mediastreams,
        ItemFields.mediasources,
        ItemFields.overview,
        ItemFields.mediasourcecount,
        ItemFields.airtime,
        ItemFields.datecreated,
        ItemFields.datelastmediaadded,
        ItemFields.datelastrefreshed,
        ItemFields.sortname,
        ItemFields.seasonuserdata,
        ItemFields.externalurls,
        ItemFields.genres,
        ItemFields.parentid,
        ItemFields.path,
        ItemFields.chapters,
        ItemFields.trickplay,
      ],
    );

    final seasons = seasonsResponse.body?.items ?? [];

    for (var i = 0; i < seasons.length; i++) {
      final newSeason = seasons[i];
      final syncedSeason = await createSyncItem(newSeason, parent: seriesItem);
      newItems.add(syncedSeason);
      final episodesResponse = await api.showsSeriesIdEpisodesGet(
        isMissing: false,
        enableUserData: true,
        fields: [
          ItemFields.mediastreams,
          ItemFields.mediasources,
          ItemFields.overview,
          ItemFields.mediasourcecount,
          ItemFields.airtime,
          ItemFields.datecreated,
          ItemFields.datelastmediaadded,
          ItemFields.datelastrefreshed,
          ItemFields.sortname,
          ItemFields.seasonuserdata,
          ItemFields.externalurls,
          ItemFields.genres,
          ItemFields.parentid,
          ItemFields.path,
          ItemFields.chapters,
          ItemFields.trickplay,
        ],
        seasonId: newSeason.id,
        seriesId: seriesItem.id,
      );

      final episodes = episodesResponse.body?.items?.where((ep) => ep.seasonId == newSeason.id).toList() ?? [];

      newItems.addAll(await Future.wait(episodes.map((ep) => createSyncItem(ep, parent: syncedSeason))));
    }

    await _db.insertMultipleEntries(newItems);

    if (episode != null) {
      final target = newItems.firstWhereOrNull((entry) => entry.id == episode.id);
      if (target != null) await syncFile(target, false, transcodeModel: transcodeModel);
    } else if (season != null) {
      final children = await getChildren(season.id);
      await queueDownloads(children.where((entry) => entry.itemModel is EpisodeModel), transcodeModel: transcodeModel);
    }

    return seriesItem;
  }

  Future<SyncedItem?> syncPhotoAlbum(String? albumId, {PhotoModel? photo}) async {
    if (albumId == null || albumId.isEmpty) return null;

    final albumResponse = await api.usersUserIdItemsItemIdGetBaseItem(itemId: albumId);
    final albumDto = albumResponse.body;
    if (albumDto == null) return null;

    final albumSyncItem = await createSyncItem(albumDto);
    if (!albumSyncItem.directory.existsSync()) return null;

    final List<String> photoIds;
    if (photo != null) {
      photoIds = [photo.id];
    } else {
      final childrenResponse = await api.itemsGet(
        parentId: albumId,
        includeItemTypes: [
          BaseItemKind.photo,
          BaseItemKind.video,
        ],
        recursive: true,
      );
      photoIds = childrenResponse.body?.items.whereType<PhotoModel>().map((e) => e.id).toList() ?? [];
    }

    final Map<String, SyncedItem> newItems = {albumSyncItem.id: albumSyncItem};
    final Map<String, SyncedItem> itemsToDownload = {};

    for (final photoId in photoIds) {
      final photoResponse = await api.usersUserIdItemsItemIdGetBaseItem(itemId: photoId);
      final photoDto = photoResponse.body;
      if (photoDto == null) continue;
      final photoSyncItem = _withPhotoFileName(await createSyncItem(photoDto, parent: albumSyncItem), photoDto);
      newItems[photoSyncItem.id] = photoSyncItem;
      if (!await photoSyncItem.videoFile.exists()) {
        itemsToDownload[photoSyncItem.id] = photoSyncItem;
      }
    }

    await _db.insertMultipleEntries(newItems.values.toList());

    for (final photoItem in itemsToDownload.values) {
      syncPhotoFile(photoItem);
    }

    return albumSyncItem;
  }

  SyncedItem _withPhotoFileName(SyncedItem item, BaseItemDto dto) {
    if (item.videoFileName?.isNotEmpty == true) return item;
    final container = dto.container?.split(',').firstOrNull?.trim();
    final extension = container?.isNotEmpty == true ? container! : (dto.type == BaseItemKind.video ? 'mp4' : 'jpg');
    return item.copyWith(videoFileName: '${item.id}.$extension');
  }

  Future<bool?> syncPhotoFile(SyncedItem photoItem) => _downloadOnce(photoItem, () => _preparePhotoDownload(photoItem));

  Future<bool?> _preparePhotoDownload(SyncedItem photoItem) async {
    final user = ref.read(userProvider);
    if (user == null || user.id != photoItem.userId) return null;
    final serverUrl = ref.read(serverUrlProvider);

    final fileName = photoItem.videoFileName;
    if (fileName == null || fileName.isEmpty) return null;

    try {
      await photoItem.directory.create(recursive: true);

      if (!_matchesDownloadAccount(user, serverUrl)) return null;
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

      return await ref.read(backgroundDownloaderProvider.notifier).enqueueDownload(downloadTask);
    } catch (_) {
      log('Offline photo download could not be queued.');
      return null;
    }
  }
}
