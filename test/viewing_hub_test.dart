import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/widgets/shared/viewing_hub.dart';

void main() {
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
  Future<int> refresh({bool all = false}) async => 0;
}
