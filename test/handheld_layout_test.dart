import 'dart:ui' show KeyEventDeviceType;

import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/widgets/shared/back_intent_dpad.dart';
import 'package:fladder/models/settings/client_settings_model.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('resizing a desktop window keeps continuous width ranges and honors an explicit TV layout', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: preferences)),
        ],
        child: MaterialApp(
          home: AdaptiveLayoutBuilder(child: (context) => const SizedBox(key: Key('viewport'))),
        ),
      ),
    );
    BuildContext viewport() => tester.element(find.byKey(const Key('viewport')));
    for (final (pixels, scale, expected) in [
      (2560.0, 1.0, ViewSize.desktop),
      (2560.0, 1.25, ViewSize.desktop),
      (2560.0, 1.5, ViewSize.tablet),
      (3840.0, 1.0, ViewSize.desktop),
      (3840.0, 2.0, ViewSize.desktop),
      (1199.0, 2.0, ViewSize.phone),
      (1200.0, 2.0, ViewSize.tablet),
    ]) {
      tester.view.devicePixelRatio = scale;
      tester.view.physicalSize = Size(pixels, 1392);
      await tester.pump();
      expect(AdaptiveLayout.layoutOf(viewport()), expected, reason: 'width $pixels at scale $scale');
    }
    ProviderScope.containerOf(viewport(), listen: false)
        .read(homeSettingsProvider.notifier)
        .setViewSize({ViewSize.television});
    await tester.pump();
    expect(AdaptiveLayout.layoutOf(viewport()), ViewSize.television);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.linux}));

  testWidgets('Linux controller navigation keeps desktop layout until handheld is selected', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    AdaptiveLayoutModel? actual;
    WidgetRef? settingsRef;
    var taps = 0;
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          sharedUtilityProvider.overrideWith(
            (ref) => SharedUtility(ref: ref, sharedPreferences: preferences),
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, child) {
              settingsRef = ref;
              return AdaptiveLayoutBuilder(
                adaptiveLayout: const AdaptiveLayoutModel(
                  viewSize: ViewSize.tablet,
                  layoutMode: LayoutMode.dual,
                  inputDevice: InputDevice.pointer,
                  platform: TargetPlatform.linux,
                  isDesktop: true,
                  posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
                  controller: {},
                  sideBarWidth: 0,
                  topBarHeight: 0,
                  statusBarHeight: 0,
                ),
                child: (context) {
                  actual = AdaptiveLayout.of(context);
                  return Scaffold(
                    body: BackIntentDpad(
                      child: Center(
                        child: TextButton(
                          onPressed: () => taps++,
                          child: const Text('Touch'),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(actual!.inputDevice, InputDevice.pointer);
    expect(actual!.layoutMode, LayoutMode.dual);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(actual!.controllerMode, isFalse);
    expect(actual!.layoutMode, LayoutMode.dual);
    // The Android bridge identifies its directions as a physical d-pad.
    HardwareKeyboard.instance.handleKeyEvent(const KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.arrowDown,
      logicalKey: LogicalKeyboardKey.arrowDown,
      timeStamp: Duration.zero,
      deviceType: KeyEventDeviceType.directionalPad,
    ));
    HardwareKeyboard.instance.handleKeyEvent(const KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.arrowDown,
      logicalKey: LogicalKeyboardKey.arrowDown,
      timeStamp: Duration.zero,
      deviceType: KeyEventDeviceType.directionalPad,
    ));
    await tester.pump();
    expect(actual!.inputDevice, InputDevice.dPad);
    expect(actual!.controllerMode, isTrue);
    expect(actual!.layoutMode, LayoutMode.dual);
    expect(actual!.posterDefaults.size, 350);
    settingsRef!.read(clientSettingsProvider.notifier).setHandheldModePreference(HandheldModePreference.handheld);
    await tester.pump();
    expect(actual!.layoutMode, LayoutMode.single);
    expect(actual!.viewSize, ViewSize.tablet);
    expect(actual!.posterDefaults.size, 280);
    final original = tester.element(find.text('Touch'));
    final tap = await tester.startGesture(tester.getCenter(find.text('Touch')));
    await tester.pump();
    await tap.up();
    await tester.pump();
    expect(taps, 1);
    expect(actual!.inputDevice, InputDevice.touch);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(12, 12));
    await mouse.moveTo(const Offset(48, 36));
    await tester.pump();
    expect(actual!.inputDevice, InputDevice.pointer);
    await mouse.removePointer();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(actual!.controllerMode, isTrue);
    expect(tester.element(find.text('Touch')), same(original));
    tester.view.physicalSize = const Size(853, 533);
    await tester.pump();
    expect(actual!.posterDefaults.size, 240);
    tester.view.physicalSize = const Size(1920, 1080);
    await tester.pump();
    expect(actual!.layoutMode, LayoutMode.single);
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pump();
    settingsRef!.read(clientSettingsProvider.notifier).setHandheldModePreference(HandheldModePreference.desktop);
    await tester.pump();
    expect(actual!.layoutMode, LayoutMode.dual);
    expect(actual!.inputDevice, InputDevice.pointer);
    await tester.tap(find.text('Touch'));
    await tester.pump();
    expect(taps, 2);
    expect(actual!.inputDevice, InputDevice.touch);
    expect(actual!.layoutMode, LayoutMode.dual);
    expect(actual!.posterDefaults.size, 350);
    await tester.pump(const Duration(seconds: 1));
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
}
