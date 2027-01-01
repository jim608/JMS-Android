import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/recommended_model.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/providers/favourites_provider.dart';
import 'package:jms/providers/library_screen_provider.dart' as data;
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/favourites/favourites_screen.dart';
import 'package:jms/screens/home_screen.dart';
import 'package:jms/screens/library/library_screen.dart';
import 'package:jms/screens/shared/media/components/poster_image.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _first = ViewModel.createEmpty('films', CollectionType.movies).copyWith(name: '電影');
final _second = ViewModel.createEmpty('nature', CollectionType.tvshows).copyWith(name: '自然紀實與長篇海洋探險系列');

List<MovieModel> _films(String row) => List.generate(
      9,
      (index) => MovieModel.fromBaseDto(dto.BaseItemDto(id: '$row-$index', name: '影片 $index', productionYear: 2026), null),
    );

class _Favourites extends FavouritesNotifier {
  _Favourites(super.ref) {
    state = state.copyWith(favourites: {FladderItemType.movie: _films('saved')});
  }

  @override
  Future<void> fetchFavourites() async {}
}

class _Library extends data.LibraryScreen {
  Completer<void>? pendingSelection;

  void showFilmRows() {
    state = state.copyWith(
      viewType: data.LibraryViewType.values.toSet(),
      recommendations: [
        RecommendedModel(name: const Continue(), posters: _films('resume')),
        RecommendedModel(name: const Latest(), posters: _films('latest')),
        RecommendedModel(name: const NextUp(), posters: _films('next')),
      ],
      favourites: _films('saved'),
      genres: [RecommendedModel(name: const Other('劇情'), posters: _films('genre'))],
    );
  }

  @override
  data.LibraryScreenModel build() => data.LibraryScreenModel(views: [_first, _second], selectedViewModel: _first);

  @override
  Future<void> fetchAllLibraries({bool refreshViews = false}) async {}

  @override
  Future<void> selectLibrary(ViewModel viewModel) async {
    state = state.copyWith(selectedViewModel: viewModel);
    await pendingSelection?.future;
  }
}

Future<ProviderContainer> _openLibrary(
  WidgetTester tester, {
  required bool classic,
  bool desktop = false,
  bool favourites = false,
}) async {
  tester.view.physicalSize = desktop ? const Size(2560, 1392) : const Size(320, 740);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      data.libraryScreenProvider.overrideWith(_Library.new),
      if (favourites) favouritesProvider.overrideWith(_Favourites.new),
      hasNewUpdateProvider.overrideWithValue(false),
      classicInterfaceProvider.overrideWithValue(classic),
    ],
  );
  final scroll = ScrollController();
  final router = RootStackRouter.build(
    routes: [
      NamedRouteDef(
        name: LibraryRoute.name,
        path: '/',
        builder: (_, _) => Scaffold(body: favourites ? const FavouritesScreen() : const LibraryScreen()),
      ),
      NamedRouteDef(
        name: LibrarySearchRoute.name,
        path: '/search',
        builder: (_, route) => Text(route.argsAs<LibrarySearchRouteArgs>().parentId!.single),
      ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    scroll.dispose();
    container.dispose();
  });
  const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router.config(),
        locale: locale,
        supportedLocales: const [locale],
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(desktop ? 1 : 2)),
          child: AdaptiveLayout(
            data: AdaptiveLayoutModel(
              viewSize: desktop ? ViewSize.desktop : ViewSize.phone,
              layoutMode: desktop ? LayoutMode.dual : LayoutMode.single,
              inputDevice: desktop ? InputDevice.pointer : InputDevice.touch,
              isDesktop: desktop,
              platform: desktop ? TargetPlatform.windows : TargetPlatform.android,
              posterDefaults: const PosterDefaults(size: 240, ratio: .55),
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
              controller: {(favourites ? HomeTabs.favorites : HomeTabs.library): scroll},
            ),
            child: child!,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  for (final favourites in [false, true]) {
    testWidgets('desktop video rows share the home gutters and six columns, favourites=$favourites', (tester) async {
      final container = await _openLibrary(tester, classic: false, desktop: true, favourites: favourites);
      if (!favourites) {
        (container.read(data.libraryScreenProvider.notifier) as _Library).showFilmRows();
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: find.byType(LibraryRow), matching: find.byIcon(Icons.circle)),
          findsNothing,
          reason: 'all library choices already fit',
        );
      }
      final scrollable = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
      final inset = JmsCinematicStyle.contentInset(2560);
      for (final row in favourites ? ['saved'] : ['resume', 'latest', 'next', 'saved', 'genre']) {
        final first = find.byKey(Key('$row-0'));
        await tester.scrollUntilVisible(first, 290, scrollable: scrollable, maxScrolls: 10);
        await tester.pumpAndSettle();
        Rect art(int index) => tester.getRect(
              find.descendant(of: find.byKey(Key('$row-$index')), matching: find.byType(PosterImage)),
            );
        expect(art(0).left, closeTo(inset, .1), reason: row);
        expect(art(0).size.aspectRatio, closeTo(16 / 9, .001), reason: row);
        expect(art(5).right, closeTo(2560 - inset, .1), reason: row);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a second library tap takes effect before the previous load finishes', (tester) async {
    final container = await _openLibrary(tester, classic: false);
    final library = container.read(data.libraryScreenProvider.notifier) as _Library;
    final pending = Completer<void>();
    library.pendingSelection = pending;
    final second = find.byKey(Key(_second.id));
    await tester.ensureVisible(second);
    await tester.pumpAndSettle();
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(container.read(data.libraryScreenProvider).selectedViewModel, same(_second));

    library.pendingSelection = null;
    final first = find.byKey(Key(_first.id));
    await tester.ensureVisible(first);
    await tester.pumpAndSettle();
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(container.read(data.libraryScreenProvider).selectedViewModel, same(_first));
    pending.complete();
    await tester.pumpAndSettle();
    expect(container.read(data.libraryScreenProvider).selectedViewModel, same(_first));
  });

  testWidgets('classic library keeps long names within the card at double text size', (tester) async {
    final container = await _openLibrary(tester, classic: true);
    final card = find.byKey(Key(_second.id));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(container.read(data.libraryScreenProvider).selectedViewModel, same(_second));
    expect(tester.getSize(find.text(_second.name)).width, lessThanOrEqualTo(tester.getSize(card).width));
    final strings = tester.element(card).localized;
    final search = find.ancestor(
      of: find.text('${strings.search} ${_second.name}'),
      matching: find.bySubtype<FilledButton>(),
    );
    expect(tester.getSize(search).width, lessThanOrEqualTo(320));
    expect(tester.getSize(search).height, greaterThanOrEqualTo(kMinInteractiveDimension));
    expect(find.byTooltip(strings.scanLibrary).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow library keeps search and tools visible and uses the selected library', (tester) async {
    final container = await _openLibrary(tester, classic: false);
    final strings = tester.element(find.byType(LibraryScreen)).localized;
    final filters = find.byTooltip(strings.filter(2));
    expect(filters.hitTestable(), findsOneWidget);
    expect(find.byTooltip(strings.scanLibrary).hitTestable(), findsOneWidget);
    expect(find.text(_second.name), findsOneWidget);
    await tester.tap(filters);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<data.LibraryViewType>, strings.genre(2)));
    await tester.pumpAndSettle();
    expect(container.read(data.libraryScreenProvider).viewType, contains(data.LibraryViewType.genres));
    await tester.ensureVisible(find.byKey(Key(_second.id)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(_second.id)));
    await tester.pumpAndSettle();
    expect(container.read(data.libraryScreenProvider).selectedViewModel, same(_second));
    final node = tester.semantics.simulatedAccessibilityTraversal().singleWhere((node) => node.label == _second.name);
    expect(node.getSemanticsData().flagsCollection.isSelected.toBoolOrNull(), true);
    final search = find.text('${strings.search} ${_second.name}');
    expect(search.hitTestable(), findsOneWidget);
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(find.text(_second.id), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
