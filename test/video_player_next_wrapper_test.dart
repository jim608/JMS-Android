import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/media_segments_model.dart' as media;
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/pip_provider.dart';
import 'package:jms/providers/sleep_timer_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/video_player_next_wrapper.dart';
import 'package:jms/screens/video_player/video_player_controls.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/input_detector.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/progress_floating_button.dart';

class _Playback extends PlaybackModelHelper {
  _Playback(Ref ref, this.advance) : super(ref: ref);
  final VoidCallback advance;

  @override
  Future<PlaybackModel?> loadNewVideo(ItemBaseModel newItem) async {
    advance();
    return null;
  }
}

const _screen = Size(780, 360);
const _pip = Size(256, 144);
const _video = Key('video');

class _Harness {
  _Harness({this.outro = false});
  final bool outro;
  final pip = StreamController<bool>.broadcast();
  int advanced = 0, builds = 0;
  final item = EpisodeModel.fromBaseDto(
    BaseItemDto(id: 'now', name: 'Episode 2', seriesName: '長篇片名在橫向小視窗裡仍需保留影片與字幕的可見空間' * 3),
    null,
  );
  late final state = ProviderContainer.test(
    overrides: [
      pipStateProvider.overrideWith((_) => pip.stream),
      videoPlayerProvider.overrideWith(VideoPlayerNotifier.new),
      playbackModelHelper.overrideWith((ref) => _Playback(ref, () => advanced++)),
      playBackModel.overrideWith(
        (_) => PlaybackModel(
          item: item,
          media: null,
          playbackInfo: null,
          mediaSegments: outro
              ? media.MediaSegmentsModel(segments: [
                  media.MediaSegment(
                    type: media.MediaSegmentType.outro,
                    start: const Duration(seconds: 570),
                    end: const Duration(seconds: 599),
                    explicitBounds: true,
                  ),
                ])
              : null,
          queue: [
            item,
            EpisodeModel.fromBaseDto(
              const BaseItemDto(id: 'next', name: 'Episode 3', seriesName: 'A long next title with a subtitle'),
              null,
            ),
          ],
        ),
      ),
    ],
  );
  Future<void> start(WidgetTester tester, {bool deck = false}) async {
    addTearDown(pip.close);
    await tester.binding.setSurfaceSize(deck ? const Size(1280, 800) : _screen);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: state,
        child: MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          locale: const Locale('en'),
          builder: (context, child) => deck
              ? InputDetector(isDesktop: true, htpcMode: false, controllerMode: true, child: (_) => child!)
              : child!,
          home: AdaptiveLayout(
            data: AdaptiveLayoutModel(
              viewSize: deck ? ViewSize.tablet : ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: deck ? InputDevice.dPad : InputDevice.touch,
              controllerMode: deck,
              platform: deck ? TargetPlatform.linux : TargetPlatform.android,
              isDesktop: deck,
              posterDefaults: const PosterDefaults(size: 280, ratio: .55),
              controller: const {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: Scaffold(
              body: VideoPlayerNextWrapper(
                video: const SizedBox.expand(key: _video),
                controlsBuilder: (visible) {
                  builds++;
                  if (deck) return DesktopControls(nextUpVisible: visible);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      ),
    );
    pip.add(false);
    await tester.pump();
  }

  void play(int seconds) {
    state.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(
      state: VideoPlayerState.fullScreen,
      playing: true,
      position: Duration(seconds: seconds),
      duration: const Duration(seconds: 600),
    );
  }

  Future<void> resize(WidgetTester tester, bool floating) async {
    pip.add(floating);
    await tester.binding.setSurfaceSize(floating ? _pip : _screen);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  }
}

void main() {
  group('Steam Deck next up', () {
    const linux = TargetPlatformVariant({TargetPlatform.linux});

    Future<_Harness> startDeck(WidgetTester tester) async {
      final h = _Harness();
      await h.start(tester, deck: true);
      h.play(10);
      await tester.pumpAndSettle();
      return h;
    }

    FocusNode nextButton(WidgetTester tester) => Focus.of(tester.element(find.byIcon(IconsaxPlusBold.next)));

    Future<void> showNext(WidgetTester tester, _Harness h) async {
      h.play(570);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ProgressFloatingButton), findsOneWidget);
      expect(nextButton(tester).hasPrimaryFocus, isTrue);
    }

    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.gameButtonA]) {
      testWidgets('advances only on ${key.keyLabel} release, then restores player focus', (tester) async {
        final h = await startDeck(tester);
        final play = FocusManager.instance.primaryFocus;
        await showNext(tester, h);
        // The Linux keyboard simulator has no gamepad scancode table.
        final platform = key == LogicalKeyboardKey.gameButtonA ? 'android' : 'linux';
        await tester.sendKeyDownEvent(key, platform: platform);
        expect(h.advanced, 0);
        await tester.sendKeyUpEvent(key, platform: platform);
        await tester.pumpAndSettle();
        expect(h.advanced, 1);
        expect(FocusManager.instance.primaryFocus, same(play));
        await tester.pump(const Duration(seconds: 31));
        expect(h.advanced, 1);
      }, variant: linux);
    }

    testWidgets('Back on a countdown returns to the still visible credits skip', (tester) async {
      final h = _Harness(outro: true);
      await h.start(tester, deck: true);
      h.play(10);
      await tester.pumpAndSettle();
      await showNext(tester, h);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final skip = find.byKey(const ValueKey('skip-segment'));
      final label = tester.element(find.descendant(of: skip, matching: find.byType(Text)).first);
      expect(Focus.of(label).hasPrimaryFocus, isTrue);
      expect(h.advanced, 0);
    }, variant: linux);

    testWidgets('Back dismisses the countdown and restores the player', (tester) async {
      final h = await startDeck(tester);
      final play = FocusManager.instance.primaryFocus;
      await showNext(tester, h);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ProgressFloatingButton), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(play));
      await tester.pump(const Duration(seconds: 31));
      expect(h.advanced, 0);
    }, variant: linux);

    testWidgets('Back restores hidden transport controls without consuming their next wake-up', (tester) async {
      final h = await startDeck(tester);
      final play = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await showNext(tester, h);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ProgressFloatingButton), findsNothing);
      expect(FocusManager.instance.primaryFocus, isNot(same(play)));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, same(play));
      expect(h.advanced, 0);
    }, variant: linux);

    testWidgets('a menu keeps focus and its Enter release cannot advance the episode', (tester) async {
      final h = await startDeck(tester);
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(DesktopControls)),
          builder: (context) => AlertDialog(
            actions: [
              TextButton(autofocus: true, onPressed: () => Navigator.pop(context), child: const Text('Close menu')),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      h.play(570);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(Focus.of(tester.element(find.text('Close menu'))).hasPrimaryFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(nextButton(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      expect(h.advanced, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(h.advanced, 1);
    }, variant: linux);

    testWidgets('a held player press cannot select the new episode', (tester) async {
      final h = await startDeck(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await showNext(tester, h);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(h.advanced, 0);
      expect(nextButton(tester).hasPrimaryFocus, isTrue);
    }, variant: linux);
  });

  testWidgets('regular playback does not rebuild controls or load hidden episode details', (tester) async {
    final h = _Harness();
    await h.start(tester);
    h.play(1);
    await tester.pump();
    final before = h.builds;
    for (var i = 2; i <= 201; i++) {
      h.play(i);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(h.builds - before, 0);
    expect(find.byType(ProgressFloatingButton), findsNothing);
  });

  testWidgets('PiP keeps video and subtitles full size, restores the same active countdown', (tester) async {
    final h = _Harness();
    await h.start(tester);
    h.play(570);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(_video)).height, greaterThan(_screen.height / 2));
    final video = tester.element(find.byKey(_video));
    final timer = tester.widget<ProgressFloatingButton>(find.byType(ProgressFloatingButton)).controller!;
    await h.resize(tester, true);
    expect(tester.getSize(find.byKey(_video)), _pip);
    expect(find.byType(ProgressFloatingButton), findsNothing);
    expect(timer.timerIsActive, isTrue);
    await tester.pump(const Duration(seconds: 6));
    await h.resize(tester, false);
    expect(tester.element(find.byKey(_video)), same(video));
    expect(find.byIcon(IconsaxPlusBold.pause), findsNWidgets(2));
    await tester.pump(const Duration(seconds: 24));
    expect(h.advanced, 1);
  });

  testWidgets('PiP respects sleep timer and does not show the up-next card', (tester) async {
    final h = _Harness();
    await h.start(tester);
    await h.resize(tester, true);
    h.play(570);
    await tester.pump();
    expect(tester.getSize(find.byKey(_video)), _pip);
    expect(find.byType(ProgressFloatingButton), findsNothing);
    h.state.read(sleepTimerProvider).afterEpisode('now');
    await tester.pump(const Duration(seconds: 31));
    expect(h.advanced, 0);
  });

  testWidgets('dismissing next up survives PiP until playback seeks back', (tester) async {
    final h = _Harness();
    await h.start(tester);
    h.play(570);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Resume video'));
    await h.resize(tester, true);
    h.play(572);
    await h.resize(tester, false);
    expect(find.byType(ProgressFloatingButton), findsNothing);
    h.play(100);
    await tester.pump();
    h.play(571);
    await tester.pump();
    expect(find.byType(ProgressFloatingButton), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 31));
    expect(h.advanced, 0);
  });

  testWidgets('PiP can advance while hidden or cancel when auto-next is switched off', (tester) async {
    final h = _Harness();
    await h.start(tester);
    await h.resize(tester, true);
    h.play(570);
    await tester.pump(const Duration(seconds: 31));
    expect(h.advanced, 1);
    h.play(0);
    h.play(575);
    await tester.pump();
    h.state
        .read(videoPlayerSettingsProvider.notifier)
        .applyRestoredSettings(h.state.read(videoPlayerSettingsProvider).copyWith(nextVideoType: AutoNextType.off));
    h.play(576); // An in-flight progress callback must not restart the countdown before the next frame.
    await tester.pump(const Duration(seconds: 31));
    expect(h.advanced, 1);
  });

  testWidgets('the countdown can be paused across PiP and resumed on return', (tester) async {
    final h = _Harness();
    await h.start(tester);
    h.play(570);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byType(FloatingActionButton));
    // Allow the shared button to distinguish a single tap from a double-tap reset.
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byIcon(IconsaxPlusBold.play), findsOneWidget);
    await h.resize(tester, true);
    await tester.pump(const Duration(seconds: 31));
    await h.resize(tester, false);
    expect(h.advanced, 0);
    expect(find.byIcon(IconsaxPlusBold.play), findsOneWidget);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump(const Duration(seconds: 31));
    expect(h.advanced, 1);
  });

  testWidgets('slideshow timer belongs to parent and retains pause, resume, repeat and disposal', (tester) async {
    var advanced = 0;
    final timer = RestartableTimerController(
      const Duration(seconds: 1),
      const Duration(milliseconds: 20),
      onTimeout: () => advanced++,
    );
    final button = ProviderScope(
      child: MaterialApp(home: ProgressFloatingButton(controller: timer)),
    );
    await tester.pumpWidget(button);
    timer.play();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(timer.timerIsActive, isTrue);
    await tester.pumpWidget(button);
    expect(find.byIcon(IconsaxPlusBold.pause), findsOneWidget);
    timer.cancel();
    await tester.pump(const Duration(seconds: 1));
    expect(advanced, 0);
    timer.play();
    await tester.pump(const Duration(milliseconds: 600));
    expect(advanced, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(advanced, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    timer.dispose();
    await tester.pump(const Duration(seconds: 3));
    expect(advanced, 2);
  });

  testWidgets('standalone progress button releases its timer on dispose', (tester) async {
    var count = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ProgressFloatingButton(onTimeOut: () => count++)),
      ),
    );
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    expect(count, 0);
  });
}
