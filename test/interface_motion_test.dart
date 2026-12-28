import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/widgets/interface_motion_scope.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/routes/nested_details_screen.dart';
import 'package:jms/screens/shared/detail_load_state.dart';
import 'package:jms/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:jms/widgets/shared/animated_visibility.dart';

Widget host(Widget child, {bool reduced = false}) => ProviderScope(
  overrides: [classicInterfaceProvider.overrideWithValue(true)],
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  ),
);

Widget tab(bool selected, {bool horizontal = false}) => SizedBox(
  width: horizontal ? 165 : 80,
  height: 80,
  child: NavigationButton(
    label: 'Library',
    icon: const Icon(Icons.bookmark_outline),
    selectedIcon: const Icon(Icons.bookmark),
    selected: selected,
    horizontal: horizontal,
    expanded: horizontal,
    onPressed: () {},
  ),
);

void main() {
  testWidgets(
    'resource and system settings only reduce motion and keep the same subtree',
    (tester) async {
      final low = ValueNotifier(false);
      addTearDown(low.dispose);
      final key = GlobalKey();
      Widget app(bool system) => MediaQuery(
        data: MediaQueryData(
          disableAnimations: system,
          size: const Size(360, 800),
        ),
        child: ValueListenableBuilder<bool>(
          valueListenable: low,
          builder: (_, value, child) => ProviderScope(
            overrides: [lowResourceModeProvider.overrideWithValue(value)],
            child: InterfaceMotionScope(child: child!),
          ),
          child: SizedBox(key: key),
        ),
      );
      await tester.pumpWidget(app(false));
      final element = key.currentContext!;
      expect(InterfaceMotion.of(element), const Duration(milliseconds: 220));
      expect(
        InterfaceMotion.of(element, quick: true),
        const Duration(milliseconds: 140),
      );
      low.value = true;
      await tester.pump();
      expect(key.currentContext, same(element));
      expect(MediaQuery.sizeOf(element), const Size(360, 800));
      expect(InterfaceMotion.of(element), Duration.zero);
      await tester.pumpWidget(app(true));
      low.value = false;
      await tester.pump();
      expect(InterfaceMotion.of(element), Duration.zero);
      await tester.pumpWidget(app(false));
      expect(InterfaceMotion.of(element), const Duration(milliseconds: 220));
    },
  );
  for (final reduced in [false, true]) {
    testWidgets('detail error retires loading promptly, reduced=$reduced', (
      tester,
    ) async {
      await tester.pumpWidget(host(const DetailsScreen(), reduced: reduced));
      await tester.pump();
      final steps = await tester.pumpAndSettle(
        const Duration(milliseconds: 16),
      );
      debugPrint('detail settle (16ms), reduced=$reduced: $steps');
      expect(steps, lessThanOrEqualTo(reduced ? 2 : 16));
      expect(find.byType(DetailLoadState), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('navigation settles without an idle ticker, reduced=$reduced', (
      tester,
    ) async {
      await tester.pumpWidget(host(tab(false), reduced: reduced));
      await tester.pumpAndSettle();
      await tester.pumpWidget(host(tab(true), reduced: reduced));
      final steps = await tester.pumpAndSettle(
        const Duration(milliseconds: 16),
      );
      debugPrint('navigation settle (16ms), reduced=$reduced: $steps');
      expect(steps, lessThanOrEqualTo(reduced ? 2 : 11));
      expect(find.byIcon(Icons.bookmark), findsOneWidget);
      expect(find.byIcon(Icons.bookmark_outline), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
    });
  }

  for (final horizontal in [true, false]) {
    testWidgets(
      'selection crossfades icons and handles a fast reversal, horizontal=$horizontal',
      (tester) async {
        await tester.pumpWidget(host(tab(false, horizontal: horizontal)));
        await tester.pumpWidget(host(tab(true, horizontal: horizontal)));
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.byIcon(Icons.bookmark_outline), findsOneWidget);
        expect(find.byIcon(Icons.bookmark), findsOneWidget);
        await tester.pumpWidget(host(tab(false, horizontal: horizontal)));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.bookmark), findsNothing);
        expect(find.byIcon(Icons.bookmark_outline), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('hidden actions cannot retain focus or keep a ticker alive', (
    tester,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    Widget action(bool visible) => host(
      AnimatedVisibility(
        visible: visible,
        child: Focus(focusNode: node, child: const CircularProgressIndicator()),
      ),
    );
    await tester.pumpWidget(action(true));
    node.requestFocus();
    await tester.pump();
    expect(node.hasFocus, isTrue);
    await tester.pumpWidget(action(false));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(node.canRequestFocus, isFalse);
    expect(node.hasFocus, isFalse);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(action(true));
    await tester.pump();
    expect(node.canRequestFocus, isTrue);
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
