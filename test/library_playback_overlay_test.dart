import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto, ItemSortBy, VirtualFolderInfo;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/folder_model.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/library_filter_model.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/library_search_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/library_search/widgets/library_play_options_.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/services/playback_diagnostics.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';

PhotoModel _photo(String id) => PhotoModel.fromBaseDto(BaseItemDto(id: id, name: id, albumId: 'album'), null);

class _Library extends LibrarySearchNotifier {
  _Library(super.ref);
  void load({bool select = false}) {
    final photos = ['a', 'b', 'c'].map(_photo).toList();
    state = LibrarySearchModel(
      posters: photos,
      selectedPosters: select ? photos.take(2).toList() : [],
      selecteMode: select,
      folderOverwrite: {FolderModel.fromBaseDto(const BaseItemDto(id: 'folder'), null): true},
    );
  }

  void many() {
    state = LibrarySearchModel(
      views: {for (int i = 0; i < 14; i++) ViewModel.fromVirtualFolder(VirtualFolderInfo(itemId: 'v$i'), ref): true},
    );
  }

  void disabled() => state = LibrarySearchModel(
    folderOverwrite: {FolderModel.fromBaseDto(const BaseItemDto(id: 'blocked'), null): false},
  );
  void global() => state = const LibrarySearchModel(filters: LibraryFilterModel(searchQuery: 'ocean'));
  void playlist() => state = LibrarySearchModel(
    folderOverwrite: {PlaylistModel.fromBaseDto(const BaseItemDto(id: 'list'), null): true},
  );

  bool get fetching => state.fetchingItems;
}

class _Api extends JellyApi {
  _Api(this.service);
  final _Service service;
  @override
  JellyService build() => service;
}

class _Service extends Fake implements JellyService {
  final calls = <Invocation>[];
  final requests = <Completer<Response<ServerQueryResult>>>[];
  @override
  dynamic noSuchMethod(Invocation call) {
    if (!const {#itemsGet, #playlistsPlaylistIdItemsGet}.contains(call.memberName)) return super.noSuchMethod(call);
    calls.add(call);
    final request = Completer<Response<ServerQueryResult>>();
    requests.add(request);
    return request.future;
  }

  void finish([List<ItemBaseModel> items = const [], int total = 1]) => requests.last.complete(
    Response(http.Response('', 200), ServerQueryResult(items: items, totalRecordCount: total)),
  );
}

class _Audio extends VideoPlayerNotifier {
  _Audio(super.ref);
  final started = <String>[];
  final rows = <ItemBaseModel>[];
  @override
  Future<void> init() async {
    inits++;
  }

  int inits = 0;
  bool reject = false, fail = false;
  @override
  Future<bool> loadAudioPlaybackItem(
    PlaybackModel model,
    List<ItemBaseModel> queue,
    int currentIndex,
    Duration startPosition, {
    bool Function()? isCurrent,
  }) async {
    if (fail) throw StateError('private');
    if (reject || isCurrent?.call() == false) return false;
    started.add(queue[currentIndex].id);
    rows.addAll(queue);
    return true;
  }
}

class _Track extends Fake implements PlaybackModel {
  _Track(this.item);
  @override
  final ItemBaseModel item;
  @override
  Future<Duration> startDuration() async => Duration.zero;
}

class _Models extends Fake implements PlaybackModelHelper {
  int created = 0;
  bool wrong = false;
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #createPlaybackModel) return super.noSuchMethod(call);
    created++;
    return Future<PlaybackModel?>.value(_Track(wrong ? _photo('other') : call.positionalArguments[1] as ItemBaseModel));
  }
}

void main() {
  late _Library library;
  late _Service service;
  late _Audio player;
  late _Models models;
  late BuildContext context;
  late WidgetRef ref;
  PhotoViewerRouteArgs? opened;
  final spinner = find.byType(CircularProgressIndicator);

  Future<void> open(WidgetTester tester, {bool select = false}) async {
    opened = null;
    service = _Service();
    models = _Models();
    final scope = ProviderContainer(
      overrides: [
        jellyApiProvider.overrideWith(() => _Api(service)),
        videoPlayerProvider.overrideWith((r) => player = _Audio(r)),
        playbackModelHelper.overrideWithValue(models),
      ],
    );
    library = scope.read(Provider<_Library>((r) => _Library(r)))..load(select: select);
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(
          name: 'Test',
          path: '/',
          builder: (_, _) => Scaffold(
            body: Consumer(
              builder: (c, r, _) {
                context = c;
                ref = r;
                return const Text('Home');
              },
            ),
          ),
        ),
        NamedRouteDef(
          name: PhotoViewerRoute.name,
          path: '/viewer',
          builder: (_, data) {
            opened = data.argsAs<PhotoViewerRouteArgs>();
            return const Scaffold(body: Text('Viewer'));
          },
        ),
      ],
    );
    addTearDown(() async {
      JmsSnack().clearAll();
      await tester.pumpWidget(const SizedBox.shrink());
      router.dispose();
      if (library.mounted) library.dispose();
      scope.dispose();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp.router(
          routerConfig: router.config(),
          locale: const Locale('en'),
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => AdaptiveLayout(
            data: const AdaptiveLayoutModel(
              viewSize: ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.touch,
              platform: TargetPlatform.android,
              isDesktop: false,
              posterDefaults: PosterDefaults(size: 280, ratio: .55),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> frame(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  for (final global in [false, true]) {
    testWidgets('select random fetches one matching item and navigates once, global=$global', (tester) async {
      await open(tester);
      if (global) library.global();
      final work = library.openRandom(context);
      await frame(tester);
      final named = service.calls.single.namedArguments;
      expect(named[#limit], 1);
      expect(named[#sortBy], [ItemSortBy.random]);
      expect(named[#parentId], global ? isNull : 'folder');
      if (global) expect(named[#searchTerm], 'ocean');
      service.finish([_photo('chosen')]);
      await tester.pumpAndSettle();
      expect(opened?.selected, 'chosen');
      expect(spinner, findsNothing);
      await work;
    });
  }

  testWidgets('a folder change discards its old random selection', (tester) async {
    await open(tester);
    final work = library.openRandom(context);
    await frame(tester);
    library.global();
    service.finish([_photo('old')]);
    await tester.pumpAndSettle();
    await work;
    expect(opened, isNull);
    expect(library.fetching, isFalse);
  });

  testWidgets('cancel random also drops the queued multi-library requests', (tester) async {
    await open(tester);
    library.many();
    final work = library.openRandom(context);
    await frame(tester);
    expect(service.requests, hasLength(6));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await work;
    for (final request in service.requests) {
      request.complete(Response(http.Response('', 200), ServerQueryResult(items: [_photo('old')])));
    }
    await tester.pumpAndSettle();
    expect(opened, isNull);
    expect(service.requests, hasLength(6));
  });

  testWidgets('multi-library random uses bounded requests and can reach a later library', (tester) async {
    await open(tester);
    library.many();
    final work = library.openRandom(context);
    await frame(tester);
    for (int i = 0; i < 14; i++) {
      expect(service.requests.length - i, lessThanOrEqualTo(6));
      expect(service.calls[i].namedArguments[#limit], 1);
      service.requests[i].complete(
        Response(http.Response('', 200), ServerQueryResult(items: i == 13 ? [_photo('last')] : [])),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await work;
    expect(opened?.selected, 'last');
    expect(service.requests, hasLength(14));
  });

  testWidgets('a playlist of 5000 entries can select a random photo without loading the full list', (tester) async {
    await open(tester);
    library.playlist();
    final work = library.openRandom(context);
    await frame(tester);
    expect(service.calls.single.namedArguments[#limit], 1);
    service.finish([_photo('0')], 5000);
    await tester.pump();
    final index = service.calls.last.namedArguments[#startIndex] as int? ?? 0;
    expect(index, inInclusiveRange(0, 4999));
    if (service.calls.length > 1) service.finish([_photo('$index')], 5000);
    await tester.pumpAndSettle();
    await work;
    expect(service.requests.length, lessThanOrEqualTo(2));
    expect(service.calls.map((c) => c.namedArguments[#limit]), everyElement(1));
    expect(opened?.selected, '$index');
  });

  testWidgets('changing a selection before the server count returns suppresses its next request', (tester) async {
    await open(tester);
    library.playlist();
    final work = library.openRandom(context);
    await frame(tester);
    library.global();
    service.finish([_photo('old')], 5000);
    await tester.pumpAndSettle();
    await work;
    expect(service.requests, hasLength(1));
    expect(opened, isNull);
  });

  testWidgets('media choices fit large text, and a rapid second tap cannot pop the next viewer', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 320);
    addTearDown(tester.view.reset);
    await open(tester, select: true);
    int calls = 0;
    final work = showLibraryPlayOptions(
      context,
      'Play items from the current selection',
      playVideos: () async {},
      playMusic: () async {},
      viewGallery: () async {
        calls++;
        await library.viewGallery(context, ref);
      },
    );
    await frame(tester);
    expect(tester.takeException(), isNull);
    final action = find.text(AppLocalizations.of(context).viewPhotos);
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    final tap = tester
        .widget<TextButton>(find.widgetWithText(TextButton, AppLocalizations.of(context).viewPhotos))
        .onPressed!;
    tap();
    tap();
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Viewer'), findsOneWidget);
    expect(opened?.items?.length, 2);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await work;
  });

  testWidgets('a single option skips the chooser and its caller waits for the operation', (tester) async {
    await open(tester);
    final gate = Completer<void>();
    var done = false;
    final op = showLibraryPlayOptions(context, 'Choose', playMusic: () => gate.future).then((_) => done = true);
    await frame(tester);
    expect(done, isFalse);
    expect(find.byType(Dialog), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    await op;
    expect(done, isTrue);
  });

  testWidgets('an empty choice set does not trap the user in a blank dialog', (tester) async {
    await open(tester);
    final op = showLibraryPlayOptions(context, 'Choose');
    await frame(tester);
    expect(find.byType(Dialog), findsNothing);
    await op;
  });

  for (final shuffle in [false, true]) {
    testWidgets('selected photos reach viewer without a server queue, shuffle=$shuffle', (tester) async {
      await open(tester, select: true);
      final show = library.viewGallery(context, ref, shuffle: shuffle);
      await tester.pumpAndSettle();
      expect(opened!.photoQueueSource, isNull);
      final ids = opened!.items?.map((e) => e.id);
      expect(ids, shuffle ? unorderedEquals(['a', 'b']) : orderedEquals(['a', 'b']));
      expect(service.requests, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await show;
    });
  }

  testWidgets('unselected shuffle still opens a paged queue from the server', (tester) async {
    await open(tester);
    final show = library.viewGallery(context, ref, shuffle: true);
    await frame(tester);
    service.finish();
    await tester.pump();
    service.finish([_photo('server')]);
    await tester.pumpAndSettle();
    expect(opened!.photoQueueSource?.shuffle, isTrue);
    expect(opened!.items?.single.id, 'server');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await show;
  });

  for (final back in [true, false]) {
    testWidgets('cancel finishes before I/O and drops the late result, system back=$back', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 320);
      addTearDown(tester.view.reset);
      await open(tester);
      final gate = Completer<int>();
      final done = expectLater(library.showLoadingOverlay(context, callBack: (_) => gate.future), completion(isNull));
      await frame(tester);
      expect(library.fetching, isTrue);
      expect(spinner, findsOneWidget);
      if (back) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byTooltip('Cancel'));
      }
      await tester.pumpAndSettle();
      expect(library.fetching, isFalse);
      expect(spinner, findsNothing);
      await done;
      gate.completeError(StateError('late'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an immediate result leaves no orphan dialog', (tester) async {
    await open(tester);
    final work = library.showLoadingOverlay(context, callBack: (_) => Future.value(7));
    await frame(tester);
    expect(await work, 7);
    expect(library.fetching, isFalse);
    expect(spinner, findsNothing);
  });

  testWidgets('repeated input does not start a second operation or clear the first', (tester) async {
    await open(tester);
    final gate = Completer<int>();
    final first = library.showLoadingOverlay(context, callBack: (_) => gate.future);
    final second = library.showLoadingOverlay(context, callBack: (_) => fail('duplicate'));
    await frame(tester);
    expect(await second, isNull);
    expect(library.fetching, isTrue);
    expect(spinner, findsOneWidget);
    gate.complete(42);
    await tester.pumpAndSettle();
    expect(await first, 42);
    expect(library.fetching, isFalse);
  });

  for (final dispose in [false, true]) {
    testWidgets('only removes its own dialog, library disposed=$dispose', (tester) async {
      await open(tester);
      final gate = Completer<int>();
      final work = library.showLoadingOverlay(context, callBack: (_) => gate.future);
      await frame(tester);
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(title: Text('Independent')),
        ),
      );
      await frame(tester);
      if (dispose) {
        library.dispose();
      } else {
        gate.complete(42);
      }
      await frame(tester);
      expect(find.text('Independent'), findsOneWidget);
      expect(spinner, findsNothing);
      expect(await work, isNull);
      if (dispose) gate.complete(42);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a failed operation shows a safe message and allows retry', (tester) async {
    await open(tester);
    final work = library.showLoadingOverlay<int>(context, callBack: (_) => Future.error(StateError('private detail')));
    await frame(tester);
    expect(await work, isNull);
    expect(spinner, findsNothing);
    expect(find.textContaining('private detail'), findsNothing);
    expect(find.text(AppLocalizations.of(context).errorOpeningMedia), findsOneWidget);
    expect(await library.showLoadingOverlay(context, callBack: (_) => Future.value(9)), 9);
    await tester.pump();
  });

  for (final mode in ['video', 'photo', 'music']) {
    testWidgets('late $mode results cannot open a viewer or play after cancellation', (tester) async {
      await open(tester);
      final work = switch (mode) {
        'video' => library.playLibraryItems(context, ref),
        'photo' => library.viewGallery(context, ref, shuffle: true),
        _ => library.playMusicItems(context, ref),
      };
      await frame(tester);
      expect(service.requests, hasLength(1));
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(library.fetching, isFalse);
      await work;
      service.finish([AudioModel.fromBaseDto(const BaseItemDto(id: 'track'), null)]);
      await frame(tester);
      expect(service.requests, hasLength(1));
      expect(opened, isNull);
      expect(models.created, 0);
      expect(find.text(AppLocalizations.of(context).libraryFetchNoItemsFound), findsNothing);
    });
  }

  testWidgets('leaving the library drops an in-flight result without using a detached context', (tester) async {
    await open(tester);
    final gate = Completer<int>();
    final pending = library.showLoadingOverlay(context, callBack: (_) => gate.future);
    await frame(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete(51);
    await tester.pump();
    expect(await pending, isNull);
    expect(library.fetching, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a cancelled load cannot settle or hide the next load', (tester) async {
    await open(tester);
    final first = Completer<int>();
    final old = library.showLoadingOverlay(context, callBack: (_) => first.future);
    await frame(tester);
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pump();
    expect(await old, isNull);
    final second = Completer<int>();
    final retry = library.showLoadingOverlay(context, callBack: (_) => second.future);
    first.complete(42);
    await frame(tester);
    expect(library.fetching, isTrue);
    expect(spinner, findsOneWidget);
    second.complete(51);
    await tester.pumpAndSettle();
    expect(await retry, 51);
  });

  testWidgets('an unselected gallery opens local items before requesting later pages', (tester) async {
    await open(tester);
    final work = library.viewGallery(context, ref);
    await tester.pumpAndSettle();
    expect(opened!.photoQueueSource?.shuffle, isFalse);
    expect(opened!.items?.map((item) => item.id), ['a', 'b', 'c']);
    expect(service.requests, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await work;
  });
  testWidgets('cancelled music does not reset the renderer that is already playing', (tester) async {
    await open(tester);
    final pending = library.playMusicItems(context, ref);
    await frame(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await pending;
    expect(player.inits, 0);
    service.finish();
    await tester.pump();
    expect(player.started, isEmpty);
  });

  testWidgets('a newer playback selection wins while the library is waiting for music', (tester) async {
    await open(tester);
    final pending = library.playMusicItems(context, ref);
    await frame(tester);
    final owns = player.reservePlaybackChoice(PlaybackDiagnostics.instance.startAttempt());
    service.finish([AudioModel.fromBaseDto(const BaseItemDto(id: 'old'), null)]);
    await tester.pumpAndSettle();
    await pending;
    expect(owns(), isTrue);
    expect(player.started, isEmpty);
    expect(models.created, 0);
    expect(spinner, findsNothing);
    expect(find.text(AppLocalizations.of(context).errorOpeningMedia), findsNothing);
  });

  for (final reason in ['mismatch', 'rejected', 'exception']) {
    testWidgets('library music reports $reason once and never starts a substitute', (tester) async {
      await open(tester);
      models.wrong = reason == 'mismatch';
      final pending = library.playMusicItems(context, ref);
      await frame(tester);
      player.reject = reason == 'rejected';
      player.fail = reason == 'exception';
      service.finish([AudioModel.fromBaseDto(const BaseItemDto(id: 'request'), null)]);
      await frame(tester);
      await pending;
      expect(find.text(AppLocalizations.of(context).errorOpeningMedia), findsOneWidget);
      expect(player.started, isEmpty);
      expect(find.textContaining('private'), findsNothing);
      expect(spinner, findsNothing);
    });
  }

  testWidgets('music from global search uses a single constrained request without a parent', (tester) async {
    await open(tester);
    library.global();
    final pending = library.playMusicItems(context, ref);
    await frame(tester);
    expect(service.calls, hasLength(1));
    final args = service.calls.single.namedArguments;
    expect(args[#parentId], isNull);
    expect(args[#searchTerm], 'ocean');
    expect(args[#limit], 5);
    service.finish([AudioModel.fromBaseDto(const BaseItemDto(id: 'requested'), null)]);
    await tester.pumpAndSettle();
    await pending;
    expect(player.started, ['requested']);
  });

  testWidgets('an empty or disabled folder selection does not request the entire account', (tester) async {
    await open(tester);
    library.disabled();
    final pending = library.playMusicItems(context, ref);
    await frame(tester);
    expect(service.calls, isEmpty);
    await pending;
    expect(library.createPhotoQueueSource(shuffle: false), isNull);
  });

  for (final shuffle in [false, true]) {
    testWidgets('selected playlist copies survive expansion, shuffle=$shuffle', (tester) async {
      await open(tester);
      final selected = [
        for (final id in ['entry-1', 'entry-2', 'entry-3'])
          AudioModel.fromBaseDto(BaseItemDto(id: 'repeat', playlistItemId: id), null),
      ];
      for (final item in selected) {
        library.toggleSelection(item);
      }
      await frame(tester);
      final work = library.playMusicItems(context, ref, shuffle: shuffle);
      await frame(tester);
      await work;
      await tester.pumpAndSettle();
      expect(service.requests, isEmpty);
      expect(player.started, ['repeat']);
      final entries = selected.map((item) => item.playlistId);
      expect(player.rows.map((item) => item.playlistId), shuffle ? unorderedEquals(entries) : orderedEquals(entries));
    });
  }

  testWidgets('a selected album and an ordinary track still share a single copy', (tester) async {
    await open(tester);
    final first = AudioModel.fromBaseDto(const BaseItemDto(id: 'a'), null);
    library.toggleSelection(first);
    library.toggleSelection(AlbumModel.fromBaseDto(const BaseItemDto(id: 'album'), null));
    final work = library.playMusicItems(context, ref);
    await frame(tester);
    expect(service.requests, hasLength(1));
    service.finish([first, AudioModel.fromBaseDto(const BaseItemDto(id: 'b'), null)], 2);
    await frame(tester);
    await work;
    await tester.pumpAndSettle();
    expect(player.started, ['a']);
    expect(player.rows.map((item) => item.id), ['a', 'b']);
  });

  testWidgets('a normal audio queue still starts once', (tester) async {
    await open(tester);
    final work = library.playMusicItems(context, ref);
    await frame(tester);
    service.finish([AudioModel.fromBaseDto(const BaseItemDto(id: 'track'), null)]);
    await tester.pumpAndSettle();
    await work;
    expect(player.started, ['track']);
    expect(models.created, 1);
  });
}
