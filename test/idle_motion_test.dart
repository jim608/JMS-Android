import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:square_progress_indicator/square_progress_indicator.dart';

import 'package:jms/screens/details_screens/components/channel_program_item.dart';
import 'package:jms/widgets/shared/progress_floating_button.dart';

void main() {
  test('a programme only refreshes near its start and while airing', () {
    final start = DateTime.utc(2026, 1, 1, 12);
    final end = start.add(const Duration(hours: 1));
    Duration? delay(DateTime now) => programRefreshDelay(start, end, now);
    expect(delay(start.subtract(const Duration(hours: 3))), const Duration(hours: 3, seconds: 1));
    expect(delay(start), const Duration(seconds: 1));
    expect(delay(start.add(const Duration(minutes: 2))), const Duration(minutes: 1));
    expect(delay(end.subtract(const Duration(seconds: 10))), const Duration(seconds: 10));
    expect(delay(end), isNull);
    expect(delay(end.add(const Duration(hours: 6))), isNull);
    expect(programRefreshDelay(start, start, start), isNull);
  });

  testWidgets('muting a countdown stops progress work without cancelling the slideshow', (tester) async {
    var elapsed = 0;
    final timer = RestartableTimerController(
      const Duration(seconds: 1),
      const Duration(milliseconds: 20),
      onTimeout: () => elapsed++,
    );
    addTearDown(timer.dispose);
    Widget host(bool visible) => MaterialApp(
      home: TickerMode(
        enabled: visible,
        child: Scaffold(floatingActionButton: ProgressFloatingButton(controller: timer)),
      ),
    );
    await tester.pumpWidget(host(true));
    timer.play();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(SquareProgressIndicator), findsOneWidget);
    await tester.pumpWidget(host(false));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SquareProgressIndicator, skipOffstage: false), findsNothing);
    expect(elapsed, 1);
    await tester.pumpWidget(host(true));
    expect(tester.widget<SquareProgressIndicator>(find.byType(SquareProgressIndicator)).value, closeTo(.8, .01));
    await tester.pumpWidget(const SizedBox.shrink());
    timer.cancel();
  });
}
