import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/widgets/shared/viewing_hub.dart';

void main() {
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
