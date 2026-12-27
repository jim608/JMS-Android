import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:chopper/chopper.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show ApplyInterceptor, QueryExecutor, QueryInterceptor;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/artist_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/sync/smart_download_provider.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/items/season_model.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/models/items/trick_play_model.dart';
import 'package:jms/models/syncing/database_item.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/models/syncing/transcode_download_model.dart';
import 'package:jms/models/syncing/transcode_music_download_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync/background_download_provider.dart';
import 'package:jms/providers/sync/sync_provider_media.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/providers/user_provider.dart';

class _Context extends Fake implements BuildContext {}

class _SongSelects extends QueryInterceptor {
  int count = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) {
    if (args.any((id) => id is String && id.startsWith('clip-'))) count++;
    return executor.runSelect(statement, args);
  }
}

class _FixtureUser extends User {
  @override
  AccountModel? build() => null;

  void setAccount(AccountModel account) => state = account;
}

class _FixtureConnectivity extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
  void disconnect() => state = ConnectionState.offline;
  void reconnect() => state = ConnectionState.wifi;
}

class _FixtureJellyApi extends JellyApi {
  _FixtureJellyApi(this.service);
  final JellyService service;

  @override
  JellyService build() => service;
}

class _FixtureBackgroundDownloader extends BackgroundDownloader {
  _FixtureBackgroundDownloader(this.downloader);
  final FileDownloader downloader;

  @override
  FileDownloader build() => downloader;
}

class _Notifier extends SyncNotifier {
  _Notifier(super.ref, super.mobileDirectory, this.database) : super(database: database);

  final AppDatabase database;

  @override
  String get savePath => mobileDirectory.path;

  @override
  set state(SyncSettingsModel value) {}

  @override
  Future<int> updateItem(SyncedItem item) => database.insertItem(item);
}

class _MediaProbe extends _Notifier {
  _MediaProbe(super.ref, super.mobileDirectory, super.database, this.start);

  final Future<bool?> Function(String) start;
  @override
  Future<bool?> syncFile(
    SyncedItem syncItem,
    bool skipDownload, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) => start(syncItem.id);
}

class _QueueProbe extends _Notifier {
  _QueueProbe(super.ref, super.mobileDirectory, super.database, this.onItem);
  final Future<void> Function(SyncedItem) onItem;

  @override
  Future<void> syncSyncedItem(SyncedItem item, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) => onItem(item);
}

class _FixturePaths extends PathProviderPlatform {
  _FixturePaths(this.path);
  final String path;

  @override
  Future<String?> getTemporaryPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

class _Downloader extends Fake implements FileDownloader {
  _Downloader(this.events);
  final List<String> events;
  final enqueuedIds = <String>[];
  final canceledIds = <String>[];
  DownloadTask? downloadTask;
  bool acceptEnqueue = true;
  DownloadTask? nativeTask;
  bool failTaskLookup = false;

  @override
  Future<Task?> taskForId(String id) async {
    if (failTaskLookup) throw StateError('native task store unavailable');
    return nativeTask?.taskId == id ? nativeTask : null;
  }

  @override
  final database = _DownloadRecords();

  @override
  Future<bool> enqueue(Task task) async {
    enqueuedIds.add(task.taskId);
    downloadTask = task as DownloadTask;
    events.add('media');
    return acceptEnqueue;
  }

  @override
  Future<bool> cancelAll({Iterable<Task>? tasks, String? group}) async {
    canceledIds.addAll(tasks?.map((task) => task.taskId) ?? []);
    return true;
  }

  @override
  Future<bool> cancelTaskWithId(String taskId) async {
    canceledIds.add(taskId);
    return true;
  }
}

class _DownloadRecords extends Fake implements Database {
  @override
  Future<TaskRecord?> recordForId(String id) async => null;
}

class _HeldSegments extends _Api {
  final started = Completer<void>(), finished = Completer<void>();
  @override
  Future<Response<MediaSegmentsModel>?> mediaSegmentsGet({required String id}) async {
    started.complete();
    await finished.future;
    return null;
  }

  @override
  Future<Response<TrickPlayModel>?> getTrickPlay({required ItemBaseModel? item, int? width, required Ref ref}) async =>
      null;
}

class _SeasonApi extends _Api {
  final firstRequest = Completer<void>();
  final allowFirst = Completer<void>();
  List<BaseItemDto>? catalog;

  @override
  Future<Response<PlaybackInfoResponse>> itemsItemIdPlaybackInfoPost({
    required String? itemId,
    required PlaybackInfoDto? body,
  }) async {
    if (itemId == 'ep1' && !firstRequest.isCompleted) {
      firstRequest.complete();
      await allowFirst.future;
    }
    return super.itemsItemIdPlaybackInfoPost(itemId: itemId, body: body);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final children = switch (invocation.memberName) {
      #showsSeriesIdSeasonsGet => [details['season']!],
      #showsSeriesIdEpisodesGet => catalog ?? [details['ep2']!, details['ep1']!],
      _ => null,
    };
    if (children == null) return super.noSuchMethod(invocation);
    return Future.value(Response(http.Response('', 200), BaseItemDtoQueryResult(items: children)));
  }

  @override
  Future<Response<TrickPlayModel>?> getTrickPlay({required ItemBaseModel? item, int? width, required Ref ref}) async => null;
}

class _CatalogApi extends _Api {
  final seasons = <BaseItemDto>[];
  final episodes = <BaseItemDto>[];
  final children = <String, List<ItemBaseModel>>{};
  final reads = <String?>[];
  final listReads = <String>[];
  final gate = Completer<void>();
  String? hold;
  bool incomplete = false;
  int active = 0;
  int peak = 0;

  @override
  Future<Response<BaseItemDto>> usersUserIdItemsItemIdGetBaseItem({String? itemId}) async {
    active++;
    if (active > peak) peak = active;
    try {
      if (itemId == hold) await gate.future;
      await Future<void>.delayed(Duration.zero);
      return await super.usersUserIdItemsItemIdGetBaseItem(itemId: itemId);
    } finally {
      active--;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final args = invocation.namedArguments;
    switch (invocation.memberName) {
      case #itemsGet:
      case #playlistsPlaylistIdItemsGet:
        final parent = (args[#parentId] ?? args[#playlistId]) as String;
        listReads.add(parent);
        return Future.value(Response(http.Response('', 200), ServerQueryResult(items: children[parent]!)));
      case #showsSeriesIdSeasonsGet:
        return Future.value(Response(http.Response('', 200), BaseItemDtoQueryResult(items: seasons)));
      case #showsSeriesIdEpisodesGet:
        final season = args[#seasonId] as String?;
        reads.add(season);
        final matches = episodes.where((row) => season == null || row.seasonId == season).toList();
        final rows = incomplete && season == null ? matches.take(1).toList() : matches;
        return Future.value(
          Response(http.Response('', 200), BaseItemDtoQueryResult(items: rows, totalRecordCount: matches.length)),
        );
      default:
        return super.noSuchMethod(invocation);
    }
  }
}

class _Api extends Fake implements JellyService {
  _Api({this.manifestRequested, this.pendingManifest});

  final Completer<void>? manifestRequested;
  final Future<Response<TrickPlayModel>?>? pendingManifest;
  final details = <String, BaseItemDto>{};
  final requestedDetails = <String>[];

  @override
  Future<Response<BaseItemDto>> usersUserIdItemsItemIdGetBaseItem({String? itemId}) async {
    requestedDetails.add(itemId!);
    return Response(http.Response('', 200), details[itemId]!);
  }

  @override
  Future<Response<PlaybackInfoResponse>> itemsItemIdPlaybackInfoPost({
    required String? itemId,
    required PlaybackInfoDto? body,
  }) async => Response(
    http.Response('', 200),
    const PlaybackInfoResponse(mediaSources: [MediaSourceInfo(id: 'source', supportsDirectPlay: true)]),
  );

  @override
  Future<Response<MediaSegmentsModel>?> mediaSegmentsGet({required String id}) async => null;

  @override
  Future<Response<TrickPlayModel>?> getTrickPlay({required ItemBaseModel? item, int? width, required Ref ref}) async {
    manifestRequested?.complete();
    if (pendingManifest case final pending?) return pending;
    return Response(
      http.Response('', 200),
      TrickPlayModel(
        width: 10,
        height: 10,
        tileWidth: 1,
        tileHeight: 1,
        thumbnailCount: 1,
        interval: const Duration(seconds: 5),
        images: ['https://fixture.invalid/tile.jpg'],
      ),
    );
  }
}

SubStreamModel _subtitle(int index) => SubStreamModel(
  name: 'Chinese',
  id: 'track-$index',
  title: 'Chinese',
  displayTitle: 'Chinese',
  language: 'chi',
  codec: 'ass',
  url: 'https://fixture.invalid/subtitle/$index',
  isDefault: false,
  isExternal: true,
  index: index,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory sandbox;
  late Directory directory;
  late ProviderContainer container;
  late Ref ref;
  late _Notifier notifier;
  late SyncedItem item;
  late AppDatabase database;
  late _SongSelects reads;
  late _Api service;
  late _Downloader downloadFixture;

  void setAccount(AccountModel account) => (container.read(userProvider.notifier) as _FixtureUser).setAccount(account);
  void setServer(String serverUrl) => container.read(serverUrlProvider.notifier).state = serverUrl;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('jms-offline-test-');
    directory = await Directory(path.join(sandbox.path, 'Synced', 'user')).create(recursive: true);
    service = _Api();
    downloadFixture = _Downloader([]);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        userProvider.overrideWith(_FixtureUser.new),
        connectivityStatusProvider.overrideWith(_FixtureConnectivity.new),
        serverUrlProvider.overrideWith((ref) => null),
        jellyApiProvider.overrideWith(() => _FixtureJellyApi(service)),
        backgroundDownloaderProvider.overrideWith(() => _FixtureBackgroundDownloader(downloadFixture)),
      ],
    );
    final fixture = Provider<_Notifier>((providerRef) {
      ref = providerRef;
      reads = _SongSelects();
      database = AppDatabase(ref, NativeDatabase.memory().interceptWith(reads));
      return _Notifier(ref, sandbox, database);
    });
    notifier = container.read(fixture);
    item = SyncedItem(id: 'movie', userId: 'user', path: directory.path, videoFileName: 'movie.mkv');
  });

  tearDown(() async {
    notifier.dispose();
    container.dispose();
    await database.close();
    await sandbox.delete(recursive: true);
  });

  test('same-label offline subtitles keep separate contents', () async {
    final tracks = await http.runWithClient(
      () => notifier.saveExternalSubtitles([_subtitle(4), _subtitle(7)], item),
      () => MockClient((request) async => http.Response(request.url.pathSegments.last, 200)),
    );

    expect(tracks.map((track) => track.url).toSet(), hasLength(2));
    expect(await File(tracks.first.url!).readAsString(), '4');
    expect(await File(tracks.last.url!).readAsString(), '7');
  });

  Future<_Downloader> prepareSync(List<String> events, {_Api? api}) async {
    downloadFixture = _Downloader(events);
    service = api ?? _Api();
    setServer('https://fixture.invalid');
    setAccount(
      AccountModel(
        name: 'Synthetic',
        id: 'user',
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel(token: 'synthetic', url: 'https://fixture.invalid'),
      ),
    );
    await item.dataFile.writeAsString('{"Id":"movie","Name":"Synthetic movie","Type":"Movie","MediaType":"Video"}');
    return downloadFixture;
  }

  test('confirmed item removal wins over pending playback-info request', () async {
    final hold = _SeasonApi();
    final downloader = await prepareSync([], api: hold);
    final row = item.copyWith(id: 'ep1', path: path.join(directory.path, 'ep1'));
    await row.directory.create();
    await row.dataFile.writeAsString('{"Id":"ep1","Name":"Synthetic movie","Type":"Movie","MediaType":"Video"}');
    await database.insertItem(row);
    final job = notifier.syncFile(row, false);
    await hold.firstRequest.future.timeout(const Duration(seconds: 3));
    final removed = await notifier.removeSync(_Context(), row);
    final pre = await row.directory.exists();
    final during = await notifier.getSyncedItem(row.id);
    hold.allowFirst.complete();
    final accepted = await job;
    final folder = await row.directory.exists();
    final entry = await notifier.getSyncedItem(row.id);
    expect(removed, isTrue);
    expect(pre, isFalse);
    expect(during, isNull);
    expect(accepted, isNot(true));
    expect(downloader.enqueuedIds, isEmpty);
    expect(folder, isFalse);
    expect(entry, isNull);
  });

  test('same UUID on a second server must not clear first server files as my downloads', () async {
    await prepareSync([]);
    final first = container.read(userProvider)!;
    setAccount(first.copyWith(credentials: first.credentials.copyWith(serverId: 'origin-one')));
    final row = item.copyWith(path: path.join(directory.path, 'movie'));
    await row.directory.create();
    await row.dataFile.writeAsString(
      '{"Id":"movie","ServerId":"origin-one","Name":"Synthetic movie","Type":"Movie","MediaType":"Video"}',
    );
    await row.videoFile.writeAsString('keep');
    await database.insertItem(row);
    final firstRow = await notifier.getSyncedItem('movie');
    setServer('https://second.example.invalid');
    setAccount(
      first.copyWith(
        credentials: first.credentials.copyWith(serverId: 'origin-two', url: 'https://second.example.invalid'),
      ),
    );
    final secondRow = await notifier.getSyncedItem('movie');
    final removed = await notifier.removeAllSyncedData();
    final folder = await row.videoFile.exists();
    expect(firstRow?.itemModel?.name, 'Synthetic movie');
    expect(secondRow, isNull);
    expect(removed, isFalse);
    expect(folder, isTrue);
    setAccount(first.copyWith(credentials: first.credentials.copyWith(serverId: 'origin-one')));
    expect((await notifier.getSyncedItem('movie'))?.itemModel?.name, 'Synthetic movie');
  });

  test('downloads from another desktop root remain associated after my clear', () async {
    await prepareSync([]);
    final current = item.copyWith(path: path.join(directory.path, 'movie'));
    final old = item.copyWith(id: 'old', path: path.join(sandbox.path, 'old-root', 'Synced', 'user', 'old'));
    for (final row in [current, old]) {
      await row.directory.create(recursive: true);
      await row.dataFile.writeAsString(
        '{"Id":"${row.id}","Name":"Synthetic movie","Type":"Movie","MediaType":"Video"}',
      );
      await row.videoFile.writeAsString('keep');
      await database.insertItem(row);
    }
    final removed = await notifier.removeAllSyncedData(allAccounts: false);
    final file = await old.videoFile.exists();
    final entry = await notifier.getSyncedItem(old.id);
    expect(removed, isTrue);
    expect(await current.videoFile.exists(), isFalse);
    expect(await notifier.getSyncedItem(current.id), isNull);
    expect(file, isTrue);
    expect(entry, isNotNull);
  });

  test('media-only deletion retires its own pending request and keeps a retry available', () async {
    final api = _SeasonApi();
    final downloader = await prepareSync([], api: api);
    final row = item.copyWith(id: 'ep1', path: path.join(directory.path, 'ep1'));
    await row.directory.create();
    await row.dataFile.writeAsString('{"Id":"ep1","Name":"Movie","Type":"Movie"}');
    await database.insertItem(row);
    final pending = notifier.syncFile(row, false);
    await api.firstRequest.future.timeout(const Duration(seconds: 3));
    await notifier.deleteFullSyncFiles(row, null);
    expect(await notifier.getSyncedItem(row.id), isNotNull);
    expect(await notifier.syncFile(row, false), isTrue);
    api.allowFirst.complete();
    expect(await pending, isNull);
    expect(downloader.enqueuedIds, [row.id]);
  });

  test('mixed servers keep distinct downloads even with the same user ID', () async {
    await prepareSync([]);
    final account = container.read(userProvider)!;
    setAccount(account.copyWith(credentials: account.credentials.copyWith(serverId: 'one')));
    final rows = [
      for (final id in ['one', 'two']) item.copyWith(id: id, path: path.join(directory.path, id)),
    ];
    for (final row in rows) {
      await row.directory.create();
      await row.dataFile.writeAsString(
        jsonEncode(BaseItemDto(id: row.id, name: row.id, serverId: row.id, type: BaseItemKind.movie).toJson()),
      );
      await row.videoFile.writeAsString('keep');
    }
    await database.insertMultipleEntries(rows);
    expect((await database.getParentItems.get()).nonNulls.map((row) => row.id), ['one']);
    expect(await notifier.watchItem('two').first, isNull);
    expect(
      await notifier.directorySize,
      await item.dataFile.length() + await rows.first.videoFile.length() + await rows.first.dataFile.length(),
    );
    expect(await notifier.getOfflineLibrary([rows.last]), isEmpty);
    expect(await notifier.removeSync(_Context(), rows.last), isFalse);
    expect(await notifier.removeAllSyncedData(allAccounts: false), isTrue);
    expect(await rows.first.videoFile.exists(), isFalse);
    expect(await rows.last.videoFile.readAsString(), 'keep');
    expect(await notifier.directorySize, await item.dataFile.length());
    setAccount(account.copyWith(credentials: account.credentials.copyWith(serverId: 'two')));
    expect((await notifier.getSyncedItem('two'))?.id, 'two');
  });

  test('foreign rows cannot be reclaimed during import or erased through a local parent', () async {
    await prepareSync([]);
    final account = container.read(userProvider)!;
    setAccount(account.copyWith(credentials: account.credentials.copyWith(serverId: 'one')));
    final root = item.copyWith(id: 'show', path: path.join(directory.path, 'show'));
    final child = root.copyWith(parentId: 'show', id: 'ep1', path: path.join(root.path!, 'ep1'));
    await child.directory.create(recursive: true);
    await root.dataFile.writeAsString('{"Id":"show","ServerId":"one","Type":"Series"}');
    await child.dataFile.writeAsString('{"Id":"ep1","ServerId":"two","Type":"Episode"}');
    await child.videoFile.writeAsString('keep');
    await database.insertMultipleEntries([root, child]);
    expect(await notifier.getChildren(root.id), isEmpty);
    expect(await notifier.getNestedChildren(root), isEmpty);
    await expectLater(
      notifier.createSyncItem(const BaseItemDto(id: 'ep1', type: BaseItemKind.episode, serverId: 'one')),
      throwsStateError,
    );
    expect(await notifier.removeAllSyncedData(allAccounts: false), isFalse);
    expect(await notifier.removeSync(_Context(), root), isFalse);
    expect(await child.videoFile.readAsString(), 'keep');
  });

  test('legacy items remain visible unless the saved accounts make the source ambiguous', () async {
    await prepareSync([]);
    final account = container.read(userProvider)!;
    final first = account.copyWith(credentials: account.credentials.copyWith(serverId: 'one'));
    final second = account.copyWith(credentials: account.credentials.copyWith(serverId: 'two'));
    setAccount(first);
    final old = item.copyWith(path: path.join(directory.path, 'movie'));
    await old.directory.create();
    await old.dataFile.writeAsString('{"Id":"movie","Name":"Old","Type":"Movie"}');
    await database.insertItem(old);
    expect((await notifier.getSyncedItem('movie'))?.itemModel?.name, 'Old');
    final created = await notifier.createSyncItem(const BaseItemDto(id: 'recent', type: BaseItemKind.movie));
    expect(created.data?.serverId, 'one');
    await container.read(sharedUtilityProvider).saveAccounts([first, second]);
    setAccount(second);
    expect(await notifier.getSyncedItem('movie'), isNull);
    expect(await notifier.removeSync(_Context(), old), isFalse);
    expect(await notifier.removeAllSyncedData(allAccounts: false), isFalse);
    expect(await old.dataFile.exists(), isTrue);
  });

  test('offline library keeps each tree in root order and excludes other users, stale roots and orphans', () async {
    await prepareSync([]);
    SyncedItem row(String id, [String? parent, String user = 'user']) =>
        SyncedItem(id: id, userId: user, parentId: parent, path: path.join(directory.path, id));
    final roots = [row('z'), row('a'), row('detached', null, 'other')];
    await database.insertMultipleEntries([
      ...roots,
      row('s1', 'a'), row('e1', 's1'), row('e2', 's1'), row('album', 'z'), row('track', 'album'),
      row('hidden', 'a', 'other'), row('orphan', 'unknown'), row('stale', 'detached'),
    ]);
    final expected = [
      for (final root in roots.take(2)) ...await notifier.getNestedChildren(root),
      ...roots.take(2),
    ];
    final result = await notifier.getOfflineLibrary(roots);
    expect(result.map((e) => e.id), expected.map((e) => e.id));
    expect(result.map((e) => e.id), ['album', 'track', 's1', 'e1', 'e2', 'z', 'a']);
    expect(await notifier.getOfflineLibrary([]), isEmpty);
  });

  test('leaving and returning to the same server cannot finish a previous media preparation', () async {
    final hold = _HeldSegments();
    final downloader = await prepareSync([], api: hold);
    final job = notifier.syncFile(item, false);
    await hold.started.future.timeout(const Duration(seconds: 3));
    setServer('https://second.example.invalid');
    setServer('https://fixture.invalid');
    hold.finished.complete();
    expect(await job, isNull);
    expect(downloader.enqueuedIds, isEmpty);
    expect(await item.overlayFile.exists(), isFalse);
    expect(await notifier.getSyncedItem(item.id), isNull);
  });

  test('library refresh picks up detached files without a download callback', () async {
    await prepareSync([]);
    final local = item.copyWith(fileSize: 10);
    await local.videoFile.writeAsString('complete');
    final size = syncSizeProvider(local, const []);
    final status = syncDownloadStatusProvider(local, const []);
    container.listen(size, (_, _) {});
    container.listen(status, (_, _) {});
    expect(container.read(size), 8);
    expect(container.read(status)?.status, TaskStatus.complete);
    await local.videoFile.delete();
    await notifier.refresh();
    expect(container.read(size), 10);
    expect(container.read(status)?.status, TaskStatus.notFound);
    await local.videoFile.writeAsString('new');
    await notifier.refresh();
    expect(container.read(size), 3);
    expect(container.read(status)?.status, TaskStatus.complete);
  });

  Future<SyncedItem> playlist(String id, List<String> ids) async {
    final list = SyncedItem(
      id: id,
      userId: 'user',
      path: path.join(directory.path, id),
      itemModel: PlaylistModel.fromBaseDto(BaseItemDto(id: id, type: BaseItemKind.playlist), null),
    );
    await list.directory.create();
    await list.overlayFile.writeAsString(jsonEncode({'playlistChildIds': ids}));
    return list;
  }

  Future<void> saveSongs(Iterable<String> ids) async {
    final songs = [
      for (final id in ids) SyncedItem(id: id, userId: 'user', parentId: 'album', path: path.join(directory.path, id)),
    ];
    for (final song in songs) {
      await song.directory.create();
      await song.dataFile.writeAsString(jsonEncode({'Id': song.id, 'Name': song.id, 'Type': 'Audio'}));
    }
    await database.insertMultipleEntries(songs);
  }

  test('an implicit playlist deletion keeps tracks present in the library', () async {
    await prepareSync([]);
    final list = await playlist('keep', ['clip-1']);
    await database.insertItem(list);
    await saveSongs(['clip-1']);
    final existing = (await notifier.getSyncedItem('clip-1'))!;
    expect(await notifier.removeSync(_Context(), list), isTrue);
    expect(await notifier.getSyncedItem(list.id), isNull);
    expect(await notifier.getSyncedItem('clip-1'), isNotNull);
    expect(await existing.dataFile.exists(), isTrue);
  });

  test('explicit linked deletion processes each valid track once and never removes a movie', () async {
    final downloader = await prepareSync([]);
    final list = await playlist('remove', ['clip-1', 'clip-1', 'film', 'missing']);
    await database.insertItem(list);
    await saveSongs(['clip-1']);
    final film = item.copyWith(id: 'film', path: path.join(directory.path, 'film'));
    await film.directory.create();
    await film.dataFile.writeAsString('{"Id":"film","Name":"stay","Type":"Movie"}');
    await database.insertItem(film);
    expect(await notifier.removePlaylistSync(_Context(), list, removeLinkedItems: true), isTrue);
    expect(await notifier.getSyncedItem(list.id), isNull);
    expect(await notifier.getSyncedItem('clip-1'), isNull);
    expect(await notifier.getSyncedItem('film'), isNotNull);
    expect(await film.dataFile.exists(), isTrue);
    expect(downloader.canceledIds, unorderedEquals(['clip-1', list.id]));
  });

  for (final sibling in [false, true]) {
    test('playlist cleanup removes only empty albums and artists (non-audio child: $sibling)', () async {
      final downloader = await prepareSync([]);
      final list = await playlist('remove', ['clip-1']);
      final artist = SyncedItem(id: 'artist', userId: 'user', path: path.join(directory.path, 'artist'));
      final album = SyncedItem(
        id: 'album',
        userId: 'user',
        parentId: artist.id,
        path: path.join(artist.path!, 'album'),
      );
      await album.directory.create(recursive: true);
      await artist.dataFile.writeAsString('{"Id":"artist","Name":"artist","Type":"MusicArtist"}');
      await album.dataFile.writeAsString('{"Id":"album","Name":"album","Type":"MusicAlbum"}');
      final other = item.copyWith(id: 'movie', parentId: album.id, path: path.join(album.path!, 'movie'));
      if (sibling) {
        await other.directory.create();
        await other.dataFile.writeAsString('{"Id":"movie","Name":"keep","Type":"Movie"}');
      }
      await database.insertMultipleEntries([list, artist, album, if (sibling) other]);
      await saveSongs(['clip-1']);
      expect(await notifier.removePlaylistSync(_Context(), list, removeLinkedItems: true), isTrue);
      expect(await album.directory.exists(), sibling);
      expect(await artist.directory.exists(), sibling);
      expect(await other.dataFile.exists(), sibling);
      expect(
        downloader.canceledIds,
        unorderedEquals([
          'clip-1',
          list.id,
          if (!sibling) ...['album', 'artist'],
        ]),
      );
    });
  }

  test('a server switch while resolving linked rows cannot authorize removal', () async {
    await prepareSync([]);
    final list = await playlist('stale', ['clip-1']);
    await database.insertItem(list);
    await saveSongs(['clip-1']);
    final pending = notifier.removePlaylistSync(_Context(), list, removeLinkedItems: true);
    setServer('https://different.example.invalid');
    setServer('https://fixture.invalid');
    expect(await pending, isFalse);
    expect(await notifier.getSyncedItem('clip-1'), isNotNull);
    expect(await notifier.getSyncedItem(list.id), isNotNull);
    expect(await list.overlayFile.exists(), isTrue);
  });

  test('stale file and root commands cannot delete data from another user', () async {
    final downloader = await prepareSync([]);
    final stale = item.copyWith(id: 'saved-film', userId: 'previous', path: path.join(directory.path, 'previous'));
    await stale.directory.create();
    await stale.videoFile.writeAsString('saved');
    await database.insertItem(stale);
    await notifier.deleteFullSyncFiles(stale, null);
    expect(await stale.videoFile.exists(), isTrue);
    expect(await notifier.removeSync(_Context(), stale), isFalse);
    expect(await stale.videoFile.exists(), isTrue);
    expect(downloader.canceledIds, isEmpty);
  });

  test('an active task belonging to another path cannot be cancelled by a matching item ID', () async {
    final downloader = await prepareSync([]);
    final movie = item.copyWith(path: path.join(directory.path, item.id));
    await movie.directory.create();
    await movie.videoFile.writeAsString('keep');
    await database.insertItem(movie);
    downloader.nativeTask = DownloadTask(
      taskId: movie.id,
      url: 'https://fixture.invalid/another',
      directory: path.join(sandbox.path, 'Synced', 'other', movie.id),
      baseDirectory: BaseDirectory.root,
      filename: 'movie.mkv',
      metaData: 'jms.1.unrelated.attempt',
    );
    await notifier.deleteFullSyncFiles(movie, null);
    expect(await notifier.removeSync(_Context(), movie), isFalse);
    expect(await movie.videoFile.readAsString(), 'keep');
    expect(downloader.canceledIds, isEmpty);
  });

  test('size counts media files once and does not create folders by reading preferences', () async {
    await prepareSync([]);
    final first = File(path.join(directory.path, 'one'));
    final sub = await Directory(path.join(directory.path, 'sub')).create();
    final second = File(path.join(sub.path, 'two'));
    await first.writeAsString('123');
    await second.writeAsString('45678');
    final siblings = await Directory(path.join(sandbox.path, 'Synced', 'other')).create();
    await File(path.join(siblings.path, 'old')).writeAsString('other');
    expect(await notifier.directorySize, 8 + await item.dataFile.length());
    expect(await File(path.join(directory.path, '.nomedia')).exists(), isFalse);
    await directory.delete(recursive: true);
    expect(await notifier.directorySize, 0);
    expect(await directory.exists(), isFalse);
  });

  for (final all in [false, true]) {
    test('clear matches the confirmed disk and database scope (all accounts: $all)', () async {
      await prepareSync([]);
      final other = await Directory(path.join(sandbox.path, 'Synced', 'other')).create();
      final markers = <File>[
        for (final dir in [directory, other, sandbox]) File(path.join(dir.path, 'marker')),
      ];
      for (final file in markers) {
        await file.writeAsString('keep');
      }
      await database.insertMultipleEntries([item, item.copyWith(id: 'second', userId: 'other', path: other.path)]);
      expect(await notifier.removeAllSyncedData(allAccounts: all), isTrue);
      final rows = await database.select(database.databaseItems).get();
      expect(rows.map((row) => row.userId), all ? isEmpty : equals(['other']));
      expect(await Future.wait(markers.map((file) => file.exists())), [false, !all, true]);
    });
  }

  test('clearing the open download store removes rows immediately and keeps unrelated files', () async {
    final original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FixturePaths(directory.path);
    try {
      await prepareSync([]);
      final other = item.copyWith(id: 'second', userId: 'other');
      await database.insertMultipleEntries([item, other]);
      final marker = File(path.join(directory.path, 'personal.txt'));
      await marker.writeAsString('keep');
      await database.clearDatabase();
      expect(await database.select(database.databaseItems).get(), isEmpty);
      expect(await marker.readAsString(), 'keep');
      await database.insertItem(item);
      expect(await notifier.getSyncedItem(item.id), isNotNull);
    } finally {
      PathProviderPlatform.instance = original;
    }
  });

  test('even a matching folder name outside this account is never removed', () async {
    final downloader = await prepareSync([]);
    for (final root in [sandbox.path, path.join(sandbox.path, 'Synced', 'other')]) {
      final bad = item.copyWith(path: path.join(root, item.id));
      await bad.directory.create(recursive: true);
      await bad.videoFile.writeAsString('keep');
      await database.insertItem(bad);
      expect(await notifier.removeSync(_Context(), bad), isFalse);
      expect(await bad.videoFile.readAsString(), 'keep');
      expect(downloader.canceledIds, isEmpty);
    }
  });

  test('a matching database row cannot erase an unrelated folder', () async {
    final downloader = await prepareSync([]);
    final personal = await Directory(path.join(directory.path, 'personal')).create();
    final marker = File(path.join(personal.path, 'notes.txt'));
    await marker.writeAsString('keep');
    final bad = item.copyWith(path: personal.path);
    await database.insertItem(bad);
    expect(await notifier.removeSync(_Context(), bad), isFalse);
    expect(await marker.readAsString(), 'keep');
    expect(downloader.canceledIds, isEmpty);
    expect(await notifier.getSyncedItem(bad.id), isNotNull);
  });

  test('a stored filename may not reach outside its item directory', () async {
    final downloader = await prepareSync([]);
    final media = await Directory(path.join(directory.path, 'movie')).create();
    final marker = File(path.join(directory.path, 'personal.txt'));
    await marker.writeAsString('keep');
    final bad = item.copyWith(path: media.path, videoFileName: path.join('..', 'personal.txt'));
    await database.insertItem(bad);
    await notifier.deleteFullSyncFiles(bad, null);
    expect(await marker.exists(), isTrue);
    expect(downloader.canceledIds, isEmpty);
    expect(await notifier.getSyncedItem(bad.id), isNotNull);
  });

  test('a missing media name never identifies a literal file called null', () async {
    await prepareSync([]);
    final row = SyncedItem(id: 'unnamed', userId: 'user', path: path.join(directory.path, 'unnamed'));
    await row.directory.create();
    final unrelated = File(path.join(row.path!, 'null'));
    await unrelated.writeAsString('keep');
    await database.insertItem(row);
    await notifier.deleteFullSyncFiles(row, null);
    expect(await unrelated.exists(), isTrue);
  });

  test('a stale row with the current ID cannot remove a replacement at another path', () async {
    final downloader = await prepareSync([]);
    final old = item.copyWith(id: 'same-id', path: path.join(directory.path, 'old'));
    final current = old.copyWith(path: path.join(directory.path, 'new'));
    for (final entry in [old, current]) {
      await entry.directory.create();
      await entry.videoFile.writeAsString('keep');
    }
    await database.insertItem(current);
    await notifier.deleteFullSyncFiles(old, null);
    expect(await old.videoFile.exists(), isTrue);
    expect(await notifier.removeSync(_Context(), old), isFalse);
    expect((await notifier.getSyncedItem(old.id))?.path, current.path);
    expect(await current.videoFile.exists(), isTrue);
    expect(downloader.canceledIds, isEmpty);
  });

  test('confirmed deletion of the current movie only clears its media and retains the row', () async {
    final downloader = await prepareSync([]);
    item = item.copyWith(path: path.join(directory.path, item.id));
    await item.directory.create();
    await item.dataFile.writeAsString('{"Id":"movie","Name":"movie","Type":"Movie"}');
    await item.videoFile.writeAsString('content');
    await database.insertItem(item);
    await notifier.deleteFullSyncFiles(item, null);
    expect(await item.videoFile.exists(), isFalse);
    expect(await item.dataFile.exists(), isTrue);
    expect(await notifier.getSyncedItem(item.id), isNotNull);
    expect(downloader.canceledIds, [item.id]);
  });

  test('overlapping offline playlists fetch each track in one bounded SQL batch', () async {
    await prepareSync([]);
    final ids = List.generate(120, (i) => 'clip-${i % 20}');
    final lists = [await playlist('morning', ids), await playlist('evening', ids.reversed.toList())];
    await saveSongs(ids.toSet());
    final samples = <int>[];
    for (var i = 0; i < 14; i++) {
      reads.count = 0;
      final clock = Stopwatch()..start();
      final rows = await notifier.getOfflineLibrary(lists);
      clock.stop();
      expect(rows.map((row) => row.id), [...ids, ...ids.reversed, 'morning', 'evening']);
      if (i >= 3) samples.add(clock.elapsedMicroseconds);
    }
    samples.sort();
    debugPrint('OFFLINE playlist_items=240 distinct=20 selects=${reads.count} samples_us=$samples');
    expect(reads.count, 1);
  });

  test('large playlist queries preserve duplicates and skip missing, non-audio and other user rows', () async {
    await prepareSync([]);
    final ids = List.generate(1200, (i) => 'clip-$i');
    final list = await playlist('mix', [...ids, ids.first, ids.last]);
    await saveSongs([ids.first, ids.last]);
    await database.insertMultipleEntries([
      item.copyWith(id: ids[1]),
      item.copyWith(id: ids[2], userId: 'other', path: path.join(directory.path, ids.first)),
    ]);
    reads.count = 0;
    final rows = await notifier.getChildrenForItem(list);
    expect(rows.map((row) => row.id), [ids.first, ids.last, ids.first, ids.last]);
    expect(reads.count, 2);
  });

  test('follow-up playlist reads cannot cross an account or server change', () async {
    await prepareSync([]);
    final list = await playlist('queue', ['clip-1']);
    await saveSongs(['clip-1']);
    final pending = notifier.getNestedChildren(list);
    setServer('https://different.example.invalid');
    expect(await pending, isEmpty);
    expect(await notifier.getChildrenForItem(list.copyWith(userId: 'other')), isEmpty);
    expect(await notifier.getNestedChildren(list.copyWith(userId: 'other')), isEmpty);
  });

  test('offline playlists keep overlay order, repeated songs and ordinary album membership', () async {
    await prepareSync([]);
    SyncedItem row(String id, [String? parent]) =>
        SyncedItem(id: id, userId: 'user', parentId: parent, path: path.join(directory.path, id));
    final playlist = row('playlist').copyWith(
      itemModel: PlaylistModel.fromBaseDto(const BaseItemDto(id: 'playlist', type: BaseItemKind.playlist), null),
    );
    final album = row('album');
    await playlist.directory.create();
    await playlist.overlayFile.writeAsString(jsonEncode({
      'playlistChildIds': ['b', 'a', 'b', 'missing'],
    }));
    final songs = [row('a', 'album'), row('b', 'album')];
    for (final song in songs) {
      await song.directory.create();
      await song.dataFile.writeAsString(jsonEncode({'Id': song.id, 'Name': song.id, 'Type': 'Audio'}));
    }
    await database.insertMultipleEntries([album, ...songs, row('ignore', 'playlist')]);
    final result = await notifier.getOfflineLibrary([playlist, album]);
    expect(result.map((e) => e.id), ['b', 'a', 'b', 'a', 'b', 'playlist', 'album']);
  });

  test('a closed provider cannot publish the result of an in-flight database read', () async {
    await prepareSync([]);
    await database.insertItem(item.copyWith(parentId: 'root'));
    final pending = database.descendantsByRoot(['root']);
    container.dispose();
    expect(ref.mounted, isFalse);
    expect(await pending, isEmpty);
  });

  test('bulk lookup handles more parents than a legacy SQLite parameter list', () async {
    await prepareSync([]);
    final roots = [for (var i = 0; i < 1200; i++) SyncedItem(id: 'p$i', userId: 'user')];
    await database.insertMultipleEntries([
      ...roots,
      SyncedItem(id: 'first', userId: 'user', parentId: 'p0'),
      SyncedItem(id: 'last', userId: 'user', parentId: 'p1199'),
      SyncedItem(id: 'hidden', userId: 'other', parentId: 'p1'),
    ]);
    final result = await notifier.getOfflineLibrary(roots);
    expect(result.map((e) => e.id), ['first', 'last', ...roots.map((r) => r.id)]);
  });

  test('a metadata read cannot migrate to another account and back while SQLite is busy', () async {
    await prepareSync([]);
    const dto = BaseItemDto(id: 'pending', name: 'Pending', type: BaseItemKind.audio);
    final original = container.read(userProvider)!;
    final check = expectLater(notifier.createSyncItem(dto), throwsStateError);
    setAccount(original.copyWith(id: 'other'));
    setAccount(original);
    await check;
    expect(await Directory(path.join(directory.path, 'pending')).exists(), isFalse);
  });

  test('metadata never creates an item under a stale parent or outside the account', () async {
    await prepareSync([]);
    const dto = BaseItemDto(id: 'child', name: 'Child', type: BaseItemKind.audio);
    for (final (owner, folder) in [('other', directory.path), ('user', sandbox.path)]) {
      final stale = item.copyWith(userId: owner, path: path.join(folder, item.id));
      await expectLater(notifier.createSyncItem(dto, parent: stale), throwsStateError);
      expect(await stale.directory.exists(), isFalse);
    }
    await expectLater(notifier.createSyncItem(dto.copyWith(id: 'child/nested')), throwsStateError);
    expect(await Directory(path.join(directory.path, 'child')).exists(), isFalse);
  });

  test('refresh never replaces a download with a different title returned for the requested ID', () async {
    await prepareSync([]);
    const original = BaseItemDto(id: 'track', name: 'Track', type: BaseItemKind.audio);
    final row = await notifier.createSyncItem(original);
    await database.insertItem(row);
    final before = await row.dataFile.readAsString();
    service.details['track'] = original.copyWith(id: 'different', name: 'Wrong title');
    await notifier.refreshSyncItem(row);
    expect(await row.dataFile.readAsString(), before);
    expect(await notifier.getSyncedItem('different'), isNull);
  });

  test('a damaged offline title or overlay cannot hide other downloads', () async {
    await prepareSync([]);
    for (final text in ['', '{', 'null', '{"mediaSources":42}', '{"container":false}']) {
      await item.overlayFile.writeAsString(text);
      expect(item.createItemModel(ref)?.id, 'movie');
      expect(item.data?.id, 'movie');
      expect(item.isTranscoded, isFalse);
    }
    await item.overlayFile.delete();
    for (final text in ['{', '[]', '{"Id":"unrelated","Type":"Audio"}']) {
      await item.dataFile.writeAsString(text);
      expect(item.data, isNull);
      expect(item.createItemModel(ref), isNull);
    }
  });

  test('metadata preparation publishes no partial root before the caller commits', () async {
    await prepareSync([]);
    await container.read(clientSettingsProvider.notifier).setSyncPath(directory.path);
    const dto = BaseItemDto(id: 'track', name: 'Track', type: BaseItemKind.audio, path: '/library/track.flac');
    final prepared = await notifier.createSyncItem(dto);
    expect(await prepared.dataFile.exists(), isTrue);
    expect(await notifier.getSyncedItem('track'), isNull);
    await database.insertItem(prepared.copyWith(fileSize: null, videoFileName: null));
    final retried = await notifier.createSyncItem(dto);
    await database.insertItem(retried);
    final committed = await notifier.getSyncedItem('track');
    expect(committed?.syncing, isFalse);
    expect(committed?.videoFileName, 'track.flac');
  });

  test('metadata recovery on reopen clears abandoned flags and preserves the download', () async {
    await database.close();
    final file = File(path.join(directory.path, 'old.sqlite'));
    database = AppDatabase(ref, NativeDatabase(file));
    final saved = item.copyWith(syncing: true, unSyncedData: true, fileSize: 3);
    await saved.videoFile.writeAsBytes([1, 2, 3]);
    await database.insertItem(saved);
    await database.close();
    database = AppDatabase(ref, NativeDatabase(file));
    final row = await database.select(database.databaseItems).getSingle();
    expect(row.syncing, isFalse);
    expect(row.unSyncedData, isTrue);
    expect(row.fileSize, 3);
    expect(row.path, saved.path);
    expect(row.videoFileName, saved.videoFileName);
    expect(await saved.videoFile.readAsBytes(), [1, 2, 3]);
  });

  test('metadata for child rows is not decoded when refreshing the downloads root list', () async {
    await prepareSync([]);
    final child = item.copyWith(id: 'child', parentId: item.id, path: path.join(directory.path, 'child'));
    await child.directory.create();
    await child.dataFile.writeAsString('{');
    await database.insertMultipleEntries([item, child]);
    await notifier.refresh();
  });

  test('watching one download skips unrelated episode writes and reports its own changes', () async {
    await prepareSync([]);
    await database.insertItem(item);
    final events = <String?>[];
    final first = Completer<void>();
    final edited = Completer<void>();
    final removed = Completer<void>();
    final subscription = notifier.watchItem(item.id).listen((row) {
      final label = row == null ? null : row.sortName ?? 'initial';
      events.add(label);
      if (!first.isCompleted) first.complete();
      if (label == 'updated' && !edited.isCompleted) edited.complete();
      if (row == null && !removed.isCompleted) removed.complete();
    });
    try {
      await first.future;
      await database.insertItem(item.copyWith(id: 'unrelated', parentId: 'season'));
      await database.getItem('unrelated').watchSingle().first;
      await database.insertItem(item.copyWith(sortName: 'updated'));
      await edited.future;
      await database.deleteAllItems([item]);
      await removed.future;
      expect(events, ['initial', 'updated', null]);
    } finally {
      await subscription.cancel();
    }
  });

  test('download details and playback siblings use season and episode numbers from saved metadata', () async {
    await prepareSync([]);
    for (final (id, parent, season, episode, title) in [
      ('s10', 'show', 10, null, 'A'),
      ('s2', 'show', 2, null, 'B'),
      ('s0', 'show', 0, null, 'Z'),
      ('e20', 's2', 2, 20, 'A'),
      ('e1', 's2', 2, 1, 'Z'),
      ('e10', 's2', 2, 10, 'B'),
      ('e2b', 's2', 2, 2, 'C'),
      ('e2a', 's2', 2, 2, 'C'),
      ('special', 's0', 0, 1, 'Z'),
      ('later', 's10', 10, 1, 'A'),
    ]) {
      final saved = SyncedItem(
        id: id,
        parentId: parent,
        userId: 'user',
        path: path.join(directory.path, id),
        sortName: title,
      );
      await saved.directory.create();
      final metadata = BaseItemDto(
        id: id,
        name: title,
        type: episode == null ? BaseItemKind.season : BaseItemKind.episode,
        indexNumber: episode ?? season,
        parentIndexNumber: episode == null ? null : season,
      );
      await saved.dataFile.writeAsString(jsonEncode(metadata.toJson()));
      await database.insertItem(saved);
    }
    final series = SyncedItem(id: 'show', userId: 'user');
    final seasons = await notifier.getChildrenForItem(series);
    expect(seasons.map((entry) => entry.id), ['s0', 's2', 's10']);
    const episodeIds = ['e1', 'e2a', 'e2b', 'e10', 'e20'];
    final season = seasons[1];
    final episodes = await notifier.getNestedChildren(season);
    expect(episodes.map((entry) => entry.id), episodeIds);
    expect((await notifier.getSiblings(episodes.last)).map((entry) => entry.id), episodeIds);
    expect(
      (await notifier.getNestedChildren(series)).map((entry) => entry.id),
      ['s0', 's2', 's10', 'special', ...episodeIds, 'later'],
    );
  });

  test('a circular cached parent link cannot include the root in its descendants', () async {
    await prepareSync([]);
    final series = SyncedItem(id: 'show', parentId: 'season', userId: 'user');
    final season = SyncedItem(id: 'season', parentId: 'show', userId: 'user');
    await database.insertMultipleEntries([series, season]);
    final children = await notifier.getNestedChildren(series).timeout(const Duration(seconds: 2));
    expect(children.map((entry) => entry.id), ['season']);
  });

  Future<_Downloader> prepareSmart(_SeasonApi api, {bool crossSeason = false}) async {
    final downloader = await prepareSync([], api: api);
    await container.read(clientSettingsProvider.notifier).setSyncPath(directory.path);
    final account = container.read(userProvider)!;
    setAccount(account.copyWith(
      credentials: account.credentials.copyWith(serverId: 'server'),
      incognitoMode: false,
      policy: const UserPolicy(authenticationProviderId: 'fixture', passwordResetProviderId: 'fixture',
          enableContentDownloading: true, enableMediaPlayback: true),
    ));
    for (final dto in [
      const BaseItemDto(id: 'show', name: 'Series', type: BaseItemKind.series, serverId:'server'),
      const BaseItemDto(id: 'season', name: 'Season', type: BaseItemKind.season, parentId: 'show',
          seriesId:'show', serverId:'server', indexNumber: 1),
      if (crossSeason)
        const BaseItemDto(id: 's2', name: 'Season 2', type: BaseItemKind.season, parentId: 'show',
            seriesId: 'show', serverId: 'server', indexNumber: 2),
      for (final n in [1, 2, 3, if (!crossSeason) 4])
        BaseItemDto(id: 'ep$n', name: 'Episode $n', type: BaseItemKind.episode, seasonId: 'season',
            seriesId:'show', serverId:'server', parentId: 'season', parentIndexNumber: 1, indexNumber: n, path: '/library/$n.mkv'),
      if (crossSeason)
        const BaseItemDto(id: 'ep4', name: 'Episode 4', type: BaseItemKind.episode, seasonId: 's2',
            seriesId: 'show', serverId: 'server', parentId: 's2', parentIndexNumber: 2, indexNumber: 1, path: '/library/4.mkv'),
    ]) {
      api.details[dto.id!] = dto;
    }
    api.catalog = api.details.values.where((dto) => dto.type == BaseItemKind.episode).toList();
    return downloader;
  }

  for (final crossSeason in [false, true]) {
    test('smart plans request each parent once and every episode separately (cross-season: $crossSeason)', () async {
      final api = _SeasonApi();
      final downloader = await prepareSmart(api, crossSeason: crossSeason);
      await container.read(smartDownloadProvider.notifier).configure(enabled: true, ahead: 3);
      await notifier.episodeWatched(EpisodeModel.fromBaseDto(api.details['ep1']!, null));
      expect(api.requestedDetails, ['show', 'season', 'ep2', 'ep3', if (crossSeason) 's2', 'ep4']);
      expect(downloader.enqueuedIds, ['ep2', 'ep3', 'ep4']);
    });
  }

  test('a fresh episode denial stops the plan even with cached parents', () async {
    final api = _SeasonApi();
    final downloader = await prepareSmart(api);
    api.details['ep3'] = api.details['ep3']!.copyWith(canDownload: false);
    await container.read(smartDownloadProvider.notifier).configure(enabled: true, ahead: 3);
    await notifier.episodeWatched(EpisodeModel.fromBaseDto(api.details['ep1']!, null));
    expect(api.requestedDetails, ['show', 'season', 'ep2', 'ep3']);
    expect(downloader.enqueuedIds, ['ep2']);
  });

  test('smart download queues only the next episode and leaves existing copies untouched', () async {
    final api = _SeasonApi();
    final downloader = await prepareSmart(api);
    final episode = EpisodeModel.fromBaseDto(api.details['ep1']!, null);
    await notifier.episodeWatched(episode);
    expect(downloader.enqueuedIds, isEmpty);
    final store = container.read(smartDownloadProvider.notifier);
    await store.configure(enabled: true, cleanup: true);
    final network = container.read(connectivityStatusProvider.notifier) as _FixtureConnectivity;
    network.disconnect();
    await notifier.episodeWatched(episode);
    expect(downloader.enqueuedIds, isEmpty);
    expect(store.waiting, {'show': 'ep1'});
    network.reconnect();
    for (var i = 0; i < 500 && store.waiting.isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(store.waiting, isEmpty);
    expect(downloader.enqueuedIds, ['ep2']);
    final next = (await notifier.getSyncedItem('ep2'))!;
    final task = downloader.downloadTask!;
    expect(task.metaData, endsWith('.smart'));
    expect(store.predecessor('ep2',task.metaData),'ep1');
    await next.videoFile.writeAsBytes([1,2,3]);
    await notifier.smartDownloadCompleted(task);
    expect(store.predecessor('ep2',task.metaData),isNull);
    api.requestedDetails.clear();
    await notifier.episodeWatched(episode);
    expect(api.requestedDetails, ['show', 'season', 'ep2']);
    expect(downloader.enqueuedIds,['ep2']);
    expect(await next.videoFile.readAsBytes(),[1,2,3]);
  });

  test('a delayed series import cannot follow the same account back to another login', () async {
    final api = _CatalogApi()..hold = 'show';
    await prepareSync([], api: api);
    const show = BaseItemDto(id: 'show', name: 'Series', type: BaseItemKind.series);
    api.details['show'] = show;
    final original = container.read(userProvider)!;
    final request = notifier.syncSeries(SeriesModel.fromBaseDto(show, null));
    setAccount(original.copyWith(id: 'other'));
    setAccount(original);
    api.gate.complete();
    expect(await request, isNull);
    expect(await notifier.getSyncedItem('show'), isNull);
    expect(await Directory(path.join(directory.path, 'show')).exists(), isFalse);
    expect(api.reads, isEmpty);
  });

  for (final incomplete in [false, true]) {
    test('series catalogue uses one complete response and keeps every season (partial: $incomplete)', () async {
      final api = _CatalogApi()..incomplete = incomplete;
      await prepareSync([], api: api);
      const show = BaseItemDto(id: 'show', name: 'Series', type: BaseItemKind.series);
      api.details['show'] = show;
      for (var i = 0; i < 12; i++) {
        api.seasons.add(BaseItemDto(id: 's$i', type: BaseItemKind.season, parentId: 'show', indexNumber: i));
        api.episodes.add(
          BaseItemDto(
            id: 'ep$i',
            type: BaseItemKind.episode,
            seasonId: 's$i',
            seriesId: 'show',
            parentIndexNumber: i,
            indexNumber: 1,
          ),
        );
      }
      final row = await notifier.syncSeries(SeriesModel.fromBaseDto(show, null));
      expect(row?.id, 'show');
      for (var i = 0; i < 12; i++) {
        final episode = await notifier.getSyncedItem('ep$i');
        expect(episode?.parentId, 's$i');
        expect(episode?.data?.seriesId, 'show');
      }
      expect(api.reads, incomplete ? [null, for (var i = 0; i < 12; i++) 's$i'] : [null]);
    });
  }

  for (final artist in [true, false]) {
    test('album tracks are prepared once in bounded parallel reads (artist: $artist)', () async {
      final api = _CatalogApi();
      await prepareSync([], api: api);
      const band = BaseItemDto(id: 'band', name: 'Band', type: BaseItemKind.musicartist);
      const album = BaseItemDto(id: 'record', name: 'Album', parentId: 'band', type: BaseItemKind.musicalbum);
      api.details.addAll({'band': band, 'record': album});
      api.children['band'] = [AlbumModel.fromBaseDto(album, null), AlbumModel.fromBaseDto(album, null)];
      final songs = <AudioModel>[];
      for (var i = 0; i < 12; i++) {
        final dto = BaseItemDto(id: 'song$i', albumId: 'record', type: BaseItemKind.audio, path: '/a/$i.flac');
        api.details[dto.id!] = dto;
        songs.add(AudioModel.fromBaseDto(dto, null));
      }
      api.children['record'] = [...songs, ...songs.reversed];
      final row = artist
          ? await notifier.syncArtist(ArtistModel.fromBaseDto(band, null), skipDownload: true)
          : await notifier.syncAlbum(AlbumModel.fromBaseDto(album, null), skipDownload: true);
      expect(row?.id, artist ? 'band' : 'record');
      expect((await notifier.getSyncedItem('record'))?.parentId, 'band');
      for (final song in songs) {
        expect((await notifier.getSyncedItem(song.id))?.parentId, 'record');
      }
      expect(api.requestedDetails, unorderedEquals(api.details.keys));
      expect(api.listReads, [if (artist) 'band', 'record']);
      expect(api.peak, inInclusiveRange(2, 4));
    });
  }

  test('a playlist downloads each title once and retains repeats with one artist and album lookup', () async {
    final api = _CatalogApi();
    await prepareSync([], api: api);
    const list = BaseItemDto(id: 'mix', type: BaseItemKind.playlist);
    const album = BaseItemDto(id: 'album', parentId: 'band', type: BaseItemKind.musicalbum);
    const band = BaseItemDto(id: 'band', type: BaseItemKind.musicartist);
    const one = BaseItemDto(id: 'one', albumId: 'album', type: BaseItemKind.audio, path: '/a/1.flac');
    const two = BaseItemDto(id: 'two', albumId: 'album', type: BaseItemKind.audio, path: '/a/2.flac');
    api.details.addAll({
      for (final data in [list, album, band, one, two]) data.id!: data,
    });
    api.children['mix'] = [
      for (final data in [two, one, two]) AudioModel.fromBaseDto(data, null),
    ];
    final calls = <String>[];
    final probe = _MediaProbe(ref, sandbox, database, (id) async {
      calls.add(id);
      return true;
    });
    addTearDown(probe.dispose);
    final mix = await probe.syncPlaylist(PlaylistModel.fromBaseDto(list, null));
    expect(await mix!.getPlaylistChildIdsAsync(), ['two', 'one', 'two']);
    expect(calls, ['two', 'one']);
    expect(api.requestedDetails, unorderedEquals(api.details.keys));
  });

  test('bulk music downloads report a prepared album without waiting for every transfer', () async {
    final api = _CatalogApi();
    await prepareSync([], api: api);
    const album = BaseItemDto(id: 'album', type: BaseItemKind.musicalbum);
    api.details['album'] = album;
    api.children['album'] = List.generate(7, (index) {
      final dto = BaseItemDto(id: 'piece$index', albumId: 'album', type: BaseItemKind.audio, path: '/a/$index.flac');
      api.details[dto.id!] = dto;
      return AudioModel.fromBaseDto(dto, null);
    });
    final first = Completer<void>();
    final all = Completer<void>();
    final gate = Completer<void>();
    final sent = <String>[];
    final probe = _MediaProbe(ref, sandbox, database, (id) async {
      sent.add(id);
      if (!first.isCompleted) first.complete();
      await gate.future;
      if (id == 'piece2') throw const SocketException('unavailable');
      if (id == 'piece6') all.complete();
      return true;
    });
    addTearDown(probe.dispose);
    final task = probe.syncAlbum(AlbumModel.fromBaseDto(album, null));
    try {
      await first.future.timeout(const Duration(seconds: 2));
      final album = await task.timeout(const Duration(seconds: 1));
      expect(album?.id, 'album');
      expect(sent.length, inInclusiveRange(1, 3));
    } finally {
      gate.complete();
    }
    await all.future.timeout(const Duration(seconds: 2));
    expect(sent, [for (var i = 0; i < 7; i++) 'piece$i']);
  });

  test('a season waits for episode one to enqueue before a faster second episode', () async {
    final api = _SeasonApi();
    final downloader = await prepareSync([], api: api);
    const show = BaseItemDto(id: 'show', name: 'Series', type: BaseItemKind.series);
    const season = BaseItemDto(id: 'season', name: 'Season', type: BaseItemKind.season, parentId: 'show', indexNumber: 1);
    for (final dto in [
      show, season,
      for (final n in [2, 1])
        BaseItemDto(id: 'ep$n', name: 'Episode $n', type: BaseItemKind.episode, seasonId: 'season',
            parentId: 'season', parentIndexNumber: 1, indexNumber: n, path: '/library/$n.mkv'),
    ]) {
      api.details[dto.id!] = dto;
      final saved = SyncedItem(id: dto.id!, parentId: dto.parentId, userId: 'user', path: path.join(directory.path, dto.id));
      await saved.directory.create();
      await saved.dataFile.writeAsString(jsonEncode(dto.toJson()));
      await database.insertItem(saved);
    }
    final pending = notifier.syncSeries(SeriesModel.fromBaseDto(show, null), season: SeasonModel.fromBaseDto(season, null));
    try {
      await api.firstRequest.future.timeout(const Duration(seconds: 2));
      expect(downloader.enqueuedIds, isEmpty);
    } finally {
      api.allowFirst.complete();
      await pending;
    }
    expect(downloader.enqueuedIds, ['ep1', 'ep2']);
  });

  test('a download batch continues after a failure and stops at an account change', () async {
    await prepareSync([]);
    final account = container.read(userProvider)!;
    final calls = <String>[];
    final failure = StateError('first row');
    final probe = _QueueProbe(ref, directory, database, (row) async {
      calls.add(row.id);
      if (row.id == 'first') throw failure;
      if (row.id == 'second') {
        setAccount(account.copyWith(id: 'other-user'));
        setAccount(account);
      }
    });
    try {
      final batch = [for (final id in ['first', 'second', 'third']) item.copyWith(id: id)];
      await expectLater(probe.queueDownloads(batch), throwsA(same(failure)));
      expect(calls, ['first', 'second']);
    } finally {
      probe.dispose();
    }
  });

  for (final accepted in [true, false]) {
    test('photo downloads keep credentials in headers and report enqueue acceptance ($accepted)', () async {
      final downloader = await prepareSync([]);
      downloader.acceptEnqueue = accepted;
      final photo = item.copyWith(id: 'photo', videoFileName: 'photo.jpg');
      expect(await notifier.syncPhotoFile(photo), accepted);
      final task = downloader.downloadTask!;
      expect(task.taskId, photo.id);
      expect(task.filename, 'photo.jpg');
      expect(task.url, 'https://fixture.invalid/Items/photo/Download');
      expect(task.headers['authorization'], contains('Token="synthetic"'));
      expect(container.read(downloadTasksProvider(photo.id)).status, accepted ? TaskStatus.enqueued : TaskStatus.failed);
      expect(container.read(activeDownloadTasksProvider), [if (accepted) task]);
    });
  }

  for (final photo in [false, true]) {
    test('queued ${photo ? 'photo' : 'video'} keeps its first attempt until cancel or failure', () async {
      final downloader = await prepareSync([], api: _Api(pendingManifest: Future.value(null)));
      final row = photo ? item.copyWith(id: 'photo', videoFileName: 'photo.jpg') : item;
      Future<bool?> start() => photo ? notifier.syncPhotoFile(row) : notifier.syncFile(row, false);
      final updates = container.read(backgroundDownloaderProvider.notifier);

      expect(await Future.wait([start(), start()]), [true, true]);
      expect(await start(), isTrue);
      expect(downloader.enqueuedIds, [row.id]);
      expect(downloader.canceledIds, isEmpty);
      final queued = downloader.downloadTask!;
      await notifier.cancelSyncTasks([queued]);
      updates.updateTask(TaskStatusUpdate(queued, TaskStatus.canceled));
      expect(downloader.canceledIds, [row.id]);
      expect(container.read(activeDownloadTasksProvider), isEmpty);

      expect(await start(), isTrue);
      updates.updateTask(TaskStatusUpdate(downloader.downloadTask!, TaskStatus.failed));
      expect(await start(), isTrue);
      expect(downloader.enqueuedIds, [row.id, row.id, row.id]);
      expect(downloader.canceledIds, [row.id]);
      expect(container.read(downloadTasksProvider(row.id)).status, TaskStatus.enqueued);
    });
  }

  test('simultaneous requests for one native ID cannot write two destinations', () async {
    final downloader = await prepareSync([]);
    final photo = item.copyWith(id: 'photo', videoFileName: 'photo.jpg');
    final other = photo.copyWith(path: path.join(directory.path, 'elsewhere'));
    expect(await Future.wait([notifier.syncPhotoFile(photo), notifier.syncPhotoFile(other)]), [true, false]);
    expect(downloader.enqueuedIds, [photo.id]);
    expect(downloader.canceledIds, isEmpty);
  });

  for (final mismatch in ['none', 'server', 'directory', 'account']) {
    test('an active legacy native task is only reused for its owner and destination ($mismatch)', () async {
      final downloader = await prepareSync([]);
      final photo = item.copyWith(id: 'photo', videoFileName: 'photo.jpg');
      final existing = DownloadTask(
        taskId: photo.id,
        url: mismatch == 'server' ? 'https://different.invalid/Items/photo/Download' :
            'https://fixture.invalid/Items/photo/Download',
        metaData: 'legacy-attempt',
        directory: mismatch == 'directory' ? path.join(directory.path, 'other') : directory.path,
        filename: 'photo.jpg',
        baseDirectory: BaseDirectory.root,
        headers: {
          'authorization': 'MediaBrowser Token="${mismatch == 'account' ? 'different-fixture' : 'synthetic'}", '
              'Client="JMS", Version="older-release"',
        },
      );
      downloader.nativeTask = existing;
      expect(await notifier.syncPhotoFile(photo), mismatch == 'none');
      expect(downloader.enqueuedIds, isEmpty);
      expect(downloader.canceledIds, isEmpty);
      if (mismatch == 'none') {
        final recovered = container.read(downloadTasksProvider(photo.id));
        expect(recovered.status, TaskStatus.enqueued);
        expect(recovered.task, same(existing));
      }
    });
  }

  test('a restored scoped task survives token renewal but is isolated from a different user', () async {
    final downloader = await prepareSync([]);
    final photo = item.copyWith(id: 'photo', videoFileName: 'photo.jpg');
    expect(await notifier.syncPhotoFile(photo), isTrue);
    downloader.nativeTask = downloader.downloadTask;
    final firstAccount = container.read(userProvider)!;
    setAccount(firstAccount.copyWith(credentials: firstAccount.credentials.copyWith(token: 'renewed')));
    expect(await notifier.syncPhotoFile(photo), isTrue);
    setAccount(firstAccount.copyWith(id: 'different'));
    expect(await notifier.syncPhotoFile(photo.copyWith(userId: 'different')), isFalse);
    expect(downloader.canceledIds, isEmpty);
    expect(downloader.enqueuedIds, [photo.id]);
  });

  test('a failed native lookup leaves the download available for retry', () async {
    final downloader = await prepareSync([]);
    final photo = item.copyWith(id: 'photo', videoFileName: 'photo.jpg');
    downloader.failTaskLookup = true;
    expect(await notifier.syncPhotoFile(photo), isFalse);
    expect(downloader.enqueuedIds, isEmpty);
    downloader.failTaskLookup = false;
    expect(await notifier.syncPhotoFile(photo), isTrue);
    expect(downloader.enqueuedIds, [photo.id]);
  });

  test('the first native callback after restart restores a legacy download and its progress', () async {
    final downloader = await prepareSync([]);
    final task = DownloadTask(taskId: item.id, metaData: 'old-attempt',
      url: 'https://fixture.invalid/Videos/movie/stream', filename: 'movie.mkv',
      baseDirectory: BaseDirectory.root, directory: item.directory.path,
      headers: container.read(userProvider)!.credentials.header(ref));
    final updates = container.read(backgroundDownloaderProvider.notifier);
    updates.updateTask(TaskStatusUpdate(task, TaskStatus.paused));
    expect(container.read(downloadTasksProvider(item.id)).task, same(task));
    expect(await notifier.syncFile(item, false), isTrue);
    expect(downloader.enqueuedIds, isEmpty);
    updates.updateTask(TaskStatusUpdate(task, TaskStatus.running));
    updates.updateTask(TaskProgressUpdate(task, .5));
    expect(container.read(downloadTasksProvider(item.id)).progress, .5);
  });

  test('the main file enters the queue before an optional thumbnail failure', () async {
    final events = <String>[];
    final downloader = await prepareSync(events);
    final thumbnailStarted = Completer<void>();
    final result = await http.runWithClient(
      () => notifier.syncFile(item, false).then<Object?>((value) => value, onError: (Object error) => error),
      () => MockClient((request) async {
        events.add('thumbnail');
        thumbnailStarted.complete();
        throw http.ClientException('synthetic thumbnail failure', request.url);
      }),
    );

    await thumbnailStarted.future.timeout(const Duration(seconds: 2));
    expect(events, ['media', 'thumbnail']);
    expect(result, isTrue);
    await notifier.cancelSyncTasks([downloader.downloadTask!]);
    expect(await item.trickPlayDirectory.list().toList(), isEmpty);
  });

  test('cancel does not wait for a thumbnail response or publish its late bytes', () async {
    final downloader = await prepareSync([]);
    final thumbnailStarted = Completer<void>();
    final thumbnail = Completer<http.Response>();
    final clientClosed = Completer<void>();
    final result = await http.runWithClient(
      () => notifier.syncFile(item, false),
      () => _ClosingMockClient((request) {
        thumbnailStarted.complete();
        return Future.any([
          thumbnail.future,
          clientClosed.future.then<http.Response>((_) => throw http.ClientException('closed', request.url)),
        ]);
      }, clientClosed),
    );

    expect(result, isTrue);
    await thumbnailStarted.future.timeout(const Duration(seconds: 2));
    await notifier.cancelSyncTasks([downloader.downloadTask!]).timeout(const Duration(seconds: 1));
    expect(clientClosed.isCompleted, isTrue);
    thumbnail.complete(http.Response('late', 200));
    expect(await item.trickPlayDirectory.list().toList(), isEmpty);
  });

  test('refreshing a series preserves each download and its pending playback position', () async {
    await prepareSync([]);
    await container.read(clientSettingsProvider.notifier).setSyncPath(directory.path);
    const show = BaseItemDto(id: 'show', name: 'Series', type: BaseItemKind.series);
    const episode = BaseItemDto(id: 'ep', name: 'Episode', type: BaseItemKind.episode, seriesId: 'show',
        parentIndexNumber: 1, indexNumber: 2, sortName: 'New title');
    service.details.addAll({'show': show, 'ep': episode});
    await http.runWithClient(() async {
      final parent = (await notifier.createSyncItem(show)).copyWith(
        userData: UserData(playbackPositionTicks: 900, lastPlayed: DateTime.utc(2026, 11, 27)),
      );
      final child = (await notifier.createSyncItem(episode, parent: parent)).copyWith(
        userData: UserData(playbackPositionTicks: 250, lastPlayed: DateTime.utc(2026, 11, 26)),
        unSyncedData: true, subtitles: [_subtitle(2)], videoFileName: 'local.mkv',
      );
      await database.insertMultipleEntries([parent, child]);
      await notifier.refreshSyncItem(parent);
      final saved = (await notifier.getSyncedItem('ep'))!;
      expect(saved.userData?.playbackPositionTicks, 250);
      expect(saved.subtitles.single.index, 2);
      expect(saved.videoFileName, 'local.mkv');
      expect(saved.unSyncedData, isTrue);
      expect(service.requestedDetails, ['show', 'ep']);
      (container.read(connectivityStatusProvider.notifier) as _FixtureConnectivity).disconnect();
      service.requestedDetails.clear();
      await notifier.refreshSyncItem(parent);
      expect(service.requestedDetails, isEmpty);
    }, () => MockClient((_) async => http.Response('', 404)));
  });

  test('late metadata never undoes a newer download, pending progress or deletion', () async {
    await prepareSync([]);
    final original = item.copyWith(userData: const UserData(playbackPositionTicks: 10));
    final downloaded = original.copyWith(
      videoFileName: 'encoded.mkv', subtitles: [_subtitle(5)], unSyncedData: true,
      userData: const UserData(playbackPositionTicks: 100),
    );
    await database.insertItem(downloaded);
    final metadata = original.copyWith(sortName: 'Updated title', userData: const UserData(playbackPositionTicks: 20));
    await database.refreshMetadata(original, metadata);
    final saved = (await notifier.getSyncedItem(item.id))!;
    expect(saved.sortName, 'Updated title');
    expect(saved.videoFileName, 'encoded.mkv');
    expect(saved.subtitles.single.index, 5);
    expect(saved.userData?.playbackPositionTicks, 100);
    await database.deleteAllItems([saved]);
    await database.refreshMetadata(original, metadata);
    expect(await notifier.getSyncedItem(item.id), isNull);
  });

  test('unrelated metadata updates preserve a committed preview', () async {
    await prepareSync([]);
    await database.insertItem(item);
    final preview = (await _Api().getTrickPlay(item: null, ref: ref))!.body!;
    expect(await database.saveTrickPlay(item, preview), 1);

    await database.insertItem(item.copyWith(sortName: 'Changed'));
    await database.insertMultipleEntries([item.copyWith(sortName: 'Changed again')]);

    final saved = (await notifier.getSyncedItem(item.id))!;
    expect(saved.sortName, 'Changed again');
    expect(saved.fTrickPlayModel?.toJson(), preview.toJson());
    expect(await database.saveTrickPlay(item, preview), 0);
  });

  test('deletion remains scoped to the captured account and path', () async {
    await prepareSync([]);
    final second = item.copyWith(userId: 'other-user');
    await database.insertMultipleEntries([item, second]);
    final current = container.read(userProvider)!;
    setAccount(current.copyWith(id: second.userId));

    await database.deleteAllItems([item.copyWith(path: '${directory.path}-old')]);
    setAccount(current);
    expect(await notifier.getSyncedItem(item.id), isNotNull);
    setAccount(current.copyWith(id: second.userId));

    await database.deleteAllItems([item]);
    expect((await notifier.getSyncedItem(second.id))?.userId, second.userId);
    setAccount(current);
    expect(await notifier.getSyncedItem(item.id), isNull);
  });

  test('changing server with the same user ID discards a held preview manifest', () async {
    final manifestRequested = Completer<void>();
    final manifest = Completer<Response<TrickPlayModel>?>();
    final api = _Api(manifestRequested: manifestRequested, pendingManifest: manifest.future);
    await prepareSync([], api: api);
    var tiles = 0;

    final result = await http.runWithClient(
      () => notifier.syncFile(item, false),
      () => MockClient((request) async {
        tiles++;
        return http.Response('wrong account', 200);
      }),
    );
    expect(result, isTrue);
    await manifestRequested.future.timeout(const Duration(seconds: 2));

    setServer('https://other-fixture.invalid');
    manifest.complete(await _Api().getTrickPlay(item: null, ref: ref));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(tiles, 0);
    expect(await item.trickPlayDirectory.exists(), isFalse);
    expect(await database.readTrickPlay(item), isNull);
  });

  test('a successful thumbnail repair replaces only the previous generated cache', () async {
    final downloader = await prepareSync([]);
    await database.insertItem(item);
    final root = await item.trickPlayDirectory.create();
    final old = await root.createTemp('tiles-');
    final unrelated = await root.createTemp('tiles-');
    final legacy = await File(path.join(root.path, 'tile_0.jpg')).writeAsString('legacy');
    final oldRelative = path.relative(path.join(old.path, 'tile_0.jpg'), from: directory.path);
    final model = (await _Api().getTrickPlay(item: null, ref: ref))!.body!;
    expect(await database.saveTrickPlay(item, model.copyWith(images: [oldRelative])), 1);
    final initial = await database.readTrickPlay(item);

    expect(
      await http.runWithClient(
        () => notifier.syncFile(item, false),
        () => MockClient((request) async => http.Response('new preview', 200)),
      ),
      isTrue,
    );
    await (() async {
      while (await database.readTrickPlay(item) == initial) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    })().timeout(const Duration(seconds: 2));
    await notifier.cancelSyncTasks([downloader.downloadTask!]);

    final saved = (await notifier.getSyncedItem(item.id))!;
    expect(await File(saved.trickPlayModel!.images.single).readAsString(), 'new preview');
    expect(await old.exists(), isFalse);
    expect(await unrelated.exists(), isTrue);
    expect(await legacy.readAsString(), 'legacy');
  });

  void activate(String id, String server) {
    final url = 'https://$server.fixture.invalid/jellyfin';
    setServer(url);
    setAccount(
      AccountModel(
        name: id,
        id: id,
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel(token: 'token-$server', url: url, serverId: server),
      ),
    );
  }

  Future<SyncedItem> pending(String id, String account, String server, int ticks) async {
    final itemFolder = await Directory(path.join(directory.path, '$server-$id')).create();
    final pending = SyncedItem(
      id: id,
      userId: account,
      path: itemFolder.path,
      sortName: id,
      unSyncedData: true,
      userData: UserData(playbackPositionTicks: ticks),
    );
    await pending.dataFile.writeAsString(
      jsonEncode(BaseItemDto(id: id, serverId: server, name: id, type: BaseItemKind.movie).toJson()),
    );
    await database.insertItem(pending);
    return pending;
  }

  test('held replay cannot cross account and the new account can sync before it completes', () async {
    await pending('first', 'account-a', 'server-a', 10);
    await pending('second', 'account-a', 'server-a', 20);
    await pending('first', 'account-b', 'server-b', 30);
    final called = <(String, String, int)>[];
    final oldStarted = Completer<void>();
    final oldResponse = Completer<http.Response>();
    await http.runWithClient(
      () async {
        activate('account-a', 'server-a');
        final old = notifier.updateSyncStates();
        await oldStarted.future.timeout(const Duration(seconds: 2));
        activate('account-b', 'server-b');
        await notifier.updateSyncStates();
        final callsBeforeOldResponse = called.toList();
        oldResponse.complete(http.Response('{}', 200));
        await old;

        expect(callsBeforeOldResponse, [
          ('server-a.fixture.invalid', 'account-a', 10),
          ('server-b.fixture.invalid', 'account-b', 30),
        ]);
        expect(called, callsBeforeOldResponse);
        expect((await notifier.getSyncedItem('first'))?.unSyncedData, isFalse);
        expect((await database.pendingUserData('account-a')).map((row) => row.id), ['first', 'second']);
      },
      () => MockClient((request) async {
        final ticks = (jsonDecode(request.body) as Map)['PlaybackPositionTicks'] as int;
        expect(request.headers['authorization'], contains('Token="token-${request.url.host.split('.').first}"'));
        expect(request.url.pathSegments.first, 'jellyfin');
        expect(request.followRedirects, isFalse);
        called.add((request.url.host, request.url.queryParameters['userId']!, ticks));
        if (called.length == 1) {
          oldStarted.complete();
          return oldResponse.future;
        }
        return http.Response('{}', 200);
      }),
    );
  });

  test('replay holds foreign and unverified server data and refuses redirects', () async {
    await pending('a-old-server-item', 'same-id', 'server-a', 10);
    await pending('b-unverified-item', 'same-id', '', 20);
    await pending('c-current-server-item', 'same-id', 'server-b', 30);
    final requested = <http.Request>[];
    await http.runWithClient(
      () {
        activate('same-id', 'server-b');
        return notifier.updateSyncStates();
      },
      () => MockClient((request) async {
        requested.add(request);
        return http.Response('', 307, headers: {'location': 'https://redirect.fixture.invalid/UserData'});
      }),
    );

    expect(requested.single.url.host, 'server-b.fixture.invalid');
    expect(requested.single.url.pathSegments, ['jellyfin', 'UserItems', 'c-current-server-item', 'UserData']);
    expect(requested.single.followRedirects, isFalse);
    expect(await notifier.getSyncedItem('a-old-server-item'), isNull);
    expect((await database.pendingUserData('same-id')).map((entry) => entry.id), [
      'a-old-server-item',
      'b-unverified-item',
      'c-current-server-item',
    ]);
    expect((await notifier.getSyncedItem('b-unverified-item'))?.unSyncedData, isTrue);
    expect((await notifier.getSyncedItem('c-current-server-item'))?.unSyncedData, isTrue);
  });

  test('acknowledging older offline data preserves a newer edit', () async {
    final original = await pending('movie', 'account-a', 'server-a', 10);
    final called = <int>[];
    final postStarted = Completer<void>();
    final firstResponse = Completer<http.Response>();
    await http.runWithClient(
      () async {
        activate('account-a', 'server-a');
        final replay = notifier.updateSyncStates();
        await postStarted.future.timeout(const Duration(seconds: 2));
        await database.insertItem(
          original.copyWith(userData: const UserData(playbackPositionTicks: 20), sortName: 'New metadata'),
        );
        firstResponse.complete(http.Response('{}', 200));
        await replay;

        final saved = (await notifier.getSyncedItem('movie'))!;
        expect(saved.userData?.playbackPositionTicks, 20);
        expect(saved.sortName, 'New metadata');
        expect(saved.unSyncedData, isTrue);
      },
      () => MockClient((request) async {
        called.add((jsonDecode(request.body) as Map)['PlaybackPositionTicks'] as int);
        if (called.length == 1) {
          postStarted.complete();
          return firstResponse.future;
        }
        return http.Response('{}', 503);
      }),
    );
  });

  test('startup preserves a download partial before downloader tasks are restored', () async {
    final previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FixturePaths(directory.path);
    addTearDown(() => PathProviderPlatform.instance = previous);
    final partial = await File(
      path.join(directory.path, 'com.bbflight.background_downloader-resume-partial'),
    ).writeAsString('resumable bytes');
    final task = DownloadTask(taskId: 'FIXTURE_PAUSED_DOWNLOAD', url: 'https://fixture.invalid/movie.mkv');
    final storage = LocalStorePersistentStorage();
    await storage.initialize();
    await storage.storeResumeData(ResumeData(task, partial.path, await partial.length(), 'FAKE_ETAG'));
    await storage.retrieveAllResumeData();
    final startup = SyncNotifier(ref, directory, database: database);
    addTearDown(startup.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final resume = (await storage.retrieveResumeData(task.taskId))!;
    expect(resume.tempFilepath, partial.path);
    expect(await File(resume.tempFilepath).length(), resume.requiredStartByte);
    expect(await File(resume.tempFilepath).readAsString(), 'resumable bytes');
  });
}

class _ClosingMockClient extends MockClient {
  _ClosingMockClient(super.fn, this.closed);
  final Completer<void> closed;

  @override
  void close() {
    closed.complete();
    super.close();
  }
}
