import 'dart:async';
import 'dart:io';

import 'package:chopper/chopper.dart' show Response;
import 'package:extended_image/extended_image.dart' show getMemoryImageCache, clearMemoryImageCache;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:square_progress_indicator/square_progress_indicator.dart';
import 'package:transparent_image/transparent_image.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/book_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/photo_queue_source.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/library_filter_model.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/models/playback/playback_queue_source.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/book_viewer_provider.dart';
import 'package:jms/providers/items/book_details_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/settings/book_viewer_settings_provider.dart';
import 'package:jms/screens/photo_viewer/photo_viewer_page.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/window_title_provider.dart';
import 'package:jms/screens/book_viewer/book_viewer_chapters.dart';
import 'package:jms/screens/book_viewer/book_viewer_reader.dart';
import 'package:jms/screens/book_viewer/book_viewer_screen.dart';
import 'package:jms/screens/photo_viewer/media_viewer/media_gesture_viewer.dart';
import 'package:jms/screens/photo_viewer/photo_viewer_controls.dart';
import 'package:jms/screens/photo_viewer/photo_viewer_screen.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/widgets/shared/jms_slider.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

BookModel _book(int i) => BookModel.fromBaseDto(BaseItemDto(id: 'book-$i', name: 'Part $i ${'Reader ' * 20}'), null);

class _Details extends BookDetailsProviderNotifier {
  _Details(super.ref, List<BookModel> chapters) {
    state = BookProviderModel(chapters: chapters);
  }
}

class _Reading extends BookViewerNotifier {
  _Reading(super.ref, BookViewerModel initial) {
    state = initial;
  }
  final turns = <int>[];
  final opens = <String?>[];
  void show(BookViewerModel value) => state = value;
  @override
  Future<Response?> updatePlayback(int page) async {
    turns.add(page);
    state = BookViewerModel(book: state.book, pages: state.pages, currentPage: page);
    return null;
  }

  @override
  Future<List<String>?> fetchBook(BookModel? book) async {
    opens.add(book?.id);
    show(BookViewerModel(book: book, loading: true));
    return null;
  }
}

class _Account extends User {
  final favourites = <String>[];
  void leave() => state = null;
  final gate = Completer<void>();
  @override
  AccountModel build() => AccountModel(
    name: 'Reader',
    id: 'fixture',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(serverId: 'local'),
  );
  @override
  Future<Response<UserData>?> setAsFavorite(bool enabled, String itemId) async {
    favourites.add(itemId);
    await gate.future;
    return Response(http.Response('', 200), null);
  }
}

class _Window extends WindowTitleNotifier {
  _Window(super.ref);
  @override
  void updateTitle(Object key, String title) {}
}

class _GridPages extends PhotoQueueSource {
  _GridPages({
    required this.rows,
    this.repeatPage = false,
    LibrarySearchModel library = const LibrarySearchModel(),
    List<String> ids = const ['a', 'b'],
    super.limit = 2,
    super.shuffle = false,
  }) : super(libraryState: library, parentIds: ids, recursive: true);

  final bool repeatPage;
  final List<PhotoModel> rows;
  final requests = <int>[];
  @override
  Future<({List<PhotoModel> items, int totalCount})> fetchPhotos(ProviderReader read, {int startIndex = 0}) async {
    requests.add(startIndex);
    if (repeatPage) {
      if (requests.length > 5) throw StateError('Too many pages');
      return (items: rows, totalCount: startIndex + rows.length + 1);
    }
    return (items: rows.skip(startIndex).take(limit).toList(), totalCount: rows.length);
  }
}

Iterable<String> _displayedIds(WidgetTester tester) => tester
    .widget<MediaGestureViewer<PhotoModel>>(find.byType(MediaGestureViewer<PhotoModel>))
    .items
    .map((item) => item.id);

class _Queue implements PhotoQueueSource {
  @override
  int initialOffset(int gridLength) => gridLength;
  final requests = <int>[];
  final gate = Completer<({List<PhotoModel> items, int totalCount})>();
  @override
  Future<({List<PhotoModel> items, int totalCount})> fetchPhotos(ProviderReader read, {int startIndex = 0}) {
    requests.add(startIndex);
    return gate.future;
  }

  @override
  dynamic noSuchMethod(Invocation call) => throw UnsupportedError('Unexpected ${call.memberName}');
}

late Directory temp;
late List<String> files;
late List<BookModel> chapters;
late StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> details;
PhotoModel _photo(int index) {
  final art = ImagesData(
    primary: ImageData(key: 'p$index', path: files[index % files.length]),
  );
  return PhotoModel.fromBaseDto(
    BaseItemDto(id: 'p$index', name: 'Image $index'),
    null,
  ).copyWith(images: art, thumbnail: art);
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  Widget body, {
  BookViewerModel? initial,
  Size size = const Size(844, 390),
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final messenger = tester.binding.defaultBinaryMessenger;
  const light = MethodChannel('github.com/aaassseee/screen_brightness');
  messenger.setMockMethodCallHandler(light, (_) async => null);
  addTearDown(() => messenger.setMockMethodCallHandler(light, null));
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final scope = ProviderContainer.test(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      serverUrlProvider.overrideWith((_) => 'https://viewer.example.invalid'),
      userProvider.overrideWith(_Account.new),
      windowTitleProvider.overrideWith((ref) => _Window(ref)),
      bookViewerProvider.overrideWith(
        (ref) => _Reading(ref, initial ?? BookViewerModel(book: chapters.first, pages: files)),
      ),
    ],
  );
  final dark = ThemeData.dark();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: scope,
      child: MaterialApp(
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: dark,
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
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: ThemesData(light: dark, dark: dark, child: child!),
          ),
        ),
        home: Scaffold(body: body),
      ),
    ),
  );
  await tester.pump();
  return scope;
}

void main() {
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('jms-reader-ui-');
    files = [for (var i = 0; i < 4; i++) (await File('${temp.path}/$i.png').writeAsBytes(kTransparentImage)).path];
    chapters = List.generate(240, _book);
    details = StateNotifierProvider((ref) => _Details(ref, chapters));
  });
  tearDown(() async {
    clearMemoryImageCache(temp.path);
    for (final path in files) {
      clearMemoryImageCache(path);
    }
    await temp.delete(recursive: true);
  });
  testWidgets('empty reader offers a localized retry and never builds two phantom pages', (tester) async {
    final scope = await _mount(
      tester,
      BookViewerScreen(provider: details),
      initial: BookViewerModel(book: chapters.first),
    );
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(PageView), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect((scope.read(bookViewerProvider.notifier) as _Reading).opens, ['book-0']);
    expect(tester.takeException(), isNull);
  });
  for (final rtl in [false, true]) {
    testWidgets('directional page turns honor reading order rtl=$rtl with and without visible controls', (
      tester,
    ) async {
      final scope = await _mount(tester, BookViewerScreen(provider: details, initialPage: 1), scale: 2);
      final settings = scope.read(bookViewerSettingsProvider.notifier);
      settings.initialize(
        BookViewerSettingsModel(readDirection: rtl ? ReadDirection.rightToLeft : ReadDirection.leftToRight),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.sendKeyEvent(rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump();
      expect(scope.read(bookViewerProvider).currentPage, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      final slider = tester.getRect(find.byType(JmsSlider));
      await tester.tapAt((rtl ? slider.centerLeft : slider.centerRight) + Offset(rtl ? 1 : -1, 0));
      await tester.pump();
      expect(scope.read(bookViewerProvider).currentPage, files.length);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('single page reader clamps resume, shares its cache and fits 200% at 320px', (tester) async {
    final scope = await _mount(
      tester,
      BookViewerScreen(provider: details, initialPage: 99),
      initial: BookViewerModel(book: chapters.first, pages: files.take(1).toList()),
      size: const Size(320, 640),
      scale: 2,
    );
    await tester.pump(const Duration(milliseconds: 280));
    expect(tester.takeException(), isNull);
    expect(find.byType(BookViewerReader), findsOneWidget);
    expect(scope.read(bookViewerProvider).currentPage, 1);
    expect(getMemoryImageCache(temp.path), isNotNull);
    expect(getMemoryImageCache(files.first), isNull);
  });
  testWidgets('a chapter change resets the old resume offset even with a slow new response', (tester) async {
    final scope = await _mount(tester, BookViewerScreen(provider: details, initialPage: 3));
    final reading = scope.read(bookViewerProvider.notifier) as _Reading;
    reading.show(BookViewerModel(book: chapters[1], loading: true));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(tester.takeException(), isNull);
    reading.show(BookViewerModel(book: chapters[1], pages: files.take(1).toList()));
    await tester.pump();
    await tester.pump();
    expect(reading.turns.where((page) => page > 1), hasLength(1));
    expect(scope.read(bookViewerProvider).currentPage, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('chapters use a lazy list and compare the selected book by stable ID', (tester) async {
    await _mount(
      tester,
      BookViewerChapters(provider: details),
      initial: BookViewerModel(book: _book(0), pages: files),
    );
    expect(tester.widget<ListView>(find.byType(ListView)).childrenDelegate, isA<SliverChildBuilderDelegate>());
    expect(find.byIcon(Icons.visibility_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('replacing a failed image resets its retry overlay and old dimensions', (tester) async {
    final gate = Completer<ImageInfo>();
    final first = _photo(1);
    final oldKey = photoImageProvider(files[1]);
    final cache = PaintingBinding.instance.imageCache;
    cache.putIfAbsent(oldKey, () => OneFrameImageStreamCompleter(gate.future), onError: (_, _) {});
    final image = ValueNotifier(first);
    addTearDown(image.dispose);
    await _mount(
      tester,
      ValueListenableBuilder(
        valueListenable: image,
        builder: (_, photo, _) => PhotoViewerPage(
          photo: photo,
          page: MediaPage(active: true, overlayVisible: true, onTap: () {}, onZoomChanged: null),
        ),
      ),
    );
    gate.completeError(const FormatException('malformed'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Retry'), findsOneWidget);
    image.value = _photo(2);
    await tester.pump();
    expect(find.text('Retry'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a mixed grid opening at B1 also reaches A0 when non-photo rows filled the first A page', (tester) async {
    final initial = [_photo(1), _photo(3)];
    final source = _GridPages(
      library: LibrarySearchModel(posters: [_book(0), _book(1), ...initial], lastIndices: const {'a': 2, 'b': 2}),
      rows: List.generate(4, _photo),
      limit: 4,
    );
    await _mount(tester, PhotoViewerScreen(items: initial, selected: 'p3', photoQueueSource: source));
    await tester.pump();
    final controls = tester.widget<PhotoViewerControls>(find.byType(PhotoViewerControls));
    expect(controls.photo.id, 'p3');
    expect(controls.totalPhotoCount, 4);
    expect(_displayedIds(tester), ['p1', 'p3', 'p0', 'p2']);
    expect(source.requests, [0]);
    expect(initial, hasLength(2));
  });

  testWidgets('a duplicate-only page cannot strand the next unseen image or inflate the album count', (tester) async {
    final initial = [_photo(0), _photo(1), _photo(3)];
    final source = _GridPages(
      library: LibrarySearchModel(posters: [_book(0), ...initial], lastIndices: const {'a': 2, 'b': 2}),
      rows: List.generate(6, _photo),
    );
    await _mount(tester, PhotoViewerScreen(items: initial, selected: 'p3', photoQueueSource: source));
    await tester.pump();
    expect(source.requests, [0, 2]);
    expect(_displayedIds(tester), ['p0', 'p1', 'p3', 'p2']);
    expect(tester.widget<PhotoViewerControls>(find.byType(PhotoViewerControls)).totalPhotoCount, 6);
  });

  testWidgets('a random grid does not share the viewer shuffle seed', (tester) async {
    final source = _GridPages(
      ids: const ['a'],
      library: const LibrarySearchModel(filters: LibraryFilterModel(sortingOption: SortingOptions.random)),
      rows: List.generate(4, _photo),
      limit: 4,
    );
    await _mount(tester, PhotoViewerScreen(items: [_photo(2), _photo(3)], photoQueueSource: source));
    await tester.pump();
    expect(_displayedIds(tester), ['p2', 'p3', 'p0', 'p1']);
    expect(source.requests, [0]);
  });

  testWidgets('a local grid edit invalidates stale folder offsets', (tester) async {
    final initial = List.generate(4, _photo);
    final source = _GridPages(
      library: LibrarySearchModel(posters: initial, lastIndices: const {'a': 3, 'b': 3}),
      rows: List.generate(6, _photo),
    );
    await _mount(tester, PhotoViewerScreen(items: initial, photoQueueSource: source));
    await tester.pump();
    expect(_displayedIds(tester), ['p0', 'p1', 'p2', 'p3', 'p4', 'p5']);
  });

  testWidgets('do not drain already seen pages while the user is far from the next page', (tester) async {
    final source = _GridPages(rows: List.generate(50, _photo));
    await _mount(tester, PhotoViewerScreen(items: List.generate(32, _photo), photoQueueSource: source));
    await tester.pump();
    expect(source.requests, [0]);
    expect(_displayedIds(tester), hasLength(32));
    expect(tester.widget<PhotoViewerControls>(find.byType(PhotoViewerControls)).totalPhotoCount, 50);
  });

  testWidgets('a server that repeats rows and keeps growing its total cannot cause endless requests', (tester) async {
    final source = _GridPages(rows: List.generate(2, _photo), repeatPage: true);
    await _mount(tester, PhotoViewerScreen(items: List.generate(2, _photo), photoQueueSource: source));
    await tester.pump();
    expect(source.requests, [0, 2]);
    expect(find.byTooltip('Retry'), findsOneWidget);
    expect(_displayedIds(tester), ['p0', 'p1']);
  });

  testWidgets('a shuffled album continues its own first page without fetching it twice', (tester) async {
    final source = _GridPages(shuffle: true, rows: List.generate(4, _photo));
    await _mount(tester, PhotoViewerScreen(items: [_photo(0), _photo(1)], photoQueueSource: source));
    await tester.pump();
    expect(source.requests, [2]);
    expect(_displayedIds(tester), ['p0', 'p1', 'p2', 'p3']);
  });

  testWidgets('known photo-only prefixes skip already fetched rounds even if a folder has ended', (tester) async {
    final initial = List.generate(4, _photo);
    final source = _GridPages(
      library: LibrarySearchModel(
        posters: initial,
        lastIndices: const {'a': 1, 'b': 3},
        libraryItemCounts: const {'a': 1, 'b': 5},
      ),
      rows: List.generate(6, _photo),
    );
    await _mount(tester, PhotoViewerScreen(items: initial, photoQueueSource: source));
    await tester.pump();
    expect(source.requests, [4]);
    expect(_displayedIds(tester), ['p0', 'p1', 'p2', 'p3', 'p4', 'p5']);
  });

  testWidgets('the viewer drops an old album and its in-flight page on sign out', (tester) async {
    final queue = _Queue();
    final scope = await _mount(tester, PhotoViewerScreen(items: [_photo(0)], photoQueueSource: queue));
    (scope.read(userProvider.notifier) as _Account).leave();
    queue.gate.complete((items: [_photo(1)], totalCount: 2));
    await tester.pump();
    await tester.pump();
    expect(find.byType(PhotoViewerControls), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('large album counter still fits narrow screens at 200 percent text', (tester) async {
    final queue = _Queue();
    await _mount(
      tester,
      PhotoViewerScreen(items: [_photo(0)], photoQueueSource: queue),
      size: const Size(320, 640),
      scale: 2,
    );
    queue.gate.complete((items: [_photo(1)], totalCount: 100000));
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('one image shows finite progress and a complete album does not queue a phantom page', (tester) async {
    await _mount(tester, PhotoViewerScreen(items: [_photo(0)]));
    expect(tester.widget<SquareProgressIndicator>(find.byType(SquareProgressIndicator).first).value, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an in-place album replacement ignores responses from the old source', (tester) async {
    final old = _Queue();
    final model = ValueNotifier(PhotoViewerScreen(items: [_photo(0)], photoQueueSource: old));
    addTearDown(model.dispose);
    await _mount(tester, ValueListenableBuilder(valueListenable: model, builder: (_, current, _) => current));
    model.value = PhotoViewerScreen(items: [_photo(1), _photo(2)], selected: 'p2');
    await tester.pump();
    old.gate.complete((items: [_photo(3)], totalCount: 2));
    await tester.pump();
    await tester.pump();
    final controls = tester.widget<PhotoViewerControls>(find.byType(PhotoViewerControls));
    expect(controls.photo.id, 'p2');
    expect(controls.itemCount, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading an album does not mutate its parent list and duplicate IDs do not occupy new pages', (
    tester,
  ) async {
    final source = _Queue();
    final initial = [_photo(1)];
    await _mount(tester, PhotoViewerScreen(items: initial, photoQueueSource: source));
    source.gate.complete((items: [_photo(1), _photo(2), _photo(2)], totalCount: 4));
    await tester.pump();
    await tester.pump();
    expect(initial, hasLength(1));
    expect(tester.widget<PhotoViewerControls>(find.byType(PhotoViewerControls)).itemCount, 2);
    expect(source.requests, [1]);
    expect(tester.takeException(), isNull);
  });
  testWidgets('leaving a photo before the server acknowledges a favourite has no side effects', (tester) async {
    final photos = [_photo(0)];
    final scope = await _mount(tester, PhotoViewerScreen(items: photos));
    final account = scope.read(userProvider.notifier) as _Account;
    await tester.tap(find.byIcon(IconsaxPlusLinear.heart).hitTestable().first);
    expect(account.favourites, ['p0']);
    await tester.pumpWidget(const SizedBox());
    account.gate.complete();
    await tester.pump();
    expect(photos.first.userData.isFavourite, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed pagination keeps the current image and offers a local retry', (tester) async {
    final queue = _Queue();
    await _mount(tester, PhotoViewerScreen(items: [_photo(0)], photoQueueSource: queue));
    queue.gate.completeError(const SocketException('offline'));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<PhotoViewerControls>(find.byType(PhotoViewerControls)).photo.id, 'p0');
    expect(find.byTooltip('Retry'), findsOneWidget);
  });
  testWidgets('an empty first fetch has one retry action after failure', (tester) async {
    final queue = _Queue();
    await _mount(tester, PhotoViewerScreen(items: const [], photoQueueSource: queue));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    queue.gate.completeError(const SocketException('offline'));
    await tester.pump();
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a delayed favourite belongs to the original photo even if the user advances', (tester) async {
    final initial = List.unmodifiable([_photo(1), _photo(2)]).cast<PhotoModel>();
    final scope = await _mount(tester, PhotoViewerScreen(items: initial));
    final account = scope.read(userProvider.notifier) as _Account;
    final favourite = find.byIcon(IconsaxPlusLinear.heart).hitTestable().first;
    await tester.tap(favourite);
    await tester.tap(favourite);
    final controls = tester.widget<PhotoViewerControls>(find.byType(PhotoViewerControls));
    controls.onNext();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(tester.widget<PhotoViewerControls>(find.byType(PhotoViewerControls)).photo.id, 'p2');
    account.gate.complete();
    await tester.pump();
    await tester.pump();
    expect(account.favourites, ['p1']);
    expect(tester.takeException(), isNull);
    final photos = tester.widget<MediaGestureViewer<PhotoModel>>(find.byType(MediaGestureViewer<PhotoModel>)).items;
    expect(photos.first.userData.isFavourite, isTrue);
    expect(photos.last.userData.isFavourite, isFalse);
    expect(initial.first.userData.isFavourite, isFalse);
  });
}
