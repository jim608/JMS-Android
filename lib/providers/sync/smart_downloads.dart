part of '../sync_provider.dart';

extension SmartEpisodeDownloads on SyncNotifier {
  bool _canQueueSmart() =>
      mounted &&
      !kIsWeb &&
      ref.read(userProvider)?.canDownload == true &&
      !ref.read(incognitoProvider) &&
      ref.read(smartDownloadProvider).enabled;

  Future<void> episodeWatched(EpisodeModel episode) async {
    try {
      final series = episode.parentId;
      if (!mounted ||
          kIsWeb ||
          ref.read(incognitoProvider) ||
          series == null ||
          episode.season <= 0 ||
          episode.episode <= 0) {
        return;
      }
      await ref.read(smartDownloadProvider.notifier).queue(series, episode.id);
      await resumeSmartDownloads();
    } catch (_) {
      log('Could not schedule the next offline episode.');
    }
  }

  Future<void> resumeSmartDownloads() async {
    try {
      if (!_canQueueSmart() || ref.read(offlineStateProvider)) return;
      final network = ref.read(connectivityStatusProvider);
      if (ref.read(clientSettingsProvider).requireWifi &&
          network != ConnectionState.wifi &&
          network != ConnectionState.ethernet) {
        return;
      }
      final user = ref.read(userProvider)!;
      final server = ref.read(serverUrlProvider);
      final store = ref.read(smartDownloadProvider.notifier);
      final epoch = _offlineAccountEpoch;
      if (store.waiting.isEmpty) return;
      final root = saveDirectory;
      if (server == null ||
          server.isEmpty ||
          root == null ||
          !path.isAbsolute(root.path)) {
        return;
      }
      for (final entry in store.waiting.entries) {
        final series = entry.key;
        final finished = entry.value;
        if (!validOfflineId(series) ||
            !validOfflineId(finished) ||
            !store.preparing.add(series)) {
          continue;
        }
        final generation = store.revision;
        bool current() =>
            _matchesDownloadAccount(user, server) &&
            epoch == _offlineAccountEpoch &&
            _canQueueSmart() &&
            !ref.read(offlineStateProvider) &&
            identical(store, ref.read(smartDownloadProvider.notifier)) &&
            generation == store.revision &&
            store.waiting[series] == finished &&
            path.equals(root.path, path.join(mainDirectory.path, user.id));
        try {
          if (!current()) return;
          final response = await api.showsSeriesIdEpisodesGet(
            seriesId: series,
            isMissing: false,
            enableUserData: true,
            enableImages: false,
          );
          if (!current() ||
              response.statusCode != 200 ||
              response.body?.items == null) {
            continue;
          }
          final next = nextRegularEpisode(
            response.body!.items!,
            series,
            finished,
          );
          if (next == null) {
            await store.dequeue(series, finished);
            continue;
          }
          final target = await _prepareSmartMetadata(
            user,
            root,
            series,
            next,
            current,
          );
          if (!current() || target == null) continue;
          if (target.videoFile.existsSync()) {
            await store.dequeue(series, finished);
            continue;
          }
          final accepted = await _downloadOnce(target, () async {
            if (!current()) return false;
            return _prepareMediaDownload(
              target,
              false,
              null,
              null,
              smartCurrent: current,
              beginSmart: (task) =>
                  store.begin(target.id, finished, task.metaData),
            );
          });
          if (accepted == true && current()) {
            await store.dequeue(series, finished);
          }
        } catch (_) {
          log('Smart download deferred until the next connection.');
        } finally {
          store.preparing.remove(series);
          final latest = store.waiting[series];
          if (latest != null && latest != finished) {
            scheduleMicrotask(resumeSmartDownloads);
          }
        }
      }
    } catch (_) {
      log('Could not resume smart downloads.');
    }
  }

  Future<SyncedItem?> _prepareSmartMetadata(
    AccountModel user,
    Directory root,
    String series,
    BaseItemDto next,
    bool Function() current,
  ) async {
    SyncedItem? parent;
    final ids = [series, next.seasonId!, next.id!];
    if (ids.toSet().length != 3) return null;
    for (final id in ids) {
      if (!current()) return null;
      final response = await api.usersUserIdItemsItemIdGetBaseItem(itemId: id);
      final data = response.body;
      if (!current() ||
          response.statusCode != 200 ||
          data == null ||
          data.id != id ||
          (data.serverId != null && data.serverId != user.credentials.serverId)) {
        return null;
      }
      if (id == series && data.type != BaseItemKind.series) return null;
      if (id == next.seasonId &&
          (data.seriesId != series || data.type != BaseItemKind.season)) {
        return null;
      }
      if (id == next.id &&
          (data.seriesId != series ||
              data.seasonId != next.seasonId ||
              data.type != BaseItemKind.episode ||
              data.canDownload == false ||
              data.userData?.played == true)) {
        return null;
      }
      final expected = path.join((parent?.directory ?? root).path, id);
      final kind = FileSystemEntity.typeSync(expected, followLinks: false);
      if (kind != FileSystemEntityType.notFound &&
          kind != FileSystemEntityType.directory) {
        return null;
      }
      if (kind == FileSystemEntityType.directory &&
          !path.equals(
            Directory(expected).resolveSymbolicLinksSync(),
            path.join(
              (parent?.directory ?? root).resolveSymbolicLinksSync(),
              id,
            ),
          )) {
        return null;
      }
      final existing = await getSyncedItem(id);
      if (!current()) return null;
      if (existing != null) {
        if (existing.markedForDelete ||
            existing.userId != user.id ||
            existing.parentId != parent?.id ||
            !path.equals(existing.directory.path, expected) ||
            existing.data?.serverId != user.credentials.serverId) {
          return null;
        }
        parent = existing;
      } else {
        if (kind != FileSystemEntityType.notFound) return null;
        parent = await createSyncItem(data, parent: parent);
        if (!current() ||
            parent.id != id ||
            parent.userId != user.id ||
            !path.equals(parent.directory.path, expected)) {
          return null;
        }
        await _db.insertItem(parent);
      }
    }
    final name = parent?.videoFileName;
    if (!current() ||
        name == null ||
        name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.contains(RegExp(r'[/\\:]')) ||
        parent?.userData?.played == true) {
      return null;
    }
    return parent;
  }

  /// A queued task is not a playable copy. Only the native completion for the
  /// same account, attempt, destination and item can establish ownership.
  Future<void> smartDownloadCompleted(DownloadTask task) async {
    try {
      if (!_canQueueSmart() || task.baseDirectory != BaseDirectory.root) return;
      final store = ref.read(smartDownloadProvider.notifier);
      final after = store.predecessor(task.taskId, task.metaData);
      if (after == null) return;
      final epoch = _offlineAccountEpoch;
      final user = ref.read(userProvider)!;
      final previous = await getSyncedItem(after);
      final next = await getSyncedItem(task.taskId);
      if (!mounted ||
          epoch != _offlineAccountEpoch ||
          !_canQueueSmart() ||
          !store.enabled ||
          next == null ||
          next.markedForDelete ||
          next.userId != user.id ||
          !path.equals(next.directory.path, task.directory) ||
          next.videoFileName != task.filename) {
        return;
      }
      final root = saveDirectory;
      if (root == null) return;
      final removed = await store.completed(
        root: root,
        id: next.id,
        attempt: task.metaData,
        video: next.videoFile,
        previous: previous?.videoFile,
        mayRemove: () =>
            mounted &&
            epoch == _offlineAccountEpoch &&
            _canQueueSmart() &&
            previous != null &&
            previous.userId == user.id &&
            !previous.markedForDelete &&
            previous.data?.serverId == user.credentials.serverId &&
            next.data?.serverId == user.credentials.serverId &&
            previous.data?.seriesId != null &&
            previous.data?.seriesId == next.data?.seriesId &&
            ref.read(playBackModel)?.item.id != previous.id &&
            !ref.read(downloadTasksProvider(previous.id)).hasDownload,
      );
      if (removed && mounted && epoch == _offlineAccountEpoch) {
        ref.invalidate(downloadTasksProvider(after));
        await refresh();
      }
    } catch (_) {
      log(
        'Could not verify smart download completion. Keeping the previous episode.',
      );
    }
  }
}
