import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/screens/video_player/components/video_player_adjustment_indicator.dart';

void main() {
  late ProviderContainer scope;
  var taps = 0;
  Future<void> mount(
    WidgetTester tester, {
    bool volumeOnly = false,
    double scale = 1,
    bool still = false,
    bool zh = false,
  }) async {
    taps = 0;
    scope = ProviderContainer.test();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          locale: zh ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant') : const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale), disableAnimations: still),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps++),
                  VideoPlayerAdjustmentIndicator(volumeOnly: volumeOnly),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void change({double? volume, double? brightness}) {
    final current = scope.read(videoPlayerSettingsProvider);
    scope
        .read(videoPlayerSettingsProvider.notifier)
        .applyRestoredSettings(
          current.copyWith(internalVolume: volume ?? current.internalVolume, screenBrightness: brightness),
        );
  }

  void speed(double value) => scope.read(playbackRateProvider.notifier).state = value;
  void subtitles(int ms) => scope.read(subtitleTimingOffsetProvider.notifier).state = Duration(milliseconds: ms);
  final active = find.byWidgetPredicate((w) => w is AnimatedOpacity && w.opacity == 1);
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 270));
  }

  testWidgets('no idle setting labels are laid out or left after the fade', (tester) async {
    await mount(tester);
    expect(find.byType(Text), findsNothing);
    change(volume: 33.6);
    await settle(tester);
    expect(find.text('Volume: 34'), findsOneWidget);
    expect(find.byIcon(IconsaxPlusLinear.volume_low_1), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 731));
    await settle(tester);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('rapid volume, brightness, speed and signed subtitle edits share one readable overlay', (tester) async {
    await mount(tester);
    change(volume: 0);
    await settle(tester);
    expect(find.byIcon(IconsaxPlusLinear.volume_mute), findsOneWidget);
    change(brightness: 0.37);
    await tester.pump();
    expect(find.text('Brightness: 37'), findsOneWidget);
    expect(active, findsOneWidget);
    speed(0.75);
    await tester.pump();
    expect(find.text('Playback rate: 0.75'), findsOneWidget);
    expect(find.byIcon(IconsaxPlusBroken.flash), findsOneWidget);
    speed(1);
    await tester.pump();
    expect(find.byIcon(IconsaxPlusLinear.flash_slash), findsOneWidget);
    speed(1.25);
    await tester.pump();
    expect(find.byIcon(IconsaxPlusLinear.flash), findsOneWidget);
    subtitles(-110);
    await tester.pump();
    expect(find.text('Subtitle offset -110ms'), findsOneWidget);
    subtitles(0);
    await tester.pump();
    expect(find.text('Subtitle offset +0ms'), findsOneWidget);
    expect(active, findsOneWidget);
    await tester.tapAt(tester.getCenter(active));
    await tester.pump();
    expect(taps, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('each new change restarts one second, including while fading', (tester) async {
    await mount(tester);
    change(volume: 74);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    change(volume: 81);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 999));
    expect(find.text('Volume: 81'), findsOneWidget);
    expect(active, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2));
    expect(active, findsNothing);
    await tester.pump(const Duration(milliseconds: 80));
    subtitles(400);
    await settle(tester);
    expect(find.text('Subtitle offset +400ms'), findsOneWidget);
    expect(active, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('null brightness stays quiet, reduced motion is immediate and larger captions wrap', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    await mount(tester, scale: 2, still: true);
    subtitles(-12000);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.widget<AnimatedOpacity>(active).duration, Duration.zero);
    change(brightness: 0.57);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1300));
    change();
    await tester.pump();
    expect(find.byType(Text), findsNothing);
    expect(active, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV volume feedback retains the localized label without adding rate or brightness prompts', (
    tester,
  ) async {
    await mount(tester, volumeOnly: true, zh: true);
    change(brightness: 0.5);
    speed(2);
    subtitles(100);
    await tester.pump();
    expect(active, findsNothing);
    change(volume: 68);
    await settle(tester);
    expect(find.text('音量：68'), findsOneWidget);
    expect(find.byIcon(IconsaxPlusLinear.volume_high), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
