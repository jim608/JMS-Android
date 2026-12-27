import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/localization_delegates.dart';
import 'package:jms/models/settings/subtitle_settings_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/settings/subtitle_settings_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/screens/video_player/components/video_subtitle_controls.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/jms_slider.dart';

Future<ProviderContainer> _open(
  WidgetTester tester, {
  SubtitleSettingsModel initial = const SubtitleSettingsModel(),
  InputDevice input = InputDevice.touch,
  Size size = const Size(1024, 1800),
  double scale = 1,
  bool dialog = false,
  Locale locale = const Locale("en"),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: prefs))],
  );
  addTearDown(container.dispose);
  container.read(subtitleSettingsProvider.notifier).initialize(initial);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        supportedLocales: [locale],
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: AdaptiveLayout(
            data: AdaptiveLayoutModel(
              viewSize: input == InputDevice.dPad ? ViewSize.television : ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: input,
              platform: TargetPlatform.android,
              isDesktop: false,
              posterDefaults: const PosterDefaults(size: 100, ratio: .7),
              controller: const {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: Center(
            child: dialog
                ? Builder(
                    builder: (context) => TextButton(
                      onPressed: () =>
                          showSubtitleControls(context: context, label: context.localized.subtitleConfiguration),
                      child: const Text('Open'),
                    ),
                  )
                : const VideoSubtitleControls(label: 'Captions'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Finder _track(int index) => find.byType(JmsSlider).at(index);

double _opacity(WidgetTester tester, int index) {
  final group = find.ancestor(
    of: _track(index),
    matching: find.byWidgetPredicate((w) => w is AnimatedOpacity && w.child is Column),
  );
  return tester.widget<AnimatedOpacity>(group).opacity;
}

void main() {
  for (final (size, scale) in [
    (const Size(320, 568), 1.0),
    (const Size(320, 640), 1.6),
    (const Size(390, 844), 2.0),
    (const Size(844, 390), 1.5),
    (const Size(568, 320), 2.0),
  ]) {
    testWidgets('subtitle options fit and remain reachable in the player dialog at $size with $scale text', (
      tester,
    ) async {
      await _open(tester, size: size, scale: scale, dialog: true);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(VideoSubtitleControls), findsOneWidget);
      final shadow = _track(4);
      await tester.ensureVisible(shadow);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(shadow.hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(VideoSubtitleControls), findsNothing);
    });
  }

  testWidgets('subtitle colors have distinct names, visible checks and remote-safe preview', (tester) async {
    final scope = await _open(
      tester,
      input: InputDevice.dPad,
      locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    );
    final local = tester.element(find.byType(VideoSubtitleControls)).localized;
    final swatch = find.bySemanticsLabel('${local.fontColor} 黃色');
    expect(swatch, findsOneWidget);
    expect(tester.getSize(swatch).shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(swatch);
    await tester.pumpAndSettle();
    expect(scope.read(subtitleSettingsProvider).color, Colors.yellow);
    expect(find.descendant(of: swatch, matching: find.byIcon(Icons.check_rounded)), findsOneWidget);
    final target = find.descendant(of: _track(0), matching: find.byType(FocusButton));
    final node = tester.state<FocusButtonState>(target).focusNode;
    await tester.tap(find.byTooltip('隱藏字幕設定'));
    await tester.pumpAndSettle();
    expect(node.canRequestFocus, isFalse);
    expect(find.semantics.byLabel('${local.fontColor} 黃色'), findsNothing);
    await tester.tap(find.byTooltip('顯示字幕設定'));
    await tester.pumpAndSettle();
    expect(node.canRequestFocus, isTrue);
    expect(find.semantics.byLabel('${local.fontColor} 黃色'), findsOne);
  });

  testWidgets('close button dismisses the local dialog after a change of encoding', (tester) async {
    final scope = await _open(
      tester,
      size: const Size(320, 640),
      locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      scale: 1.6,
      dialog: true,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final hasEncoding = !kIsWeb && scope.read(videoPlayerSettingsProvider).wantedPlayer == PlayerOptions.libMPV;
    expect(find.byType(DropdownButtonFormField<SubtitleEncoding>), hasEncoding ? findsOneWidget : findsNothing);
    if (hasEncoding) {
      await tester.tap(find.text('auto').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('big5').last);
      await tester.pumpAndSettle();
      expect(scope.read(subtitleSettingsProvider).externalEncoding, SubtitleEncoding.big5);
    }
    final close = MaterialLocalizations.of(tester.element(find.byType(VideoSubtitleControls))).closeButtonTooltip;
    await tester.tap(find.byTooltip(close));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(VideoSubtitleControls), findsNothing);
  });

  testWidgets('each track previews only its own value, then restores the rest of the panel', (tester) async {
    final scope = await _open(tester);
    final tracks = tester.widgetList<JmsSlider>(find.byType(JmsSlider));
    expect(tracks.map((s) => (s.min, s.max, s.divisions)), [
      (8.0, 160.0, null),
      (0.0, 1.0, 80),
      (1.0, 25.0, 24),
      (0.0, 1.0, 20),
      (0.0, 1.0, 20),
    ]);
    const inputs = [42.01, .375, 25.0, .6, .25];
    const labels = ['43', '0.38', '25.00', '0.60', '0.25'];
    for (var i = 0; i < inputs.length; i++) {
      final track = tester.widget<JmsSlider>(_track(i));
      track.onChangeStart!(track.value);
      await tester.pump();
      for (var j = 0; j < inputs.length; j++) {
        expect(_opacity(tester, j), i == j ? 1.0 : .1);
      }
      track.onChanged!(inputs[i]);
      await tester.pump();
      expect(find.text(labels[i]), findsOneWidget);
      track.onChangeEnd!(inputs[i]);
      await tester.pumpAndSettle();
      for (var j = 0; j < inputs.length; j++) {
        expect(_opacity(tester, j), 1);
      }
    }
    // A maximum value must not jump back one step when the control rebuilds.
    expect(tester.widget<JmsSlider>(_track(2)).value, 25);
    final result = scope.read(subtitleSettingsProvider);
    expect(result.fontSize, 43);
    expect(result.verticalOffset, .375);
    expect(result.outlineSize, 25);
    expect(result.backGroundColor.a, closeTo(.6, 1e-6));
    expect(result.shadow, .25);
    expect(scope.read(sharedUtilityProvider).subtitleSettings.outlineSize, 25);
  });

  testWidgets('font, outline and background palettes keep separate colors and opacity rules', (tester) async {
    const initial = SubtitleSettingsModel(backGroundColor: Color(0x66000000));
    final scope = await _open(tester, initial: initial);
    final buttons = find.byType(FocusButton);
    expect(buttons, findsNWidgets(13));
    final colors = tester.widgetList<FocusButton>(buttons).map((button) => (button.child as Container).color);
    const palette = [Colors.white, Colors.yellow, Colors.black, Colors.grey];
    expect(colors, [...palette, ...palette, Colors.white, ...palette]);
    expect(
      find.descendant(of: buttons.at(8), matching: find.byIcon(Icons.disabled_by_default_outlined)),
      findsOneWidget,
    );

    Future<SubtitleSettingsModel> select(int index) async {
      await tester.tap(buttons.at(index));
      await tester.pumpAndSettle();
      return scope.read(subtitleSettingsProvider);
    }

    final font = await select(1);
    expect(font, initial.copyWith(color: Colors.yellow));
    final outline = await select(7);
    expect(outline, font.copyWith(outlineColor: Colors.grey.withValues(alpha: .85)));
    final clear = await select(8);
    expect(clear, outline.copyWith(outlineColor: Colors.transparent));
    final background = await select(10);
    expect(background, clear.copyWith(backGroundColor: Colors.yellow.withValues(alpha: initial.backGroundColor.a)));

    final local = tester.element(find.byType(VideoSubtitleControls)).localized;
    await tester.tap(find.widgetWithText(ElevatedButton, local.clearChanges));
    await tester.pumpAndSettle();
    expect(scope.read(subtitleSettingsProvider), initial);
    await tester.tap(find.widgetWithText(ElevatedButton, local.useDefaults));
    await tester.pumpAndSettle();
    expect(scope.read(subtitleSettingsProvider), const SubtitleSettingsModel());
  });

  testWidgets('the preview button prevents hidden controls from taking taps in landscape', (tester) async {
    final scope = await _open(tester, size: const Size(844, 390));
    await tester.ensureVisible(_track(0));
    await tester.pumpAndSettle();
    expect(_track(0).hitTestable(), findsOneWidget);
    await tester.tap(find.byIcon(Icons.visibility_off_rounded));
    await tester.pumpAndSettle();
    expect(_opacity(tester, 0), .1);
    expect(_track(0).hitTestable(), findsNothing);
    await tester.tap(find.byIcon(Icons.visibility_rounded));
    await tester.pumpAndSettle();
    expect(_track(0).hitTestable(), findsOneWidget);
    expect(scope.read(subtitleSettingsProvider), const SubtitleSettingsModel());
  });

  testWidgets('remote keys adjust the focused track and confirm the selected swatch', (tester) async {
    final scope = await _open(tester, input: InputDevice.dPad);
    final target = find.descendant(of: _track(4), matching: find.byType(FocusButton));
    final node = tester.state<FocusButtonState>(target).focusNode;
    node.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(_opacity(tester, 0), .1);
    expect(_opacity(tester, 4), 1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(node.hasFocus, isTrue);
    expect(_opacity(tester, 0), 1);
    expect(scope.read(subtitleSettingsProvider).shadow, closeTo(.55, 1e-6));

    final removeOutline = find.ancestor(
      of: find.byIcon(Icons.disabled_by_default_outlined),
      matching: find.byType(FocusButton),
    );
    tester.state<FocusButtonState>(removeOutline).focusNode.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(scope.read(subtitleSettingsProvider).outlineColor, Colors.transparent);
  });
}
