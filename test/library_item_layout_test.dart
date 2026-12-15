import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:fladder/localization_delegates.dart';
import 'package:fladder/models/items/movie_model.dart';
import 'package:fladder/models/library_search/library_search_options.dart';
import 'package:fladder/models/settings/client_settings_model.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/screens/library_search/widgets/library_views.dart';
import 'package:fladder/screens/shared/media/components/poster_image.dart';
import 'package:fladder/screens/shared/media/poster_list_item.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/focus_provider.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _openLibrary(
  WidgetTester tester, {
  required LibraryViewTypes view,
  double posterSize = 1,
  Size? viewport,
}) async {
  final handheld = view == LibraryViewTypes.grid;
  const key = ValueKey('library');
  final size = viewport ?? (handheld ? const Size(1280, 800) : const Size(320, 568));
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final items = List.generate(
    30,
    (i) => MovieModel.fromBaseDto(
      dto.BaseItemDto(id: 'item-$i', name: '穿越海岸線的列車 $i', type: dto.BaseItemKind.movie, productionYear: 2026),
      null,
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        libraryViewTypeProvider.overrideWith((_) => view),
        classicInterfaceProvider.overrideWithValue(false),
        clientSettingsProvider.overrideWith((ref) {
          final notifier = ClientSettingsNotifier(ref);
          notifier.applyRestoredSettings(ClientSettingsModel.defaultModel().copyWith(posterSize: posterSize));
          return notifier;
        }),
      ],
      child: MaterialApp(
        localizationsDelegates: FladderLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(handheld ? 1 : 2)),
          child: AdaptiveLayout(
            data: AdaptiveLayoutModel(
              viewSize: handheld ? ViewSize.tablet : ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: handheld ? InputDevice.dPad : InputDevice.touch,
              controllerMode: handheld,
              platform: handheld ? TargetPlatform.linux : TargetPlatform.android,
              isDesktop: handheld,
              posterDefaults: const PosterDefaults(size: 280, ratio: .55),
              controller: const {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.fromLTRB(16, handheld ? 188 : 24, 16, 0),
            child: CustomScrollView(
              slivers: [LibraryViews(key: key, items: items, groupByType: GroupBy.none, contentWidth: size.width - 32)],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [.5, 1.0, 1.5]) {
    testWidgets('list fits double text size at poster scale $size', (tester) async {
      await _openLibrary(tester, view: LibraryViewTypes.list, posterSize: size);
      final first = find.byType(PosterListItem).first;
      final title = find.descendant(of: first, matching: find.text('穿越海岸線的列車 0'));
      final year = find.descendant(of: first, matching: find.text('2026'));
      final target = tester.getRect(find.descendant(of: first, matching: find.byType(FocusButton)));
      expect(tester.getRect(title).top, greaterThanOrEqualTo(target.top));
      expect(tester.getRect(year).bottom, lessThanOrEqualTo(target.bottom));
      expect(target.height, greaterThanOrEqualTo(48));
    });
  }

  testWidgets('masonry without artwork displays a single title at double text scale', (tester) async {
    await _openLibrary(tester, view: LibraryViewTypes.masonry);
    expect(find.text('穿越海岸線的列車 0'), findsOneWidget);
  });

  for (final (size, zoom, columns) in [
    (const Size(1280, 800), 1.0, 6),
    (const Size(1280, 800), 1.5, 4),
    (const Size(960, 540), 1.5, 5),
  ]) {
    testWidgets('controller reveals full grid cards at $size and poster scale $zoom', (tester) async {
      await _openLibrary(tester, view: LibraryViewTypes.grid, posterSize: zoom, viewport: size);
      final viewport = tester.getRect(find.byType(CustomScrollView));
      for (final (key, index) in [
        (LogicalKeyboardKey.arrowRight, 1),
        (LogicalKeyboardKey.arrowDown, 1 + columns),
        (LogicalKeyboardKey.arrowDown, 1 + 2 * columns),
        (LogicalKeyboardKey.arrowUp, 1 + columns),
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        final poster = FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<PosterImage>()!
            .poster;
        expect(poster.id, 'item-$index');
        final card = tester.getRect(find.byKey(Key(poster.id)));
        expect(card.top, greaterThanOrEqualTo(viewport.top - .1));
        expect(card.bottom, lessThanOrEqualTo(viewport.bottom + .1));
      }
    });
  }
}
