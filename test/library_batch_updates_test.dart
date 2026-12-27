import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/screens/library_search/widgets/library_views.dart';
import 'package:http/http.dart' as http;
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/models/account_model.dart';
import 'package:jms/models/boxset_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/providers/library_search_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/map_bool_helper.dart';
import 'package:jms/util/localization_helper.dart';

class _Api extends JellyApi {
  _Api(this.service);
  final _Lists service;
  @override
  JellyService build() => service;
}

class _Lists implements JellyService {
  final requests = <(String?, List<String>?)>[];
  final waiting = Completer<Response>();
  @override
  Future<Response> playlistsPlaylistIdItemsDelete({required String? playlistId, List<String>? entryIds}) {
    requests.add((playlistId, entryIds));
    return waiting.future;
  }

  @override
  Future<Response> collectionsCollectionIdItemsDelete({required String? collectionId, required List<String>? ids}) {
    requests.add((collectionId, ids));
    return waiting.future;
  }

  @override
  dynamic noSuchMethod(Invocation call) => throw StateError('Unexpected library request');
}

class _ObservedItem extends Fake implements ItemBaseModel {
  _ObservedItem(this._id, this._read);
  final String _id;
  final VoidCallback _read;
  @override
  String get id {
    _read();
    return _id;
  }

  @override
  String? get playlistId => null;
}

class _Library extends LibrarySearchNotifier {
  _Library(super.ref);

  void load(List<ItemBaseModel> items) => state = LibrarySearchModel(posters: items);
  List<ItemBaseModel> get items => state.posters;
  List<ItemBaseModel> get selected => state.selectedPosters;
}

class _User extends User {
  final requests = <String>[];
  final pending = Completer<void>();

  @override
  AccountModel? build() => null;

  @override
  Future<Response<UserData>?> setAsFavorite(bool favorite, String itemId) async {
    requests.add(itemId);
    await pending.future;
    return Response(http.Response('', 200), UserData(isFavourite: favorite));
  }
}

void main() {
  final data = List<ItemBaseModel>.unmodifiable([
    for (final id in ['a', 'b', 'a', 'c']) AudioModel.fromBaseDto(BaseItemDto(id: id, name: id), null),
  ]);
  late _Library library;
  late _User user;
  late _Lists service;
  setUp(() {
    user = _User();
    service = _Lists();
    final container = ProviderContainer.test(
      overrides: [userProvider.overrideWith(() => user), jellyApiProvider.overrideWith(() => _Api(service))],
    );
    library = container.read(Provider<_Library>((ref) => _Library(ref)))..load(data);
    addTearDown(library.dispose);
  });

  final tracks = <ItemBaseModel>[
    for (final entry in ['p1', 'p2', 'p3'])
      AudioModel.fromBaseDto(BaseItemDto(id: entry == 'p3' ? 'b' : 'a', playlistItemId: entry), null),
  ];
  final playlist = PlaylistModel.fromBaseDto(const BaseItemDto(id: 'mix'), null);
  final set = BoxSetModel.fromBaseDto(const BaseItemDto(id: 'box'), null);

  test('page and loading updates do not rebuild the selection or inform a different library', () async {
    const one = ValueKey('left');
    const other = ValueKey('right');
    final c = ProviderContainer.test(
      overrides: [
        librarySearchProvider(one).overrideWith((ref) => _Library(ref)..load(tracks)),
        librarySearchProvider(other).overrideWith((ref) => _Library(ref)..load(tracks)),
      ],
    );
    final selection = librarySearchProvider(one).select((state) => state.selectedKeys);
    List<Object> picked(LibrarySelection keys) => tracks.map((v) => v.libraryKey).where(keys.contains).toList();
    final events = <LibrarySelection>[];
    final lease = c.listen(selection, (_, next) => events.add(next));
    final right = c.listen(librarySearchProvider(other).select((state) => state.selectedKeys), (_, _) {});
    final notifier = c.read(librarySearchProvider(one).notifier);
    notifier.selectAll(true);
    final keys = lease.read();
    expect(picked(keys), tracks.map((v) => v.libraryKey));
    for (int i = 0; i < 24; i++) {
      notifier.loading = i.isEven;
      lease.read();
    }
    expect(events, hasLength(1));
    expect(identical(lease.read(), keys), isTrue);
    expect(picked(right.read()), isEmpty);
    notifier.toggleSelection(tracks.first);
    expect(picked(lease.read()), [tracks[1].libraryKey, tracks[2].libraryKey]);
    expect(events, hasLength(2));
    expect(picked(keys), hasLength(3));
    notifier.selectAll(false);
    expect(picked(lease.read()), isEmpty);
    expect(events, hasLength(3));
    notifier.selectAll(true);
    expect(picked(lease.read()), hasLength(3));
    lease.close();
    await c.pump();
    final reopened = c.listen(selection, (_, _) {});
    expect(picked(reopened.read()), isEmpty);
    reopened.close();
    right.close();
  });

  test('the first screen only indexes visited rows, in either order and at most once', () {
    var reads = 0;
    final items = [for (int i = 0; i < 5000; i++) _ObservedItem('key$i', () => reads++)];
    final index = LibrarySearchModel(selectedPosters: items).selectedKeys;
    for (int i = 0; i < 24; i++) {
      expect(index.contains('key$i'), isTrue);
    }
    expect(reads, 24);
    expect(index.contains('key2600'), isTrue);
    expect(reads, 2601);
    expect(index.contains('key2500'), isTrue);
    expect(index.contains('key0'), isTrue);
    expect(reads, 2601);
    expect(index.contains('unknown'), isFalse);
    expect(index.contains('key4999'), isTrue);
    expect(index.contains('unknown'), isFalse);
    expect(reads, items.length);
  });

  test('selection index distinguishes entries without changing ordinary media equality', () {
    final model = LibrarySearchModel(posters: tracks, selectedPosters: [tracks.first]);
    expect(model.selectedKeys.contains(tracks.first.libraryKey), isTrue);
    expect(model.selectedKeys.contains(tracks[1].libraryKey), isFalse);
    expect(tracks.first.id, tracks[1].id);
    expect(data.first.libraryKey, data[2].libraryKey);
    expect(model.showPlayButtons, isFalse);
    expect(model.showMusicButtons, isTrue);
    expect(model.showGalleryButtons, isFalse);
    expect(model.showOpenMultiple, isFalse);
    final empty = const LibrarySearchModel();
    expect(empty.showPlayButtons || empty.showGalleryButtons || empty.showMusicButtons, isFalse);
  });

  test('playlist selection is per entry, including after a repeated song changes', () async {
    library.load(tracks);
    library.toggleSelection(tracks.first);
    library.toggleSelection(tracks[1]);
    expect(library.selected.map((e) => e.playlistId), ['p1', 'p2']);
    library.toggleSelection(tracks.first);
    expect(library.selected.single.playlistId, 'p2');
    library.selectAll(true);
    library.toggleSelection(tracks[1]);
    expect(library.selected.map((e) => e.playlistId), ['p1', 'p3']);
  });

  test('removing one playlist entry updates the exact occurrence and preserves a later selection', () async {
    library.load(tracks);
    library.setFolderOverwrite({playlist: true});
    library.toggleSelection(tracks[1]);
    final remove = library.removeSelectedFromPlaylist();
    library.toggleSelection(tracks.last);
    service.waiting.complete(Response(http.Response('', 204), null));
    await remove;
    expect(service.requests.single.$1, 'mix');
    expect(service.requests.single.$2, ['p2']);
    expect(library.items.map((e) => e.playlistId), ['p1', 'p3']);
    expect(library.selected.single.playlistId, 'p3');
  });
  test('per-item removal preserves sibling occurrences and clears the corresponding check mark', () async {
    library.load(tracks);
    library.setFolderOverwrite({playlist: true});
    library.selectAll(true);
    service.waiting.complete(Response(http.Response('', 200), null));
    await library.removeFromPlaylist(items: [tracks.first]);
    expect(library.items.map((e) => e.playlistId), ['p2', 'p3']);
    expect(library.selected.map((e) => e.playlistId), ['p2', 'p3']);
  });
  test('failed collection update keeps the original items and selection', () async {
    library.setFolderOverwrite({set: true});
    library.toggleSelection(data.first);
    service.waiting.complete(Response(http.Response('', 403), null));
    await library.removeSelectedFromCollection();
    expect(library.items, data);
    expect(library.selected, [data.first]);
  });
  test('removing from a collection uses unique selected media IDs rather than the parent', () async {
    library.setFolderOverwrite({set: true});
    library.selectAll(true);
    service.waiting.complete(Response(http.Response('', 204), null));
    await library.removeSelectedFromCollection();
    expect(service.requests.single.$1, 'box');
    expect(service.requests.single.$2, ['a', 'b', 'c']);
    expect(library.items, isEmpty);
    expect(library.selected, isEmpty);
  });
  test('stale playlist results do not remove matching IDs in another folder', () async {
    library.load(tracks);
    library.setFolderOverwrite({playlist: true});
    final request = library.removeFromPlaylist(items: [tracks.first]);
    library.setFolderOverwrite({set: true});
    service.waiting.complete(Response(http.Response('', 204), null));
    await request;
    expect(library.items, tracks);
  });
  test('a missing playlist entry ID cannot trigger a deletion', () async {
    library.setFolderOverwrite({playlist: true});
    library.selectAll(true);
    service.waiting.complete(Response(http.Response('', 204), null));
    expect(await library.removeSelectedFromPlaylist(), isNull);
    expect(service.requests, isEmpty);
    expect(library.items, data);
  });
  test('duplicate playlist entries only send one favorite change per media ID', () async {
    library.load(tracks);
    library.selectAll(true);
    user.pending.complete();
    await library.setSelectedAsFavorite(true);
    expect(user.requests, ['a', 'b']);
  });

  testWidgets('removal previews its scope, respects cancel and refuses a stale or invalid target', (tester) async {
    library.load(tracks);
    library.setFolderOverwrite({playlist: true});
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold));
    expect(libraryRemovalAction(context, library, null, tracks), isNull);
    expect(libraryRemovalAction(context, library, playlist, data)!.action, isNull);
    final action = libraryRemovalAction(context, library, playlist, [tracks[1]])!.action!;
    action();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(service.requests, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, context.localized.cancel));
    await tester.pumpAndSettle();
    expect(service.requests, isEmpty);
    action();
    await tester.pumpAndSettle();
    library.setFolderOverwrite({set: true});
    await tester.tap(find.text(context.localized.removeFromPlaylist));
    await tester.pumpAndSettle();
    expect(service.requests, isEmpty);
    library.setFolderOverwrite({playlist: true});
    service.waiting.complete(Response(http.Response('', 204), null));
    action();
    await tester.pumpAndSettle();
    await tester.tap(find.text(context.localized.removeFromPlaylist));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(service.requests.single.$2, ['p2']);
    expect(tester.takeException(), isNull);
  });

  test('batch changes the first occurrence only and publishes one snapshot', () async {
    var changes = 0;
    library.addListener((_) => changes++, fireImmediately: false);
    await library.updateUserData('missing', null);
    expect(changes, 0);
    const updates = {'a': UserData(played: true), 'c': UserData(played: true), 'missing': null};
    await library.updateMultiUserData(updates);
    expect(changes, 1);
    expect(library.items.map((item) => item.userData.played), [true, false, false, true]);
    expect(data.first.userData.played, isFalse);
    expect(library.items[2], same(data[2]));
    final expected = library.items.first.copyWith(userData: null);
    await library.updateUserData('a', null);
    expect(library.items.first.userData, expected.userData);
    library.removeFromPosters(['c', 'a', 'c']);
    expect(library.items.single, same(data[1]));
    expect(data.length, 4);
  });

  test('a change of selection while awaiting Jellyfin cannot redirect a favorite update', () async {
    library.toggleSelection(data[0]);
    library.toggleSelection(data[1]);
    final update = library.setSelectedAsFavorite(true);
    expect(user.requests, ['a']);
    library.selectAll(false);
    library.toggleSelection(data.last);
    user.pending.complete();
    await update;
    expect(user.requests, ['a', 'b']);
    expect(library.items.map((item) => item.userData.isFavourite), [true, true, false, false]);
  });

  test('multiple filter keys retain order, ignore unknowns and support nullable keys', () {
    const initial = <String?, bool>{'z': false, 'b': true, null: false, 'a': false};
    final changed = initial.setKeys(['a', null, 'a', 'unknown'], true);
    expect(changed.keys, initial.keys);
    expect(changed.included, ['b', null, 'a']);
    expect(changed.enabledFirst.keys, ['b', null, 'a', 'z']);
    expect(initial.included, ['b']);
    expect(initial.setKey('x', true, addIfNotExists: true).included, ['b', 'x']);
    expect({'a': 0, 'b': 1}.setKeys(['b', 'c'], 5), {'a': 0, 'b': 5});
  });

  test('restoring filters keeps existing flags in enabled-only and custom comparison modes', () {
    const initial = {'a': true, 'B': false, 'c': true};
    const saved = {'a': false, 'b': true};
    expect(initial.replaceMap(saved).included, isEmpty);
    expect(initial.replaceMap(saved, enabledOnly: true), initial);
    expect(initial.replaceMap(saved, comparison: (a, b) => a.toLowerCase() == b).included, ['B', 'c']);
    expect(initial.sortByKey((s) => s.toLowerCase()).keys, ['a', 'B', 'c']);
  });
}
