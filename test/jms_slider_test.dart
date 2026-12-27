import 'dart:ui' show SemanticsAction;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/gapped_container_shape.dart';
import 'package:jms/widgets/shared/jms_slider.dart';

Future<void> _show(WidgetTester tester, JmsSlider slider, {bool reduced = false, double width = 300}) =>
    tester.pumpWidget(
      MaterialApp(
        home: AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.single,
            inputDevice: InputDevice.pointer,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: PosterDefaults(size: 280, ratio: .55),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Center(
              child: SizedBox(width: width, child: slider),
            ),
          ),
        ),
      ),
    );

double _position(WidgetTester tester) =>
    tester.widget<GappedContainerShape>(find.byType(GappedContainerShape)).thumbPosition;

void main() {
  testWidgets('the playback track needs no animation tick or overlay when its thumb is hidden', (tester) async {
    for (final v in [.2, .5, .8]) {
      await _show(tester, JmsSlider(value: v, animation: Duration.zero, showThumb: false));
      final track = find.byType(JmsSlider);
      expect(_position(tester), v);
      expect(find.descendant(of: track, matching: find.byType(AnimatedBuilder)), findsNothing);
      expect(find.descendant(of: track, matching: find.byType(Stack)), findsNothing);
    }
  });

  testWidgets('new targets interpolate from the current visual position unless motion is reduced', (tester) async {
    await _show(tester, const JmsSlider(value: 0));
    await _show(tester, const JmsSlider(value: 1));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_position(tester), closeTo(.5, .01));
    await _show(tester, const JmsSlider(value: 0));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_position(tester), closeTo(.25, .01));
    await _show(tester, const JmsSlider(value: .8), reduced: true);
    expect(_position(tester), .8);
    await tester.pumpAndSettle();
    expect(_position(tester), .8);
  });

  testWidgets('single-page book and empty track range stay finite and do not submit changes', (tester) async {
    final values = <double>[];
    for (final max in [1.0, 0.0]) {
      await _show(
        tester,
        JmsSlider(
          min: 1,
          max: max,
          value: 1,
          divisions: max.toInt() - 1,
          onChanged: values.add,
          onChangeEnd: values.add,
        ),
      );
      expect(_position(tester), 0);
      await tester.tap(find.byType(JmsSlider), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(values, isEmpty);
  });

  testWidgets('narrow and resized tracks keep the same rounded final seek position', (tester) async {
    final result = <double>[];
    JmsSlider slider(double max) =>
        JmsSlider(min: 1, max: max, divisions: 4, value: 2, onChangeEnd: result.add, animation: Duration.zero);
    await _show(tester, slider(3), width: 0);
    await _show(tester, slider(5));
    final rect = tester.getRect(find.byType(JmsSlider));
    await tester.tapAt(rect.centerRight - const Offset(48, 0));
    await tester.pump();
    expect(result, [4]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('assistive increment and decrement follow the same discrete start, change and end contract', (
    tester,
  ) async {
    final events = <String>[];
    await _show(
      tester,
      JmsSlider(
        min: 1,
        max: 5,
        divisions: 4,
        value: 3,
        onChangeStart: (v) => events.add('start $v'),
        onChanged: (v) => events.add('move $v'),
        onChangeEnd: (v) => events.add('end $v'),
      ),
    );
    for (final action in [SemanticsAction.increase, SemanticsAction.decrease]) {
      tester.semantics.performAction(find.semantics.byAction(action), action);
      await tester.pumpAndSettle();
    }
    expect(events, ['start 3.0', 'move 4.0', 'end 4.0', 'start 4.0', 'move 3.0', 'end 3.0']);
  });
}
