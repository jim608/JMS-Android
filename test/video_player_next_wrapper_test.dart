import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/pip_provider.dart';
import 'package:jms/providers/sleep_timer_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/video_player_next_wrapper.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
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
  Future<void> start(WidgetTester tester) async {
    addTearDown(pip.close);
    await tester.binding.setSurfaceSize(_screen);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: state,
        child: MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          locale: const Locale('en'),
          home: AdaptiveLayout(
            data: const AdaptiveLayoutModel(
              viewSize: ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.touch,
              controllerMode: false,
              platform: TargetPlatform.android,
              isDesktop: false,
              posterDefaults: PosterDefaults(size: 280, ratio: .55),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: Scaffold(
              body: VideoPlayerNextWrapper(
                video: const SizedBox.expand(key: _video),
                controlsBuilder: (visible) {
                  builds++;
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
