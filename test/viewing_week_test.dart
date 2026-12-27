import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart' show offlineStateProvider;
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/widgets/shared/viewing_week.dart';

class _Api extends JellyApi {
  @override
  JellyService build() => _Episodes();
}

class _Episodes implements JellyService {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #showsSeriesIdEpisodesGet ||
        invocation.namedArguments[#seriesId] != 'a' ||
        invocation.namedArguments[#enableUserData] != true ||
        invocation.namedArguments[#enableImages] != false ||
        invocation.namedArguments[#allowOfflineFallback] != false) {
      throw StateError('Expected a scoped, lightweight online episode request');
    }
    return Future.value(
      Response(
        http.Response('', 200),
        dto.BaseItemDtoQueryResult(
          items: [
            dto.BaseItemDto(
              id: 'e1',
              seriesId: 'a',
              seriesName: 'Winter',
              locationType: dto.LocationType.filesystem,
              indexNumber: 1,
              premiereDate: DateTime.utc(2026, 12, 28),
              runTimeTicks: 1000,
              userData: const dto.UserItemDataDto(playbackPositionTicks: 386),
            ),
            dto.BaseItemDto(
              id: 'e2',
              seriesId: 'a',
              seriesName: 'Winter',
              locationType: dto.LocationType.filesystem,
              indexNumber: 2,
              premiereDate: DateTime.utc(2026, 12, 28),
              userData: const dto.UserItemDataDto(played: true, playedPercentage: 100),
            ),
            dto.BaseItemDto(
              id: 'e3',
              seriesId: 'a',
              seriesName: 'Winter',
              locationType: dto.LocationType.virtual,
              indexNumber: 3,
              premiereDate: DateTime.utc(2027, 1, 3),
              airTime: '8:35 PM',
            ),
          ],
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late SeriesTracker tracker;
  final now = DateTime(2026, 12, 30, 12);
  final opened = <String>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = FollowStore(prefs, 'follow');
    await store.toggle('a');
    container = ProviderContainer(
      overrides: [
        jellyApiProvider.overrideWith(_Api.new),
        offlineStateProvider.overrideWithValue(false),
        seriesTrackerProvider.overrideWith((ref) => SeriesTracker(ref, store)),
      ],
    );
    addTearDown(container.dispose);
    tracker = container.read(seriesTrackerProvider)!;
    opened.clear();
  });

  test('date-only server values stay on their calendar day, explicit times remain distinct', () {
    final day = DateTime.utc(2026, 12, 31);
    for (final air in [null, '', '25:15', '10:71', '00:00 pm', 'no date']) {
      expect(FollowEpisode.broadcast(day, air), (date: DateTime(2026, 12, 31), timed: false));
    }
    expect(FollowEpisode.broadcast(null, '10:30'), (date: null, timed: false));
    expect(FollowEpisode.broadcast(day, '12:00 AM'), (date: DateTime(2026, 12, 31), timed: true));
    expect(FollowEpisode.broadcast(day, '12:05 PM'), (date: DateTime(2026, 12, 31, 12, 5), timed: true));
    expect(FollowEpisode.broadcast(day, '22:15:00'), (date: DateTime(2026, 12, 31, 22, 15), timed: true));
    final instant = DateTime.utc(2026, 12, 31, 23, 50);
    expect(FollowEpisode.broadcast(instant, null), (date: instant.toLocal(), timed: true));
  });

  test('tracker reads progress, played and virtual episode air time from the same response', () async {
    await tracker.refresh(all: true);
    expect(tracker.failures, isEmpty);
    final episodes = tracker.calendars['a']!.entries;
    expect(episodes.first.progress, closeTo(38.6, .01));
    expect(episodes.first.hasAirTime, isFalse);
    expect(episodes[1].played, isTrue);
    expect(episodes.last.available, isFalse);
    expect(episodes.last.hasAirTime, isTrue);
    expect(episodes.last.date, DateTime(2027, 1, 3, 20, 35));
  });

  Future<void> mount(
    WidgetTester tester, {
    double width = 288,
    bool zh = false,
    bool loading = false,
    bool uncertain = false,
  }) async {
    tester.view.physicalSize = Size(width, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tracker.names['a'] = 'Winter';
    tracker.calendars['a'] = FollowCalendar([
      FollowEpisode('a', '4', 1, 4, 4, DateTime(2027, 1, 3, 21), false, 'Finale', hasAirTime: true),
      FollowEpisode('a', '2', 1, 2, 3, DateTime(2026, 12, 30), true, 'Double bill', progress: 53.8),
      FollowEpisode('a', '1', 1, 1, 1, DateTime(2026, 12, 28), true, 'Pilot', played: true),
      FollowEpisode('a', '5', 2, 1, 1, DateTime(2027, 1, 4), false, 'Next season'),
      if (uncertain)
        FollowEpisode('a', '6', 1, 6, 6, DateTime(2026, 12, 29), false, 'Unconfirmed', availabilityKnown: false),
      const FollowEpisode('a', 'none', 2, 2, 2, null, false, 'Undated'),
    ]);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: zh ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant') : const Locale('en'),
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: ViewingWeek(tracker: tracker, now: now, loading: loading, onOpen: opened.add),
            ),
          ),
        ),
      ),
    );
    if (!loading) await tester.pumpAndSettle();
  }

  testWidgets('a missing location shows the series instead of playing or reporting a gap', (tester) async {
    await mount(tester, width: 390, zh: true, uncertain: true);
    expect(find.text('上架狀態未確認'), findsOneWidget);
    expect(find.text('可看 · 2'), findsOneWidget);
    await tester.tap(find.text('Unconfirmed'));
    expect(opened, ['a']);
    await tester.tap(find.text('可看 · 2'));
    await tester.pumpAndSettle();
    expect(find.text('Unconfirmed'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact agenda groups the week, filters a day and opens only available episode IDs', (tester) async {
    await mount(tester);
    expect(find.text('2026/12/28 – 2027/1/3'), findsOneWidget);
    expect(find.text('Watched'), findsOneWidget);
    expect(find.text('53% watched'), findsOneWidget);
    expect(find.text('2 eps'), findsOneWidget);
    expect(find.text('S1 · E2–3'), findsOneWidget);
    expect(find.text('Next season'), findsNothing);
    expect(find.text('Undated'), findsNothing);
    expect(find.text('9:00 PM'), findsOneWidget);
    expect(find.text('12:00 AM'), findsNothing);
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('Pilot'), findsNothing);
    await tester.tap(find.text('Double bill'));
    await tester.tap(find.text('Sun'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finale'));
    expect(opened, ['2', 'a']);
    await tester.tap(find.text('Thu'));
    await tester.pumpAndSettle();
    expect(find.text('No episodes scheduled on this day'), findsOneWidget);
    await tester.tap(find.text('Show full week'));
    await tester.pumpAndSettle();
    expect(find.text('Pilot'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0]) {
    testWidgets('the week range offers seven large day targets without hiding the overview at $width', (tester) async {
      // Allow for the hub insets on either side of the seven compact day tiles.
      await mount(tester, width: width - 40, zh: true);
      for (final day in ['28', '29', '30', '31', '1', '2', '3']) {
        expect(find.text(day).hitTestable(), findsOneWidget);
      }
      final range = find.byTooltip('選擇日期');
      expect(range, findsOneWidget);
      expect(tester.getSize(range).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(range);
      await tester.pumpAndSettle();
      final days = find.byType(PopupMenuItem<int>);
      expect(days, findsNWidgets(7));
      for (var i = 0; i < 7; i++) {
        expect(tester.getSize(days.at(i)).shortestSide, greaterThanOrEqualTo(48));
      }
      await tester.tap(days.last);
      await tester.pumpAndSettle();
      expect(find.text('今天'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.text('Pilot'), findsNothing);
      expect(find.text('Finale'), findsOneWidget);
      await tester.tap(find.text('繼續看 · 2'));
      await tester.pumpAndSettle();
      expect(find.text('沒有符合的集數'), findsOneWidget);
      await tester.tap(find.text('顯示整週'));
      await tester.pumpAndSettle();
      expect(find.text('Double bill'), findsOneWidget);
      expect(find.text('Pilot'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('keyboard selection from the week range restores focus and keeps day shortcuts', (tester) async {
    await mount(tester, width: 320);
    final range = find.text('2026/12/28 – 2027/1/3');
    final focus = Focus.of(tester.element(range));
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final days = find.byType(PopupMenuItem<int>);
    expect(days, findsNWidgets(7));
    final monday = find.descendant(of: days.first, matching: find.byType(Text)).first;
    Focus.of(tester.element(monday)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('No episodes scheduled on this day'), findsOneWidget);
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('Double bill'), findsOneWidget);
    expect(find.text('Finale'), findsNothing);
    await tester.tap(find.byTooltip('Back to this week'));
    await tester.pumpAndSettle();
    expect(find.text('Finale'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('previous, next and this week move across the year without assigning phantom times', (tester) async {
    await mount(tester, width: 236);
    await tester.tap(find.byTooltip('Next week'));
    await tester.pumpAndSettle();
    expect(find.text('Next season'), findsOneWidget);
    expect(find.text('Upcoming'), findsOneWidget);
    expect(find.text('12:00 AM'), findsNothing);
    await tester.tap(find.byTooltip('Back to this week'));
    await tester.pumpAndSettle();
    expect(find.text('Pilot'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous week'));
    await tester.pumpAndSettle();
    expect(find.text('No episodes scheduled this week'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ready and resume filters preserve day, show episode counts and can be cleared', (tester) async {
    await mount(tester, width: 320);
    await tester.tap(find.text('Ready · 2'));
    await tester.pumpAndSettle();
    expect(find.text('Pilot'), findsNothing);
    expect(find.text('Double bill'), findsOneWidget);
    expect(find.text('Finale'), findsNothing);
    expect(find.byIcon(Icons.play_circle_outline), findsOneWidget);
    await tester.tap(find.text('Sun'));
    await tester.pumpAndSettle();
    expect(find.text('No matching episodes'), findsOneWidget);
    await tester.tap(find.text('Clear filter'));
    await tester.pumpAndSettle();
    expect(find.text('Double bill'), findsNothing);
    expect(find.text('Finale'), findsOneWidget);
    await tester.tap(find.text('Show full week'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume · 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Double bill'));
    expect(opened, ['2']);
    expect(find.text('Pilot'), findsNothing);
    await tester.tap(find.byTooltip('Next week'));
    await tester.pumpAndSettle();
    expect(find.text('No matching episodes'), findsOneWidget);
    await tester.tap(find.text('Clear filter'));
    await tester.pumpAndSettle();
    expect(find.text('Upcoming'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('incremental schedule refresh keeps focus on the selected episode at $width', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> update(int count) async {
        tracker.calendars['a'] = FollowCalendar([
          if (count > 1) FollowEpisode('a', 'early', 1, 1, 1, DateTime(2026, 12, 28, 18), true, 'Early'),
          if (count > 0) FollowEpisode('a', 'late', 1, 2, 2, DateTime(2026, 12, 28, 21), true, 'Late'),
        ]);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: ViewingWeek(tracker: tracker, now: now, loading: false, onOpen: opened.add),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await update(1);
      final focus = Focus.of(tester.element(find.text('Late')));
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(focus.hasPrimaryFocus, isTrue);
      await update(2);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened, ['late']);
      expect(Focus.of(tester.element(find.text('Late'))).hasPrimaryFocus, isTrue);
      await update(1);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened, ['late', 'late']);
      await update(0);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened, ['late', 'late']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a long agenda builds visible cards and keeps the last playable', (tester) async {
    await mount(tester, width: 390);
    tracker.calendars['a'] = FollowCalendar([
      for (int i = 1; i <= 120; i++) FollowEpisode('a', 'batch-$i', 1, i, i, DateTime(2026, 12, 30), true, 'Sample $i'),
    ]);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: ViewingWeek(tracker: tracker, now: now, loading: false, onOpen: opened.add),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sample 1'), findsOneWidget);
    expect(find.text('Sample 120'), findsNothing);
    expect(find.text('Available').evaluate().length, lessThan(16));
    await tester.scrollUntilVisible(find.text('Sample 120'), 500, maxScrolls: 60);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample 120'));
    expect(opened, ['batch-120']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing response does not look like an empty schedule', (tester) async {
    await tracker.store.toggle('offline');
    await mount(tester);
    await tester.tap(find.byTooltip('Previous week'));
    await tester.pumpAndSettle();
    expect(find.textContaining('schedule may be incomplete'), findsOneWidget);
    expect(find.text('No episodes scheduled this week'), findsNothing);
  });

  testWidgets('desktop places Monday through Sunday in separate columns in Traditional Chinese', (tester) async {
    await mount(tester, width: 1080, zh: true);
    expect(find.text('已觀看'), findsOneWidget);
    expect(find.text('看到 53%'), findsOneWidget);
    expect(find.text('今天'), findsOneWidget);
    final monday = tester.getTopLeft(find.text('Pilot'));
    final sunday = tester.getTopLeft(find.text('Finale'));
    expect(monday.dx, lessThan(144));
    expect(sunday.dx, greaterThan(900));
    expect(monday.dy, sunday.dy);
    expect(tester.takeException(), isNull);
  });
}
