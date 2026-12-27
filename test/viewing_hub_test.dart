import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/providers/viewing_history_provider.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/widgets/shared/viewing_hub.dart';

void main() {
  group('following navigation', () {
    final account = StateProvider((_) => 'one');
    late ProviderContainer scope;
    late _Lookup service;

    Future<void> open(WidgetTester tester, {Map<String, String> names = const {'A': 'Show A', 'B': 'Show B'}}) async {
      tester.view.physicalSize = const Size(1280, 980);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'one': <String>['A', 'B'],
      });
      final prefs = await SharedPreferences.getInstance();
      service = _Lookup();
      scope = ProviderContainer(
        overrides: [
          jellyApiProvider.overrideWith(() => _Api(service)),
          viewingHistoryProvider.overrideWith((_) async => null),
          viewingActivityProvider.overrideWith((ref) => ViewingActivity(prefs, 'log.${ref.watch(account)}')),
          seriesTrackerProvider.overrideWith(
            (ref) => _Demo(ref, FollowStore(prefs, ref.watch(account)))
              ..names.addAll(names)
              ..calendars['A'] = const FollowCalendar([
                FollowEpisode('A', 'one', 1, 1, 1, null, true, 'Start'),
                FollowEpisode('A', 'three', 1, 3, 3, null, true, 'End'),
              ])
              ..calendars['B'] = const FollowCalendar([]),
          ),
        ],
      );
      addTearDown(scope.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(onPressed: () => showViewingHub(c), child: const Text('Open')),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    Future<void> press(WidgetTester tester, String text) async {
      await tester.tap(find.text(text).hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> unrelated(WidgetTester tester) async {
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(ViewingHub)),
          builder: (_) => const AlertDialog(title: Text('Other dialog')),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final title in ['', 'Remake']) {
      testWidgets('unfollowing an ambiguous "$title" row needs an explicit choice for that series', (tester) async {
        await open(tester, names: {'A': title, 'B': title});
        final tracker = scope.read(seriesTrackerProvider)!;
        final unfollow = find.byTooltip('Unfollow series').last;
        await tester.ensureVisible(unfollow);
        await tester.tap(unfollow);
        await tester.pumpAndSettle();
        expect(tracker.store.ids, ['A', 'B']);
        expect(find.textContaining('Jellyfin ID · B'), findsOneWidget);
        expect(find.text('Keep following'), findsOneWidget);
        await press(tester, 'Keep following');
        expect(tracker.store.ids, ['A', 'B']);
        await tester.tap(unfollow);
        await tester.pumpAndSettle();
        await press(tester, 'Unfollow series');
        expect(tracker.store.ids, ['A']);
        expect(service.requests, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('changing account cancels an unidentified series confirmation', (tester) async {
      await open(tester, names: const {});
      final previous = scope.read(seriesTrackerProvider)!;
      expect(find.textContaining('Followed series · A'), findsOneWidget);
      expect(find.textContaining('Followed series · B'), findsOneWidget);
      await tester.tap(find.byTooltip('Unfollow series').first);
      await tester.pumpAndSettle();
      expect(find.text('Keep following'), findsOneWidget);
      scope.read(account.notifier).state = 'two';
      await tester.pumpAndSettle();
      expect(find.text('Keep following'), findsNothing);
      expect(previous.store.ids, ['A', 'B']);
      expect(service.requests, isEmpty);
    });

    testWidgets('a single clearly named series can still be unfollowed directly', (tester) async {
      await open(tester);
      final tracker = scope.read(seriesTrackerProvider)!;
      await tester.tap(find.byTooltip('Unfollow series').first);
      await tester.pumpAndSettle();
      expect(find.text('Keep following'), findsNothing);
      expect(tracker.store.ids, ['B']);
      expect(service.requests, isEmpty);
    });

    testWidgets('a denied lookup with an item cannot open the episode', (tester) async {
      await open(tester);
      service.status = 403;
      await press(tester, 'Show A');
      service.gates.single.complete();
      await tester.pumpAndSettle();
      expect(service.opened, isEmpty);
      expect(find.byType(ViewingHub), findsOneWidget);
    });

    testWidgets('repeated taps share one lookup and open once', (tester) async {
      await open(tester);
      for (var i = 0; i < 3; i++) {
        await press(tester, 'Show A');
      }
      expect(service.requests, ['A']);
      service.gates.single.complete();
      await tester.pumpAndSettle();
      expect(service.opened, ['A']);
      expect(find.byType(ViewingHub), findsNothing);
      expect(find.text('Open'), findsOneWidget);
    });

    testWidgets('failure releases the same item for another attempt', (tester) async {
      await open(tester);
      await press(tester, 'Show A');
      service.gates.single.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.byType(ViewingHub), findsOneWidget);
      await press(tester, 'Show A');
      expect(service.requests, ['A', 'A']);
      service.gates.last.complete();
      await tester.pumpAndSettle();
      expect(service.opened, ['A']);
    });

    testWidgets('a return to the same account cannot reactivate its previous selection', (tester) async {
      await open(tester);
      await press(tester, 'Show A');
      for (final id in ['two', 'one']) {
        scope.read(account.notifier).state = id;
        await tester.pumpAndSettle();
      }
      service.gates.single.complete();
      await tester.pumpAndSettle();
      expect(service.opened, isEmpty);
      await press(tester, 'Show A');
      service.gates.last.complete();
      await tester.pumpAndSettle();
      expect(service.opened, ['A']);
    });

    testWidgets('switching accounts withdraws a pending local statistics deletion', (tester) async {
      await open(tester);
      final first = scope.read(viewingActivityProvider)!;
      first.years[2026] = ViewingYear()..record(12, 100, []);
      await press(tester, 'Viewing stats');
      await press(tester, 'Clear local statistics');
      expect(find.text('Clear'), findsOneWidget);
      scope.read(account.notifier).state = 'two';
      await tester.pumpAndSettle();
      expect(find.text('Clear'), findsNothing);
      expect(first.years[2026]!.total, 100);
      expect(find.byType(ViewingHub), findsOneWidget);
    });

    testWidgets('A B A keeps only the most recent selection', (tester) async {
      await open(tester);
      for (final id in ['A', 'B', 'A']) {
        await press(tester, 'Show $id');
      }
      expect(service.requests, ['A', 'B', 'A']);
      for (final gate in service.gates.take(2)) {
        gate.complete();
        await tester.pumpAndSettle();
        expect(service.opened, isEmpty);
      }
      service.gates.last.complete();
      await tester.pumpAndSettle();
      expect(service.opened, ['A']);
    });

    testWidgets('switching tabs and back cancels the old selection and permits a retry', (tester) async {
      await open(tester);
      await press(tester, 'Show A');
      await press(tester, 'Viewing stats');
      await press(tester, 'Following');
      service.gates.single.complete();
      await tester.pumpAndSettle();
      expect(service.opened, isEmpty);
      await press(tester, 'Show A');
      service.gates.last.complete();
      await tester.pumpAndSettle();
      expect(service.opened, ['A']);
    });

    testWidgets('a late response cannot dismiss another dialog', (tester) async {
      await open(tester);
      await press(tester, 'Show A');
      await unrelated(tester);
      service.gates.single.complete();
      await tester.pumpAndSettle();
      expect(find.text('Other dialog'), findsOneWidget);
      expect(service.opened, isEmpty);
    });

    testWidgets('choosing a gap cancels the pending open, even after closing the picker', (tester) async {
      await open(tester);
      await press(tester, 'Show A');
      await press(tester, 'Preview a gap report in Seerr');
      expect(find.text('Select a possible gap'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      service.gates.single.complete();
      await tester.pumpAndSettle();
      expect(service.opened, isEmpty);
      expect(find.byType(ViewingHub), findsOneWidget);
    });

    testWidgets('switching accounts removes only the old gap dialog and cancels pending opens', (tester) async {
      await open(tester);
      await press(tester, 'Show A');
      await press(tester, 'Preview a gap report in Seerr');
      await unrelated(tester);
      scope.read(account.notifier).state = 'two';
      await tester.pumpAndSettle();
      expect(find.text('Other dialog'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Select a possible gap'), findsNothing);
      expect(find.textContaining('Tap the bell'), findsOneWidget);
      service.gates.single.complete();
      await tester.pumpAndSettle();
      expect(service.opened, isEmpty);
    });
  });

  testWidgets('pinning is scoped, bounded, reversible and restored in order', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [homePinsProvider.overrideWith((ref) => HomePins(prefs, 'one'))],
        child: const MaterialApp(
          home: Scaffold(body: PinSeriesButton(id: 'demo')),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Pin to Home'));
    await tester.pumpAndSettle();
    expect(prefs.getStringList('one'), ['demo']);
    await tester.tap(find.byTooltip('Unpin from Home'));
    await tester.pumpAndSettle();
    expect(prefs.getStringList('one'), isEmpty);
    final pins = HomePins(prefs, 'two');
    addTearDown(pins.dispose);
    for (var i = 0; i < HomePins.limit; i++) {
      expect(await pins.toggle('show$i'), isTrue);
    }
    expect(await pins.toggle('extra'), isFalse);
    expect(prefs.getStringList('two')!.first, 'show11');
    final restored = HomePins(prefs, 'two');
    addTearDown(restored.dispose);
    expect(await restored.toggle('show5'), isTrue);
    expect(prefs.getStringList('two')!.length, HomePins.limit - 1);
    expect(prefs.getStringList('one'), isEmpty);
    expect(await HomePins(null, '').toggle('private'), isFalse);
  });
  testWidgets('landscape shows the first episode progress without a scroll', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = FollowStore(prefs, 'demo');
    await store.toggle('show');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          viewingActivityProvider.overrideWithValue(ViewingActivity(prefs, 'viewing')),
          seriesTrackerProvider.overrideWith(
            (ref) => _Demo(ref, store)
              ..names['show'] = 'Show'
              ..calendars['show'] = FollowCalendar([
                FollowEpisode('show', 'ep1', 1, 1, 1, DateTime.now(), true, 'Pilot', progress: 53, hasAirTime: true),
              ]),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: ViewingHub())),
      ),
    );
    await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(ListView));
    expect(tester.getRect(find.text('53% watched')).bottom, lessThanOrEqualTo(viewport.bottom));
    expect(tester.getRect(find.byType(LinearProgressIndicator)).bottom, lessThanOrEqualTo(viewport.bottom));
    expect(tester.takeException(), isNull);
  });
  testWidgets('a possible gap opens a picker without sending anything', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final activity = ViewingActivity(prefs, 'scope');
    final store = FollowStore(prefs, 'follow');
    await store.toggle('show');
    await store.setAlerts(true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          viewingActivityProvider.overrideWithValue(activity),
          seriesTrackerProvider.overrideWith(
            (ref) => _Demo(ref, store)
              ..calendars['show'] = const FollowCalendar([
                FollowEpisode('show', 'e1', 1, 1, 1, null, true, 'Start'),
                FollowEpisode('show', 'e3', 1, 3, 3, null, true, 'Finale'),
              ]),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: ViewingHub())),
      ),
    );
    await tester.pumpAndSettle();
    final alerts = find.byType(Switch);
    if (kIsWeb) {
      expect(alerts, findsNothing);
      expect(store.alerts, isTrue);
    } else {
      await tester.ensureVisible(alerts);
      await tester.tap(alerts.hitTestable());
      await tester.pumpAndSettle();
      expect(store.alerts, isFalse);
    }
    final report = find.text('Preview a gap report in Seerr');
    await tester.ensureVisible(report);
    await tester.tap(report);
    await tester.pumpAndSettle();
    expect(find.text('S1 · E2'), findsOneWidget);
    expect(find.text('Send'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('S1 · E2'), findsNothing);
  });
  for (final size in [const Size(320, 568), const Size(844, 390), const Size(1280, 720)]) {
    testWidgets('following and statistics remain reachable at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final activity = ViewingActivity(prefs, 'scope');
      final now = DateTime.now();
      activity.years[now.year] = ViewingYear()..record(1, 3635, ['Comedy', 'Drama']);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            viewingActivityProvider.overrideWithValue(activity),
            seriesTrackerProvider.overrideWith((ref) => _Demo(ref, FollowStore(prefs, 'follow'))),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(onPressed: () => showViewingHub(c), child: const Text('Open')),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Tap the bell'), findsOneWidget);
      await tester.tap(find.text('Viewing stats'));
      await tester.pumpAndSettle();
      expect(find.text('Top genres'), findsOneWidget);
      expect(find.text('Comedy'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(ViewingHub), findsNothing);
    });
  }
}

class _Demo extends SeriesTracker {
  _Demo(super.ref, super.store);
  @override
  Future<int> refresh({bool all = false, bool force = false, void Function()? onProgress}) async => 0;
}

class _Lookup extends Fake implements JellyService {
  int status = 200;
  final requests = <String>[];
  final gates = <Completer<void>>[];
  final opened = <String>[];

  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) async {
    final gate = Completer<void>();
    gates.add(gate);
    requests.add(itemId!);
    await gate.future;
    return Response(http.Response('', status), _Item(itemId, opened));
  }
}

class _Api extends JellyApi {
  _Api(this.service);
  final _Lookup service;

  @override
  JellyService build() => service;
}

class _Item extends Fake implements ItemBaseModel {
  _Item(this.id, this.opened);

  @override
  final String id;
  final List<String> opened;

  @override
  Future<void> navigateTo(BuildContext context, {WidgetRef? ref, Object? tag}) async => opened.add(id);
}
