import 'dart:collection';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transparent_image/transparent_image.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/season_model.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/items/season_details_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/screens/details_screens/season_detail_screen.dart';
import 'package:jms/screens/shared/media/episode_posters.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/horizontal_list.dart';

class _Backdrop extends ImageData {
  @override
  final imageProvider = MemoryImage(kTransparentImage);
}

class _NoDownloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel());
  @override
  Stream<SyncedItem?> watchItem(String id) => Stream.value(null);
  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Season extends SeasonDetailsNotifier {
  _Season(super.ref, SeasonModel data) {
    state = data;
  }
  @override
  Future<Response?> fetchDetails(String id) async => null;
}

EpisodeModel _entry(int n, {int season = 1, String series = 'series'}) => EpisodeModel.fromBaseDto(
  dto.BaseItemDto(
    id: '$series-$season-$n',
    name: '第 $n 集・合成素材',
    seriesId: series,
    seriesName: '連續劇',
    parentIndexNumber: season,
    indexNumber: n,
    type: dto.BaseItemKind.episode,
    locationType: dto.LocationType.filesystem,
  ),
  null,
);

SeasonModel _season(List<EpisodeModel> rows) => SeasonModel.fromBaseDto(
  const dto.BaseItemDto(
    id: 'season-1',
    name: '第一季',
    seriesName: '合成長篇測試',
    indexNumber: 1,
    seriesId: 'series',
    type: dto.BaseItemKind.season,
  ),
  null,
).copyWith(episodes: rows);

class _Reads extends ListBase<EpisodeModel> {
  _Reads(this.items);
  final List<EpisodeModel> items;
  int reads = 0;
  @override
  int get length => items.length;
  @override
  set length(int n) => throw UnsupportedError('frozen');
  @override
  EpisodeModel operator [](int i) {
    reads++;
    return items[i];
  }

  @override
  void operator []=(int i, EpisodeModel item) => throw UnsupportedError('frozen');
}

Future<void> _show(
  WidgetTester tester, {
  Size size = const Size(844, 390),
  bool dpad = false,
  double scale = 1,
  double topBarHeight = 0,
  SeasonModel? season,
  Widget? child,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        syncProvider.overrideWith((_) => _NoDownloads()),
        if (season != null) seasonDetailsProvider(season.id).overrideWith((ref) => _Season(ref, season)),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [locale],
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        builder: (context, child) => AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: dpad ? ViewSize.desktop : ViewSize.phone,
            layoutMode: LayoutMode.single,
            inputDevice: dpad ? InputDevice.dPad : InputDevice.touch,
            controllerMode: dpad,
            platform: TargetPlatform.android,
            isDesktop: false,
            posterDefaults: const PosterDefaults(size: 240, ratio: .55),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: topBarHeight,
            statusBarHeight: 0,
          ),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
        ),
        home: Scaffold(body: child ?? SeasonDetailScreen(item: season!)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Widget _posters(List<EpisodeModel> episodes, {EpisodeModel? selection, List<SeasonModel> seasons = const []}) =>
    SingleChildScrollView(
      child: EpisodePosters(
        label: '集數',
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        selectedEpisode: selection,
        episodes: episodes,
        seasons: seasons,
      ),
    );

Finder _episode(int number) =>
    find.byWidgetPredicate((widget) => widget is EpisodePoster && widget.episode.episode == number);
Finder get _scroll =>
    find.byWidgetPredicate((widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down).first;
FocusNode _focus(WidgetTester tester, int number) => tester
    .state<FocusButtonState>(find.descendant(of: _episode(number), matching: find.byType(FocusButton)).first)
    .focusNode;

void main() {
  testWidgets('a compact television with a navigation bar fits a season backdrop', (tester) async {
    final season = _season([_entry(1)]).copyWith(parentImages: ImagesData(backDrop: [_Backdrop()]));
    await _show(tester, size: const Size(854, 480), dpad: true, season: season, topBarHeight: 55);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(_episode(1), 160, scrollable: _scroll);
    await tester.pumpAndSettle();
    expect(_episode(1), findsOneWidget);
  });

  testWidgets('a 240-episode season builds only nearby cards and keeps its last episode reachable', (tester) async {
    final season = _season(List.generate(240, (i) => _entry(i + 1)));
    await _show(tester, season: season);
    final count = find.byType(EpisodePoster, skipOffstage: false).evaluate().length;
    debugPrint('season grid initial cards = $count');
    expect(tester.takeException(), isNull);
    expect(count, lessThan(24));
    final scroll = tester.state<ScrollableState>(_scroll);
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(_episode(240), findsOneWidget);
    expect(find.byType(EpisodePoster, skipOffstage: false).evaluate().length, lessThan(24));
  });

  testWidgets('a one-episode season keeps a normal tile width on a wide screen', (tester) async {
    await _show(tester, size: const Size(960, 540), dpad: true, season: _season([_entry(1)]));
    await tester.scrollUntilVisible(_episode(1), 160, scrollable: _scroll);
    await tester.pumpAndSettle();
    expect(tester.getSize(_episode(1)).width, lessThan(450));
    expect(tester.takeException(), isNull);
  });

  testWidgets('season selectors use local labels and reflow at 200 percent in a narrow layout', (tester) async {
    final season = _season(List.generate(48, (i) => _entry(i + 1)));
    await _show(tester, size: const Size(320, 640), scale: 2, season: season);
    expect(tester.takeException(), isNull);
    expect(find.text('清單'), findsOneWidget);
    await tester.ensureVisible(find.text('清單'));
    await tester.tap(find.text('清單'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(_episode(1), 160, scrollable: _scroll);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(EpisodePoster, skipOffstage: false).evaluate().length, lessThan(12));
  });

  testWidgets('D-pad crosses initially unbuilt rows and restores the focused card after Back', (tester) async {
    final season = _season(List.generate(160, (i) => _entry(i + 1)));
    await _show(tester, size: const Size(960, 540), dpad: true, season: season);
    await tester.scrollUntilVisible(_episode(1), 180, scrollable: _scroll);
    await tester.pumpAndSettle();
    _focus(tester, 1).requestFocus();
    await tester.pumpAndSettle();
    final initial = tester.widgetList<EpisodePoster>(find.byType(EpisodePoster)).map((p) => p.episode.episode).toList();
    for (var i = 0; i < 9; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    final target = FocusManager.instance.primaryFocus!;
    final poster = target.context!.findAncestorWidgetOfExactType<EpisodePoster>()!;
    expect(_episode(poster.episode.episode).hitTestable(), findsOneWidget);
    Navigator.of(target.context!).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('返回測試'))));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(target));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EpisodePoster>()?.episode.episode,
      lessThan(poster.episode.episode),
    );
    expect(initial, isNot(contains(poster.episode.episode)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow season selector keeps a long localized title inside its own row', (tester) async {
    final rows = [_entry(1), _entry(2), _entry(1, season: 2)];
    await _show(
      tester,
      size: const Size(320, 640),
      scale: 2,
      child: _posters(rows, seasons: [_season(rows).copyWith(name: '第一季・長篇故事的開端與改編特別篇')]),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('集數'), findsOneWidget);
    expect(find.text('第一季・長篇故事的開端與改編特別篇'), findsOneWidget);
  });

  testWidgets('long season names and the D-pad remain usable at 200 percent in landscape', (tester) async {
    final rows = [_entry(1), _entry(2), _entry(1, season: 2)];
    await _show(
      tester,
      size: const Size(844, 390),
      scale: 2,
      dpad: true,
      child: _posters(rows, seasons: [_season(rows).copyWith(name: '第一季・長篇故事的開端與改編特別篇')]),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('第一季・長篇故事的開端與改編特別篇'), findsOneWidget);
  });

  testWidgets('a large episode strip bounds source passes and reuses the season index', (tester) async {
    final items = _Reads(List.generate(1600, (i) => _entry(i + 1, season: i ~/ 80 + 1)));
    final pulse = ValueNotifier<int>(0);
    addTearDown(pulse.dispose);
    await _show(
      tester,
      child: ValueListenableBuilder(valueListenable: pulse, builder: (_, _, _) => _posters(items)),
    );
    final initial = items.reads;
    items.reads = 0;
    for (var i = 0; i < 5; i++) {
      pulse.value++;
      await tester.pump();
    }
    debugPrint('episode strip source visits = $initial + ${items.reads} for five updates');
    expect(tester.takeException(), isNull);
    expect(initial, lessThanOrEqualTo(3 * items.length + 8));
    expect(items.reads, lessThan(40));
  });

  testWidgets('the strip opens at an explicitly selected episode and resets stale season indices', (tester) async {
    final rows = ValueNotifier([_entry(1), _entry(2), _entry(1, season: 2), _entry(2, season: 2)]);
    addTearDown(rows.dispose);
    await _show(
      tester,
      child: ValueListenableBuilder(
        valueListenable: rows,
        builder: (_, items, _) => _posters(items, selection: items.last),
      ),
    );
    HorizontalList<EpisodeModel> strip() =>
        tester.widget<HorizontalList<EpisodeModel>>(find.byWidgetPredicate((w) => w is HorizontalList));
    final first = strip();
    rows.value = [_entry(1, season: 3), _entry(2, season: 3)];
    await tester.pumpAndSettle();
    expect(strip().items.map((e) => e.season), [3, 3]);
    expect(first.items.map((e) => e.season), [2, 2]);
    expect(first.startIndex, 1);
    expect(tester.takeException(), isNull);
  });
}
