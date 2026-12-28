import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/screens/video_player/components/player_controls_fade.dart';
import 'package:jms/screens/video_player/components/video_player_screenshot_indicator.dart';
import 'package:jms/screens/video_player/components/video_player_seek_indicator.dart';
import 'package:jms/screens/video_player/components/video_volume_slider.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/jms_slider.dart';

void main() {
  final seek = find.byType(VideoPlayerSeekIndicator);
  final feedback = find.descendant(of: seek, matching: find.byType(AnimatedOpacity));

  Widget notices({bool still = false, SeekIndicatorController? controller}) => ProviderScope(
    child: MaterialApp(
      localizationsDelegates: JmsLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(disableAnimations: still, textScaler: const TextScaler.linear(2)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              VideoPlayerSeekIndicator(controller: controller),
              const VideoPlayerScreenshotIndicator(),
            ],
          ),
        ),
      ),
    ),
  );

  testWidgets('idle notices do not lay out labels, including after a cancelled seek', (tester) async {
    await tester.pumpWidget(notices());
    expect(find.byType(Text), findsNothing);
    final state = tester.state<VideoPlayerSeekIndicatorState>(seek);
    state.onSeekStart(25);
    await tester.pump();
    expect(tester.widget<AnimatedOpacity>(feedback).duration, InterfaceMotion.feedback);
    await tester.pump(InterfaceMotion.feedback);
    expect(find.textContaining('25'), findsOneWidget);
    state.onSeekStart(-25);
    await tester.pump();
    expect(find.textContaining('25'), findsOneWidget);
    expect(find.textContaining('0'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byType(Text), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('reduced motion keeps a single legible seek value and hides it immediately', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(270, 360);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(notices(still: true));
    final state = tester.state<VideoPlayerSeekIndicatorState>(seek);
    state.onSeekStart(-720);
    await tester.pump();
    expect(tester.widget<AnimatedOpacity>(feedback).duration, Duration.zero);
    expect(find.textContaining('720'), findsOneWidget);
    expect(tester.takeException(), isNull);
    state.onSeekStart(720);
    await tester.pump();
    expect(find.byType(Text), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closing while seeking detaches the controller and cancels the pending callback', (tester) async {
    final controller = SeekIndicatorController();
    await tester.pumpWidget(notices(controller: controller));
    tester.state<VideoPlayerSeekIndicatorState>(seek).onSeekStart(15);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    controller.seekForward();
    controller.seekBack();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('control fades mute hidden work and exclude stale input during a rapid reversal', (tester) async {
    var actions = 0;
    var reveals = 0;
    final focus = FocusNode();
    addTearDown(focus.dispose);
    Widget panel(bool visible, {bool still = false}) => MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => reveals++),
              PlayerControlsFade(
                visible: visible,
                child: Center(
                  child: TextButton(focusNode: focus, onPressed: () => actions++, child: const Text('Pause')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final button = find.text('Pause');
    final fade = find.descendant(
      of: find.byType(PlayerControlsFade),
      matching: find.byWidgetPredicate((w) => w is AnimatedOpacity && w.child is TickerMode),
    );
    await tester.pumpWidget(panel(true));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(fade).duration, InterfaceMotion.feedback);
    expect(find.semantics.byLabel('Pause'), findsOne);
    final location = tester.getCenter(button);
    await tester.pumpWidget(panel(false));
    expect(tester.widget<AnimatedOpacity>(fade).duration, InterfaceMotion.transition);
    expect(TickerMode.valuesOf(tester.element(button)).enabled, isFalse);
    expect(focus.canRequestFocus, isFalse);
    expect(find.semantics.byLabel('Pause'), findsNothing);
    await tester.pump(const Duration(milliseconds: 48));
    await tester.tapAt(location);
    expect(reveals, 1);
    expect(actions, 0);
    await tester.pumpWidget(panel(true));
    await tester.pumpAndSettle();
    expect(TickerMode.valuesOf(tester.element(button)).enabled, isTrue);
    expect(focus.canRequestFocus, isTrue);
    await tester.tapAt(location);
    expect(actions, 1);
    await tester.pumpWidget(panel(false, still: true));
    expect(tester.widget<AnimatedOpacity>(fade).duration, Duration.zero);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a volume slider edit sends one notification', (tester) async {
    var changes = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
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
            child: Scaffold(body: VideoVolumeSlider(onChanged: () => changes++)),
          ),
        ),
      ),
    );
    tester.widget<JmsSlider>(find.byType(JmsSlider)).onChanged!(45);
    expect(changes, 1);
  });
}
