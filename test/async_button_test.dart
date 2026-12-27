import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/widgets/shared/filled_button_await.dart';
import 'package:jms/widgets/shared/icon_button_await.dart';
import 'package:jms/widgets/shared/selectable_icon_button.dart';

Widget _page(Widget control, {bool reduceMotion = false}) => MaterialApp(
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  localizationsDelegates: JmsLocalizations.localizationsDelegates,
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Scaffold(body: Center(child: control)),
  ),
);

void main() {
  testWidgets('selection actions accept one tap, announce pending work and survive closing the page', (tester) async {
    final waiting = Completer<void>();
    var taps = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: _page(
          SelectableIconButton(
            label: '加入最愛',
            icon: Icons.favorite_outline,
            selectedIcon: Icons.favorite,
            selected: true,
            onPressed: () {
              taps++;
              return waiting.future;
            },
          ),
          reduceMotion: true,
        ),
      ),
    );
    final activate = tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed!;
    activate();
    activate();
    await tester.pump();
    expect(taps, 1);
    expect(find.byIcon(Icons.hourglass_top), findsOneWidget);
    expect(tester.getSemantics(find.byType(ElevatedButton)).label, contains('載入中'));
    await tester.pumpWidget(const SizedBox.shrink());
    waiting.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a selectable action can finish while its page is gone', (tester) async {
    final waiting = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        child: _page(SelectableIconButton(icon: Icons.sync, onPressed: () => waiting.future)),
      ),
    );
    await tester.tap(find.byType(ElevatedButton));
    await tester.pumpWidget(const SizedBox.shrink());
    waiting.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('selection labels stay legible on a narrow surface and show the current choice', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: _page(
          const SizedBox(
            width: 190,
            child: SelectableIconButton(
              label: '將這一部影片加入稍後觀看清單',
              icon: Icons.playlist_add,
              selectedIcon: Icons.playlist_add_check,
              selected: true,
              onPressed: null,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.playlist_add_check), findsOneWidget);
    expect(tester.getSemantics(find.byType(ElevatedButton)).flagsCollection.isSelected.name, 'isTrue');
    expect(tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed, isNull);
  });

  for (final tonal in [true, false]) {
    testWidgets('only the first same-frame press is accepted and disabled stays disabled (tonal $tonal)', (
      tester,
    ) async {
      final button = tonal ? FilledButtonAwait.tonal : FilledButtonAwait.new;
      final waiting = Completer<void>();
      var calls = 0;
      await tester.pumpWidget(
        _page(
          button(
            onPressed: () {
              calls++;
              return waiting.future;
            },
            child: const Text('Request'),
          ),
        ),
      );
      final press = tester.widget<FilledButton>(find.byType(FilledButton)).onPressed!;
      press();
      press();
      await tester.pump();
      expect(calls, 1);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      waiting.complete();
      await tester.pumpAndSettle();
      expect(find.text('Request'), findsOneWidget);
      await tester.pumpWidget(_page(button(onPressed: null, child: const Text('Request'))));
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    });
  }

  for (final longFirst in [false, true]) {
    testWidgets('tap and long press share one in-flight action with reduced motion (long first $longFirst)', (
      tester,
    ) async {
      final waiting = Completer<void>();
      final calls = <String>[];
      Future<void> call(String value) {
        calls.add(value);
        return waiting.future;
      }

      await tester.pumpWidget(
        _page(
          IconButtonAwait(icon: const Icon(Icons.add), onPressed: () => call('tap'), onLongPress: () => call('long')),
          reduceMotion: true,
        ),
      );
      IconButton button() => tester.widget<IconButton>(find.byType(IconButton));
      final tap = button().onPressed!, hold = button().onLongPress!;
      if (longFirst) {
        hold();
        tap();
      } else {
        tap();
        hold();
      }
      await tester.pump();
      expect(calls, [longFirst ? 'long' : 'tap']);
      expect(button().onPressed, isNull);
      expect(button().onLongPress, isNull);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.hourglass_top), findsOneWidget);
      expect(find.bySemanticsLabel('載入中'), findsOneWidget);
      final size = find.descendant(of: find.byType(IconButtonAwait), matching: find.byType(AnimatedSize));
      expect(size, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      waiting.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an action failure does not expose a server message or block the next try', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      _page(
        FilledButtonAwait(
          onPressed: () async {
            if (++calls == 1) throw StateError('private detail');
          },
          child: const Text('save'),
        ),
      ),
    );
    await tester.tap(find.text('save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.textContaining('private detail'), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    await tester.tap(find.text('save'));
    await tester.pump();
    expect(calls, 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
