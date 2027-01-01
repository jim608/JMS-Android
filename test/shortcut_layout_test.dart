import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/localization_delegates.dart';
import 'package:jms/models/settings/key_combinations.dart';
import 'package:jms/screens/settings/widgets/key_listener.dart';

void main() {
  for (final width in [152.0, 246.0, 420.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('shortcut controls fit $width at ${scale}x before and after hover', (tester) async {
        final original = KeyCombination(key: LogicalKeyboardKey.keyK, modifier: LogicalKeyboardKey.controlLeft);
        final assigned = KeyCombination(
          key: LogicalKeyboardKey.pageDown,
          modifier: LogicalKeyboardKey.shiftLeft,
          altKey: LogicalKeyboardKey.backspace,
          altModifier: LogicalKeyboardKey.controlLeft,
        );
        KeyCombination? chosen;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              localizationsDelegates: JmsLocalizations.localizationsDelegates,
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SingleChildScrollView(
                    child: SizedBox(
                      width: width,
                      child: KeyCombinationWidget(
                        label: 'Keyboard shortcut',
                        defaultKey: original,
                        currentKey: assigned,
                        onChanged: (value) => chosen = value,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        void checkBounds() {
          expect(tester.takeException(), isNull);
          final editor = tester.getRect(find.byType(KeyCombinationWidget));
          for (final button in [
            find.byType(KeyListenerWidget).first,
            find.byType(KeyListenerWidget).last,
            find.byType(IconButton),
          ]) {
            final rect = tester.getRect(button);
            expect(rect.left, greaterThanOrEqualTo(editor.left - 0.1));
            expect(rect.right, lessThanOrEqualTo(editor.right + 0.1));
          }
        }

        checkBounds();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: tester.getCenter(find.byType(KeyListenerWidget).first));
        await tester.pumpAndSettle();
        checkBounds();
        await mouse.removePointer();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byType(KeyListenerWidget).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(KeyListenerWidget).first);
        await tester.pump();
        expect(changingShortCut, isTrue);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(changingShortCut, isFalse);
        expect(chosen, isNull);
        await tester.ensureVisible(find.byType(IconButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(IconButton));
        expect(chosen, original);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
