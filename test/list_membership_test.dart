import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/playlist_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/collections/add_to_collection.dart';
import 'package:jms/screens/playlists/add_to_playlists.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/themes_data.dart';

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'sample',
    id: 'user',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(),
  );
}

class _Api extends JellyApi {
  _Api(this.service);
  final _Lists service;
  @override
  JellyService build() => service;
}

ItemBaseModel _item(String id, [String? entry]) => MovieModel.fromBaseDto(
  dto.BaseItemDto(id: id, name: id, type: dto.BaseItemKind.movie, playlistItemId: entry),
  null,
);

Response<T> _response<T>(T body, [int status = 200]) =>
    Response(http.Response('', status), body, error: status == 200 ? null : 'sensitive');

class _Lists implements JellyService {
  int count = 1, catalogs = 0, active = 0, peak = 0, status = 200;
  bool failed = false;
  String? failId;
  int? reportedTotal;
  Completer<void>? memberGate, writeGate;
  List<ItemBaseModel> entries = [];
  final reads = <String>[];
  final writes = <(String, String?, List<String>?)>[];

  Future<List<ItemBaseModel>> _members(String id) async {
    reads.add(id);
    peak = ++active > peak ? active : peak;
    try {
      await memberGate?.future;
      if (id == failId) throw StateError('sensitive');
      return entries;
    } finally {
      active--;
    }
  }

  @override
  Future<Response<dto.BaseItemDtoQueryResult>> usersUserIdItemsGet({
    String? parentId,
    List<dto.ItemSortBy>? sortBy,
    List<dto.SortOrder>? sortOrder,
    int? limit,
    bool? recursive,
    List<dto.BaseItemKind>? includeItemTypes,
  }) async {
    if (parentId != null) {
      final list = await _members(parentId);
      return _response(
        dto.BaseItemDtoQueryResult(
          items: [for (final e in list) dto.BaseItemDto(id: e.id)],
          totalRecordCount: reportedTotal ?? list.length,
        ),
      );
    }
    catalogs++;
    return _response(
      dto.BaseItemDtoQueryResult(
        items: [
          for (int i = 0; i < count; i++)
            dto.BaseItemDto(id: 'group-$i', name: 'List $i', type: includeItemTypes!.single),
        ],
      ),
      failed ? 503 : 200,
    );
  }

  @override
  Future<Response<ServerQueryResult>> playlistsPlaylistIdItemsGet({
    required String? playlistId,
    int? startIndex,
    int? limit,
    List<dto.ItemFields>? fields,
    bool? enableImages,
    bool? enableUserData,
    int? imageTypeLimit,
    List<dto.ImageType>? enableImageTypes,
  }) async {
    final list = await _members(playlistId!);
    return _response(ServerQueryResult(items: list, totalRecordCount: reportedTotal ?? list.length));
  }

  Future<Response<dynamic>> _write(String method, String? group, List<String>? ids) async {
    writes.add((method, group, ids));
    await writeGate?.future;
    return _response<dynamic>(null, status);
  }

  @override
  Future<Response> collectionsCollectionIdItemsPost({required String? collectionId, required List<String>? ids}) =>
      _write('box-add', collectionId, ids);
  @override
  Future<Response> collectionsCollectionIdItemsDelete({required String? collectionId, required List<String>? ids}) =>
      _write('box-remove', collectionId, ids);
  @override
  Future<Response> collectionsPost({String? name, List<String>? ids, String? parentId, bool? isLocked}) =>
      _write('box-new', name, ids);
  @override
  Future<Response> playlistsPlaylistIdItemsPost({String? playlistId, List<String>? ids}) =>
      _write('list-add', playlistId, ids);
  @override
  Future<Response> playlistsPlaylistIdItemsDelete({required String? playlistId, List<String>? entryIds}) =>
      _write('list-remove', playlistId, entryIds);
  @override
  Future<Response> playlistsPost({String? name, List<String>? ids, required dto.CreatePlaylistDto? body}) =>
      _write('list-new', name, ids);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('unexpected call ${invocation.memberName}');
}

Future<ProviderContainer> _scope(_Lists service) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return ProviderContainer.test(
    overrides: [
      userProvider.overrideWith(_User.new),
      jellyApiProvider.overrideWith(() => _Api(service)),
      offlineStateProvider.overrideWithValue(false),
      sharedPreferencesProvider.overrideWithValue(prefs),
      sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: prefs)),
    ],
  );
}

Future<void> _tick(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 40));
  }
}

Future<ProviderContainer> _show(
  WidgetTester tester,
  _Lists api, {
  InputDevice input = InputDevice.touch,
  Widget? child,
  bool playlist = true,
  List<ItemBaseModel>? items,
  Size size = const Size(390, 700),
  double scale = 1,
}) async {
  final scope = await _scope(api);
  final selection = items ?? [_item('a'), _item('b')];
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final theme = ThemeData.light();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: scope,
      child: MaterialApp(
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        builder: (context, child) => AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: ViewSize.phone,
            layoutMode: LayoutMode.single,
            inputDevice: input,
            controllerMode: input == InputDevice.dPad,
            platform: TargetPlatform.android,
            isDesktop: false,
            posterDefaults: const PosterDefaults(size: 280, ratio: .55),
            controller: const {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: ThemesData(light: theme, dark: theme, child: child!),
        ),
        home: Scaffold(
          body: child ?? (playlist ? AddToPlaylist(items: selection) : AddToCollection(items: selection)),
        ),
      ),
    ),
  );
  await _tick(tester);
  return scope;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('music navigation reads titles only, never every playlist body', () async {
    final api = _Lists()..count = 120;
    final scope = await _scope(api);
    scope.listen(playlistProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    print('MUSIC catalogs=${api.catalogs} bodies=${api.reads.length} peak=${api.peak}');
    expect(api.catalogs, 1);
    expect(api.reads, isEmpty);
  });
  for (final list in [true, false]) {
    final kind = list ? 'list' : 'box';
    testWidgets('$kind lazy membership loads only nearby rows with bounded concurrency', (tester) async {
      final api = _Lists()
        ..count = 120
        ..memberGate = Completer();
      await _show(tester, api, playlist: list);
      final before = api.reads.length;
      api.memberGate!.complete();
      await _tick(tester);
      final total = api.reads.length;
      print('$kind catalogs=${api.catalogs} first=$before total=$total peak=${api.peak}');
      await _close(tester);
      expect(api.catalogs, 1);
      expect(before, inInclusiveRange(2, 6));
      expect(total, inInclusiveRange(2, 20));
      expect(api.peak, lessThanOrEqualTo(6));
    });

    testWidgets('$kind fills only the missing selection when the first item is present', (tester) async {
      final api = _Lists()..entries = [_item('a', 'target-a')];
      await _show(tester, api, playlist: list);
      await tester.tap(find.text('List 0'));
      await _tick(tester);
      await _close(tester);
      expect(api.writes.single.$1, '$kind-add');
      expect(api.writes.single.$3, ['b']);
    });

    testWidgets('$kind checkbox and double tap issue one intended write', (tester) async {
      final api = _Lists()..writeGate = Completer();
      await _show(tester, api, playlist: list);
      await tester.tap(find.byType(Checkbox).first);
      await tester.tap(find.text('List 0'));
      api.writeGate!.complete();
      await _tick(tester);
      await _close(tester);
      expect(api.writes, hasLength(1));
      expect(api.writes.single.$1, '$kind-add');
      expect(api.writes.single.$3, ['a', 'b']);
    });

    testWidgets('$kind failed creation keeps typed name and does not show private errors', (tester) async {
      final api = _Lists()..status = 503;
      await _show(tester, api, playlist: list);
      await tester.enterText(find.byType(TextField), 'My folder');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.add_rounded));
      await _tick(tester);
      expect(api.writes.single.$1, '$kind-new');
      expect(find.text('My folder'), findsOneWidget);
      expect(find.textContaining('sensitive'), findsNothing);
      await _close(tester);
    });
  }

  testWidgets('playlist removal uses the selected target entries and preserves a sibling', (tester) async {
    final api = _Lists()..entries = [_item('a', 'sibling'), _item('a', 'target-a'), _item('b', 'target-b')];
    await _show(tester, api, items: [_item('a', 'target-a'), _item('b', 'another-list')]);
    await tester.tap(find.text('List 0'));
    await _tick(tester);
    await _close(tester);
    expect(api.writes.single.$1, 'list-remove');
    expect(api.writes.single.$3, ['target-a', 'target-b']);
  });
  for (final list in [true, false]) {
    final kind = list ? 'list' : 'box';

    testWidgets('$kind closing blocked rows cancels queued reads even while the sidebar stays mounted', (tester) async {
      final api = _Lists()
        ..count = 120
        ..memberGate = Completer();
      final scope = await _show(tester, api, playlist: list);
      if (list) scope.listen(playlistProvider, (_, _) {});
      final started = api.reads.length;
      await tester.pumpWidget(const SizedBox.shrink());
      api.memberGate!.complete();
      await _tick(tester);
      expect(api.reads, hasLength(started));
      expect(tester.takeException(), isNull);
    });

    testWidgets('$kind double text fits a short display, selection and retry work without reading every group', (
      tester,
    ) async {
      final api = _Lists()
        ..count = 120
        ..failId = 'group-0';
      await _show(tester, api, playlist: list, size: const Size(844, 320), scale: 2);
      expect(tester.takeException(), isNull);
      expect(find.text('List 0'), findsOneWidget);
      await tester.tap(find.text('List 0'));
      await _tick(tester);
      expect(api.writes, isEmpty);
      api.failId = null;
      await tester.tap(find.byTooltip('Retry'));
      await _tick(tester);
      expect(api.reads.where((v) => v == 'group-0'), hasLength(2));
      expect(api.reads.where((v) => v == 'group-1'), hasLength(1));
      await tester.tap(find.text('List 0'));
      await _tick(tester);
      expect(api.writes.single.$1, '$kind-add');
      expect(api.catalogs, 1);
      expect(api.reads.where((v) => v == 'group-0'), hasLength(3));
      expect(api.reads.where((v) => v == 'group-1'), hasLength(1));
      await _close(tester);
    });

    testWidgets('$kind typing, scrolling and returning reuse results until explicit refresh', (tester) async {
      final api = _Lists()..count = 120;
      await _show(tester, api, playlist: list);
      final initial = api.reads.length;
      await tester.enterText(find.byType(TextField), 'Draft name');
      await _tick(tester);
      expect(api.reads, hasLength(initial));
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      scroll.jumpTo(2100);
      await _tick(tester);
      expect(api.reads.length, greaterThan(initial));
      scroll.jumpTo(0);
      await _tick(tester);
      expect(find.text('Draft name'), findsOneWidget);
      expect(api.reads.toSet().length, api.reads.length);
      await tester.tap(find.byTooltip('Refresh'));
      await _tick(tester);
      expect(api.catalogs, 2);
      expect(api.reads.where((v) => v == 'group-0'), hasLength(2));
      await _close(tester);
    });

    testWidgets('$kind incomplete result never turns into an add or remove', (tester) async {
      final api = _Lists()
        ..entries = [_item('a', 'entry')]
        ..reportedTotal = 15;
      await _show(tester, api, playlist: list);
      await tester.tap(find.text('List 0'));
      await _tick(tester);
      expect(find.byTooltip('Retry'), findsOneWidget);
      expect(api.writes, isEmpty);
      await _close(tester);
    });

    testWidgets('$kind server change clears previous group names, preview and pending actions', (tester) async {
      final api = _Lists()
        ..count = 60
        ..memberGate = Completer();
      final scope = await _show(tester, api, playlist: list, items: [_item('Original')]);
      expect(find.text('Original'), findsOneWidget);
      final before = api.reads.length;
      scope.read(serverUrlProvider.notifier).state = 'https://next.example.invalid';
      api.memberGate!.complete();
      await _tick(tester);
      expect(api.reads, hasLength(before));
      expect(find.text('List 0'), findsNothing);
      expect(find.text('Original'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(api.writes, isEmpty);
      await _close(tester);
    });

    testWidgets('$kind error and no results are distinct and failed requests can be retried', (tester) async {
      final api = _Lists()..failed = true;
      await _show(tester, api, playlist: list);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('No items to show'), findsNothing);
      expect(api.reads, isEmpty);
      api.failed = false;
      api.count = 0;
      await tester.tap(find.text('Retry'));
      await _tick(tester);
      expect(find.text('No items to show'), findsOneWidget);
      expect(api.catalogs, 2);
      await _close(tester);
    });
  }

  testWidgets('missing and ambiguous playlist entry IDs never fall back to a media ID', (tester) async {
    final api = _Lists()..entries = [_item('a'), _item('b', 'ok')];
    await _show(tester, api);
    await tester.tap(find.text('List 0'));
    await _tick(tester);
    expect(api.writes, isEmpty);
    api.entries = [_item('a', 'first'), _item('a', 'second'), _item('b', 'ok')];
    await tester.tap(find.byTooltip('Refresh'));
    await _tick(tester);
    await tester.tap(find.text('List 0'));
    await _tick(tester);
    expect(api.writes, isEmpty);
    await _close(tester);
  });

  testWidgets('preserve intentional repeats in original playlist order, deduplicating exact entries', (tester) async {
    final api = _Lists();
    await _show(tester, api, items: [_item('a', '1'), _item('b', '2'), _item('a', '3'), _item('a', '1')]);
    await tester.tap(find.text('List 0'));
    await _tick(tester);
    expect(api.writes.single.$3, ['a', 'b', 'a']);
    await _close(tester);
  });
  for (final list in [true, false]) {
    final kind = list ? 'list' : 'box';
    testWidgets('$kind local filtering keeps the creation draft and skips composing text', (tester) async {
      final api = _Lists()..count = 120;
      await _show(tester, api, playlist: list, size: const Size(320, 620), scale: 2);
      expect(tester.takeException(), isNull);
      await tester.enterText(find.byType(TextField), 'Unsent draft');
      await tester.tap(find.byTooltip('Search'));
      await _tick(tester);
      expect(find.byIcon(Icons.add_rounded), findsNothing);
      expect(api.reads, isNot(contains('group-119')));
      await tester.showKeyboard(find.byType(TextField));
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'liST 119',
          selection: TextSelection.collapsed(offset: 8),
          composing: TextRange(start: 0, end: 8),
        ),
      );
      await _tick(tester);
      expect(api.reads, isNot(contains('group-119')));
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(text: 'liST 119', selection: TextSelection.collapsed(offset: 8)),
      );
      await _tick(tester);
      expect(api.reads.where((id) => id == 'group-119'), hasLength(1));
      expect(find.text('List 119'), findsOneWidget);
      expect(find.text('List 0'), findsNothing);
      await tester.enterText(find.byType(TextField), 'does not exist');
      await _tick(tester);
      expect(find.text('No results'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Clear'));
      await _tick(tester);
      expect(find.text('List 0'), findsOneWidget);
      await tester.tap(find.byTooltip('Search'));
      await _tick(tester);
      expect(find.text('Unsent draft'), findsOneWidget);
      expect(api.writes, isEmpty);
      expect(api.catalogs, 1);
      await _close(tester);
    });

    testWidgets('$kind changing a selection on the same route never uses old IDs', (tester) async {
      final selection = ValueNotifier([_item('old'), _item('other')]);
      addTearDown(selection.dispose);
      final api = _Lists();
      await _show(
        tester,
        api,
        child: ValueListenableBuilder(
          valueListenable: selection,
          builder: (context, items, _) => list ? AddToPlaylist(items: items) : AddToCollection(items: items),
        ),
      );
      selection.value = [_item('old'), _item('other')];
      await _tick(tester);
      expect(api.catalogs, 1);
      selection.value = [_item('new'), _item('revised')];
      await _tick(tester);
      await tester.tap(find.text('List 0'));
      await _tick(tester);
      expect(api.writes.single.$3, ['new', 'revised']);
      await _close(tester);
    });

    testWidgets('$kind a late create after server change never reopens the old account', (tester) async {
      final api = _Lists()..writeGate = Completer();
      final scope = await _show(tester, api, playlist: list);
      await tester.enterText(find.byType(TextField), 'Unexpected revival');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pump();
      scope.read(serverUrlProvider.notifier).state = 'https://other.example.invalid';
      await _tick(tester);
      final before = api.catalogs;
      api.writeGate!.complete();
      await _tick(tester);
      expect(api.catalogs, before);
      expect(api.writes, hasLength(1));
      expect(find.text('Unexpected revival'), findsNothing);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('ambiguous occurrence offers playlist navigation instead of deleting a sibling', (tester) async {
    final api = _Lists()..entries = [_item('a', 'first'), _item('a', 'second'), _item('b', 'ok')];
    final destinations = <String>[];
    await _show(
      tester,
      api,
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => Dialog(
              child: AddToPlaylist(items: [_item('a'), _item('b')], onOpen: (group) => destinations.add(group.id)),
            ),
          ),
          child: const Text('Pick'),
        ),
      ),
    );
    await tester.tap(find.text('Pick'));
    await _tick(tester);
    await tester.tap(find.byIcon(Icons.open_in_new));
    await _tick(tester);
    expect(destinations, ['group-0']);
    expect(api.writes, isEmpty);
    expect(find.byType(AddToPlaylist), findsNothing);
    await _close(tester);
  });

  for (final list in [true, false]) {
    final kind = list ? 'list' : 'box';

    testWidgets('$kind remote activation works without a pointer', (tester) async {
      final api = _Lists()..count = 8;
      await _show(tester, api, playlist: list, input: InputDevice.dPad, size: const Size(1280, 720));
      final inner = Focus.of(tester.element(find.byType(Checkbox).first));
      final first = [inner, ...inner.ancestors].firstWhere((node) => node.canRequestFocus && node is! FocusScopeNode);
      first.requestFocus();
      await _tick(tester);
      expect(first.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonA);
      await _tick(tester);
      expect(api.writes.single.$1, '$kind-add');
      expect(api.writes.single.$2, 'group-0');
      expect(first.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await _tick(tester);
      expect(api.writes, hasLength(2));
      await _close(tester);
    });

    testWidgets('$kind an invalid member ID must not imply an empty list', (tester) async {
      final api = _Lists()..entries = [_item('')];
      await _show(tester, api, playlist: list);
      await tester.tap(find.text('List 0'));
      await _tick(tester);
      expect(api.writes, isEmpty);
      expect(find.byTooltip('Retry'), findsOneWidget);
      await _close(tester);
    });
  }
}
