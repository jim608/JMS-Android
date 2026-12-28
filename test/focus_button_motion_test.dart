import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/pending_items_provider.dart';
import 'package:jms/screens/shared/media/components/poster_image.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/animated_icon.dart';

Widget _host(Widget child, {bool reduced = false}) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: JmsLocalizations.localizationsDelegates,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Scaffold(body: Center(child: child)),
    ),
  ),
);

Widget _card({VoidCallback? onTap, VoidCallback? onOverlay, ValueChanged<bool>? onHover, bool autoFocus = false}) =>
    FocusButton(
      autoFocus: autoFocus,
      onHover: onHover,
      onTap: onTap ?? () {},
      focusedOverlays: [
        Center(
          child: GestureDetector(
            onTap: onOverlay,
            child: const ColoredBox(color: Colors.blue, child: SizedBox.square(dimension: 60)),
          ),
        ),
      ],
      child: const SizedBox(width: 180, height: 120),
    );

AnimatedContainer _surface(WidgetTester tester) =>
    tester.widget(find.descendant(of: find.byType(FocusButton), matching: find.byType(AnimatedContainer)));

void main() {
  testWidgets('hidden quick actions do not steal a card tap, including during fade out', (tester) async {
    var opened = 0;
    var played = 0;
    final events = <bool>[];
    await tester.pumpWidget(_host(_card(onTap: () => opened++, onOverlay: () => played++, onHover: events.add)));
    final card = find.byType(FocusButton);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect((opened, played), (1, 0));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    final center = tester.getCenter(card);
    await mouse.addPointer(location: center);
    await mouse.moveTo(center + const Offset(2, 2));
    await mouse.moveTo(center + const Offset(3, 3));
    await tester.pumpAndSettle();
    await tester.tap(card);
    expect((opened, played), (1, 1));

    await mouse.moveTo(Offset.zero);
    await tester.pump();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect((opened, played), (2, 1));
    expect(events, [true, false]);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('holding the accept key changes the tint without moving the target or activating on repeat', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_host(_card(autoFocus: true, onTap: () => taps++)));
    await tester.pumpAndSettle();
    final card = find.byType(FocusButton);
    final before = tester.getRect(card);
    double tint() => (_surface(tester).foregroundDecoration! as BoxDecoration).color!.a;
    final rest = tint();
    // The web test runner has no gamepad keyCode mapping.
    const accept = kIsWeb ? LogicalKeyboardKey.enter : LogicalKeyboardKey.gameButtonA;
    await tester.sendKeyDownEvent(accept);
    await tester.pumpAndSettle();
    expect(tint(), greaterThan(rest));
    expect(tester.getRect(card), before);
    await tester.sendKeyRepeatEvent(accept);
    expect(taps, 0);
    await tester.sendKeyUpEvent(accept);
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(tint(), rest);
  });

  for (final reduced in [false, true]) {
    testWidgets('hover survives keyboard focus loss and respects reduced motion ($reduced)', (tester) async {
      await tester.pumpWidget(_host(_card(autoFocus: true), reduced: reduced));
      await tester.pumpAndSettle();
      final card = find.byType(FocusButton);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: tester.getCenter(card));
      await tester.pumpAndSettle();
      tester.state<FocusButtonState>(card).focusNode.unfocus();
      await tester.pumpAndSettle();
      final overlay = find.descendant(of: card, matching: find.byType(AnimatedOpacity));
      expect(tester.widget<AnimatedOpacity>(overlay).opacity, 1);
      final duration = reduced ? Duration.zero : InterfaceMotion.feedback;
      expect(tester.widget<AnimatedOpacity>(overlay).duration, duration);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(_surface(tester).duration, duration);
      if (reduced) expect(tester.widget<InkWell>(find.byType(InkWell)).splashFactory, NoSplash.splashFactory);
      await tester.pumpAndSettle();
    });

    testWidgets('favorite feedback follows the latest tap, then stops ($reduced)', (tester) async {
      Future<void> show(bool filled) => tester.pumpWidget(
        _host(
          AnimatedVisibilityIcon(
            isFilled: filled,
            filledIcon: Icons.favorite,
            outlinedIcon: Icons.favorite_outline,
            displayDuration: const Duration(milliseconds: 500),
          ),
          reduced: reduced,
        ),
      );
      await show(false);
      await show(true);
      await tester.pump(InterfaceMotion.feedback);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      await show(false);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byIcon(Icons.favorite_outline), findsOneWidget);
      expect(find.byIcon(Icons.favorite), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      if (reduced) expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.favorite_outline), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      await show(true);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('pending poster keeps a static loading cue when animations are disabled', (tester) async {
    final item = MovieModel.fromBaseDto(const dto.BaseItemDto(id: 'film', name: 'Film'), null);
    await tester.pumpWidget(
      _host(
        AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.phone,
            layoutMode: LayoutMode.single,
            inputDevice: InputDevice.touch,
            platform: TargetPlatform.android,
            isDesktop: false,
            posterDefaults: PosterDefaults(size: 180, ratio: .65),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: SizedBox(width: 180, height: 270, child: PosterImage(poster: item)),
        ),
        reduced: true,
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(PosterImage)), listen: false);
    final pending = container.read(pendingItemsProvider.notifier);
    pending.add(item.id);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.hourglass_top), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    pending.remove(item.id);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.hourglass_top), findsNothing);
  });
}
