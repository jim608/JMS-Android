import 'dart:async';

import 'package:flutter/services.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as api;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/screens/syncing/sync_child_item.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/connectivity_provider.dart' as network;
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/syncing/sync_item_details.dart';
import 'package:jms/screens/syncing/sync_list_item.dart';
import 'package:jms/screens/syncing/widgets/sync_status_overlay.dart';
import 'package:jms/screens/syncing/widgets/synced_audio_item.dart';
import 'package:jms/screens/settings/widgets/offline_storage_tile.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/pull_to_refresh.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transparent_image/transparent_image.dart';

class _AlbumArt extends ImageData {
  _AlbumArt(String id) : super(key: id);
  @override
  final imageProvider = MemoryImage(kTransparentImage);
}

class _Viewer extends User {
  @override
  AccountModel build() => AccountModel(
    id: 'viewer',
    name: 'Demo',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(url: 'https://media.example.invalid'),
  );
}

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads() : super(SyncSettingsModel());

  int usageReads = 0;
  final cleared = <bool>[];
  @override
  String savePath = 'fixture';
  @override
  Future<int> get directorySize async {
    usageReads++;
    return 1024;
  }

  @override
  Future<bool> removeAllSyncedData({bool allAccounts = true}) async {
    cleared.add(allAccounts);
    return true;
  }

  final removed = <bool>[];
  @override
  Future<bool> removePlaylistSync(BuildContext context, SyncedItem item, {required bool removeLinkedItems}) async {
    removed.add(removeLinkedItems);
    return false;
  }

  final rows = StreamController<SyncedItem?>.broadcast();
  var refreshResult = Completer<SyncedItem>();
  var children = <SyncedItem>[];
  int reads = 0;
  final albums = <String, Completer<SyncedItem?>>{};

  @override
  Future<SyncedItem?> getSyncedItem(String? id) => albums.putIfAbsent(id!, Completer<SyncedItem?>.new).future;

  @override
  Stream<SyncedItem?> watchItem(String id) => rows.stream.where((item) => item?.id == id);

  @override
  Future<List<SyncedItem>> getChildrenForItem(SyncedItem item) async {
    reads++;
    return children;
  }

  @override
  Future<List<SyncedItem>> getNestedChildren(SyncedItem? item) async {
    reads++;
    return children;
  }

  @override
  Future<SyncedItem> refreshSyncItem(SyncedItem item) => refreshResult.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('an offline track uses its current parent album for missing artwork', (tester) async {
    final downloads = _Downloads();
    addTearDown(downloads.rows.close);
    final audio = AudioModel.fromBaseDto(const api.BaseItemDto(id: 'song', name: '海邊'), null);
    final row = SyncedItem(id: audio.id, userId: 'viewer', parentId: 'album-A', itemModel: audio);
    final selected = ValueNotifier(row);
    addTearDown(selected.dispose);
    SyncedItem album(String id) {
      final model = AlbumModel.fromBaseDto(
        api.BaseItemDto(id: id),
        null,
      ).copyWith(images: ImagesData(primary: _AlbumArt(id)));
      return SyncedItem(id: id, userId: row.userId, itemModel: model);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncProvider.overrideWith((_) => downloads),
          syncedItemProvider(audio).overrideWith((_) => const Stream.empty()),
        ],
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          home: Scaffold(
            body: ValueListenableBuilder<SyncedItem>(
              valueListenable: selected,
              builder: (_, item, _) => SyncedAudioItem(audio: audio, syncedItem: item),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(downloads.albums.keys, ['album-A']);
    selected.value = row.copyWith(parentId: 'album-B');
    await tester.pump();
    downloads.albums['album-B']!.complete(album('album-B'));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<JmsImage>(find.byType(JmsImage)).image?.key, 'album-B');
    downloads.albums['album-A']!.complete(album('album-A'));
    await tester.pump();
    expect(tester.widget<JmsImage>(find.byType(JmsImage)).image?.key, 'album-B');
  });

  Future<void> mountDetails(WidgetTester tester, _Downloads downloads, SyncedItem item, {Widget? body}) async {
    addTearDown(downloads.rows.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncProvider.overrideWith((_) => downloads),
          userProvider.overrideWith(_Viewer.new),
          network.connectivityStatusProvider.overrideWithValue(network.ConnectionState.offline),
        ],
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          builder: (_, child) => AdaptiveLayout(
            data: const AdaptiveLayoutModel(
              viewSize: ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.touch,
              platform: TargetPlatform.android,
              isDesktop: false,
              posterDefaults: PosterDefaults(size: 240, ratio: .55),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 28,
            ),
            child: child!,
          ),
          home: Scaffold(body: body ?? SyncItemDetails(syncItem: item)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
    'offline storage defaults to this user, requires an explicit all-account choice and rejects stale paths',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final downloads = _Downloads();
      final version = ValueNotifier(0);
      addTearDown(version.dispose);
      await mountDetails(
        tester,
        downloads,
        SyncedItem(id: 'unused', userId: 'viewer'),
        body: SingleChildScrollView(
          child: ValueListenableBuilder<int>(
            valueListenable: version,
            builder: (_, v, _) => OfflineStorageTile(folder: downloads.savePath),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        version.value++;
        await tester.pump();
      }
      expect(downloads.usageReads, 1);
      for (final choice in ['cancel', 'self', 'all', 'obsolete']) {
        final tile = find.descendant(of: find.byType(OfflineStorageTile), matching: find.byType(InkWell));
        expect(tile, findsOneWidget);
        if (choice == 'cancel') {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        } else {
          await tester.tap(tile);
        }
        await tester.pumpAndSettle();
        final option = find.byType(CheckboxListTile);
        expect(tester.widget<CheckboxListTile>(option).value, isFalse);
        if (choice == 'all') {
          await tester.ensureVisible(option);
          await tester.tap(option);
          await tester.pumpAndSettle();
          expect(tester.widget<CheckboxListTile>(option).value, isTrue);
        }
        if (choice == 'obsolete') downloads.savePath = 'moved';
        final action = choice == 'cancel'
            ? find.byType(TextButton).first
            : find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton));
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (choice == 'cancel') expect(downloads.cleared, isEmpty);
      }
      expect(downloads.cleared, [false, true]);
      expect(downloads.usageReads, 3);
    },
  );

  testWidgets('narrow download details and removal actions remain reachable at double text size', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 650);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final downloads = _Downloads();
    final list = PlaylistModel.fromBaseDto(
      const api.BaseItemDto(id: 'narrow', name: 'Long playlist name', type: api.BaseItemKind.playlist),
      null,
    );
    final row = SyncedItem(id: list.id, userId: 'viewer', itemModel: list);
    await mountDetails(tester, downloads, row);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Delete').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Cancel').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(downloads.removed, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ten unrelated parent updates reuse the same visible offline tree', (tester) async {
    final downloads = _Downloads();
    final list = PlaylistModel.fromBaseDto(
      const api.BaseItemDto(id: 'related', name: 'Visible playlist', type: api.BaseItemKind.playlist),
      null,
    );
    final row = SyncedItem(id: list.id, userId: 'viewer', itemModel: list);
    final changed = ValueNotifier(0);
    addTearDown(changed.dispose);
    await mountDetails(
      tester,
      downloads,
      row,
      body: ValueListenableBuilder<int>(
        valueListenable: changed,
        builder: (_, n, child) => SyncListItem(syncedItem: row),
      ),
    );
    for (var i = 1; i <= 10; i++) {
      changed.value = i;
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(downloads.reads, 1);
    expect(find.textContaining('Visible playlist'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('playlist details let users keep tracks and reject an old confirmation after a server change', (
    tester,
  ) async {
    final downloads = _Downloads();
    final list = PlaylistModel.fromBaseDto(
      const api.BaseItemDto(id: 'list', name: 'Private list', type: api.BaseItemKind.playlist),
      null,
    );
    final item = SyncedItem(id: list.id, userId: 'viewer', itemModel: list);
    await mountDetails(tester, downloads, item);
    final element = tester.element(find.byType(SyncItemDetails));
    final l = element.localized;
    final scope = ProviderScope.containerOf(element, listen: false);
    await tester.tap(find.text(l.delete));
    await tester.pumpAndSettle();
    expect(find.text(l.syncPlaylistKeepTracks), findsOneWidget);
    expect(find.text(l.syncPlaylistRemoveTracks), findsOneWidget);
    await tester.tap(find.text(l.syncPlaylistKeepTracks));
    await tester.pumpAndSettle();
    expect(downloads.removed, [false]);
    // The mock rejected the first operation so that the same sheet can retry.
    await tester.tap(find.text(l.delete));
    await tester.pumpAndSettle();
    scope.read(serverUrlProvider.notifier).state = 'https://another.example.invalid';
    await tester.pump();
    if (find.text(l.syncPlaylistRemoveTracks).evaluate().isNotEmpty) {
      await tester.tap(find.text(l.syncPlaylistRemoveTracks));
    }
    await tester.pumpAndSettle();
    expect(downloads.removed, [false]);
    expect(find.textContaining('Private list'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('playlist details reuse one read and show repeat tracks as separate rows', (tester) async {
    final downloads = _Downloads();
    final list = PlaylistModel.fromBaseDto(
      const api.BaseItemDto(id: 'list', name: 'Collection', type: api.BaseItemKind.playlist),
      null,
    );
    final item = SyncedItem(id: list.id, userId: 'viewer', itemModel: list);
    final audio = AudioModel.fromBaseDto(const api.BaseItemDto(id: 'a', name: 'Repeat'), null);
    final row = SyncedItem(id: audio.id, userId: 'viewer', itemModel: audio);
    downloads.children = List.filled(128, row);
    await mountDetails(tester, downloads, item);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(downloads.reads, 1);
    final songs = find.byType(ChildSyncWidget);
    expect(songs.evaluate().length, inInclusiveRange(2, 25));
    expect(tester.widgetList<ChildSyncWidget>(songs).map((child) => child.key).toSet().length, songs.evaluate().length);
    final delegate = tester.widget<ListView>(find.byType(ListView).first).childrenDelegate;
    expect(delegate, isA<SliverChildBuilderDelegate>());
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('open download details follow local metadata and can close during refresh', (tester) async {
    final downloads = _Downloads();
    final series = SeriesModel.fromBaseDto(const api.BaseItemDto(id: 'series', name: '海邊的故事'), null);
    final item = SyncedItem(id: series.id, userId: 'viewer', syncing: true, itemModel: series);
    await mountDetails(tester, downloads, item);
    final localized = tester.element(find.byType(SyncItemDetails)).localized;
    expect(find.text(series.name).hitTestable(), findsOneWidget);
    expect(find.bySemanticsLabel(localized.syncOverlaySyncing), findsOneWidget);
    final finished = item.copyWith(syncing: false);
    downloads.rows.add(finished);
    await tester.pump();
    await tester.pump();
    expect(tester.widget<SyncStatusOverlay>(find.byType(SyncStatusOverlay)).syncedItem.syncing, isFalse);
    expect(find.bySemanticsLabel(localized.syncOverlaySyncing), findsNothing);
    final episode = EpisodeModel.fromBaseDto(
      const api.BaseItemDto(id: 'episode-one', name: '新的第一集', indexNumber: 1, parentIndexNumber: 1),
      null,
    );
    downloads.children = [SyncedItem(id: episode.id, parentId: series.id, userId: item.userId, itemModel: episode)];
    expect(find.text(episode.name), findsNothing);
    final refreshChildren = tester.widget<PullToRefresh>(find.byType(PullToRefresh)).onRefresh!();
    downloads.refreshResult.complete(finished);
    await refreshChildren;
    await tester.pump();
    await tester.pump();
    expect(find.text(episode.name), findsWidgets);
    downloads.refreshResult = Completer<SyncedItem>();
    final failed = tester.widget<PullToRefresh>(find.byType(PullToRefresh)).onRefresh!();
    downloads.refreshResult.completeError(StateError('offline'));
    await failed;
    await tester.pump();
    expect(find.text(localized.unableToSyncItem(series.name)), findsOneWidget);
    expect(find.text(series.name).hitTestable(), findsOneWidget);
    JmsSnack().clearAll();
    downloads.refreshResult = Completer<SyncedItem>();
    final pending = tester.widget<PullToRefresh>(find.byType(PullToRefresh)).onRefresh!();
    await tester.pumpWidget(const SizedBox.shrink());
    downloads.refreshResult.complete(item.copyWith(syncing: false));
    await pending;
    expect(tester.takeException(), isNull);
  });
}
