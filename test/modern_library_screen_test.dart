import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/providers/library_screen_provider.dart' as data;
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/home_screen.dart';
import 'package:jms/screens/library/library_screen.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _first = ViewModel.createEmpty('films', CollectionType.movies).copyWith(name: '電影');
final _second = ViewModel.createEmpty('nature', CollectionType.tvshows).copyWith(name: '自然紀實與長篇海洋探險系列');

class _Library extends data.LibraryScreen {
  Completer<void>? pendingSelection;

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

Future<ProviderContainer> _openLibrary(WidgetTester tester, {required bool classic}) async {
  tester.view.physicalSize = const Size(320, 740);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      data.libraryScreenProvider.overrideWith(_Library.new),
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
        builder: (_, _) => const Scaffold(body: LibraryScreen()),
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
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: AdaptiveLayout(
            data: AdaptiveLayoutModel(
              viewSize: ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.touch,
              isDesktop: false,
              platform: TargetPlatform.android,
              posterDefaults: const PosterDefaults(size: 240, ratio: .55),
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
              controller: {HomeTabs.library: scroll},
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
