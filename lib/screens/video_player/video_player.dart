import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/settings/ambient_edges_provider.dart';
import 'package:jms/providers/phone_player_preferences.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/tv_playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/pip_provider.dart';
import 'package:jms/providers/playback_orientation_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/remote_control_provider.dart';
import 'package:jms/screens/video_player/components/video_player_guide_wrapper.dart';
import 'package:jms/screens/video_player/components/playback_diagnostics.dart';
import 'package:jms/screens/video_player/components/centered_video_viewport.dart';
import 'package:jms/screens/video_player/components/phone_movie_viewport.dart';
import 'package:jms/screens/video_player/components/video_player_next_wrapper.dart';
import 'package:jms/screens/video_player/components/syncplay_room_panel.dart';
import 'package:jms/screens/video_player/video_player_controls.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/ambient_interval.dart';
import 'package:jms/providers/playback_performance_provider.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/widgets/shared/ambient_blur.dart';
import 'package:jms/widgets/shared/back_intent_dpad.dart';

class VideoPlayer extends ConsumerStatefulWidget {
  const VideoPlayer({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoPlayerState();
}

class _VideoPlayerState extends ConsumerState<VideoPlayer> with WidgetsBindingObserver {
  late final PlaybackOrientation _orientation;
  double lastScale = 1.0;

  bool errorPlaying = false;
  final _overlayVisible = ValueNotifier(true);
  final _ambientDiagnostics = AmbientBlurDiagnostics();
  final _ambientComposition = ValueNotifier(AmbientComposition.direct);

  late PlaybackModel? currentPlaybackModel = ref.read(playBackModel);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    //Don't manage the wakelock on desktop focus loss
    if (!(AdaptiveLayout.of(context).isDesktop || kIsWeb)) {
      if (state == AppLifecycleState.resumed) {
        // Android drops the keep-screen-on flag on resume; re-apply it.
        ref.read(videoPlayerProvider).reassertWakelock();
      }
    }
  }

  @override
  void dispose() {
    _overlayVisible.dispose();
    _ambientComposition.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _orientation.exit(this);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _orientation = ref.read(playbackOrientationProvider);
    _orientation.enter(this, ref.read(videoPlayerSettingsProvider).allowedOrientations);
    Future.microtask(() {
      if (!mounted) return;
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.fullScreen));
      return ref.read(videoPlayerSettingsProvider.notifier).setSavedBrightness();
    });
  }

  @override
  Widget build(BuildContext context) {
    final globalFill = ref.watch(videoPlayerSettingsProvider.select((value) => value.fillScreen));
    final globalFit = ref.watch(videoPlayerSettingsProvider.select((value) => value.videoFit));
    final mobile = _orientation.isAndroidPhone;
    final zoom = mobile ? ref.watch(phoneZoomProvider) : PhoneZoom.automatic;
    final locked = mobile && ref.watch(phoneLockedProvider);
    final fillScreen = mobile ? zoom == PhoneZoom.fill : globalFill;
    final videoFit = mobile ? BoxFit.contain : globalFit;

    final playerController = ref.watch(videoPlayerProvider.select((value) => value));

    final gesture = kIsWeb && ref.watch(remoteControlProvider.select((s) => s.receivingEnabled))
        ? playerController.needsPlayGesture
        : null;

    //Watch playbackModel type changes to switch between normal players
    ref.listen(
      playBackModel,
      (previous, next) {
        if (next == null) return;
        if (previous.runtimeType != next.runtimeType) {
          setState(() {
            currentPlaybackModel = next;
            errorPlaying = false;
          });
        }
      },
    );

    ref.listen(
      videoPlayerSettingsProvider.select((value) => value.allowedOrientations),
      (previous, next) {
        if (previous != next) {
          _orientation.update(this, next);
        }
      },
    );

    final playerDisposed = ref.watch(mediaPlaybackProvider.select((value) => value.state == VideoPlayerState.disposed));
    final pip = ref.watch(pipStateProvider).asData?.value ?? false;
    final video = playerDisposed
        ? const SizedBox.shrink()
        : CenteredVideoViewport(
            child: playerController.videoWidget(
              const Key("VideoPlayer"),
              fillScreen && (mobile || MediaQuery.orientationOf(context) == Orientation.landscape) ? BoxFit.cover : videoFit,
            ),
          );
    final ambientEnabled = ref.watch(videoPlayerSettingsProvider.select((value) => value.ambientBlur));
    final ambientPlaying = ref.watch(mediaPlaybackProvider.select((value) => value.playing && !value.buffering));
    final source = playerController.ambientFrameSource;
    final phone = _orientation.isAndroidPhone && playerController.backend == PlayerOptions.libMPV;
    final fitMovie = phone && !playerDisposed && !pip && !fillScreen &&
        videoFit == BoxFit.contain && MediaQuery.orientationOf(context) == Orientation.landscape;
    final player = ValueListenableBuilder<AmbientComposition>(
      valueListenable: _ambientComposition,
      child: phone
          ? PhoneMovieViewport(
              enabled: fitMovie && zoom != PhoneZoom.original,
              cinema: zoom == PhoneZoom.cinema,
              playing: ambientPlaying,
              source: source,
              child: video,
            )
          : video,
      builder: (context, composition, child) => Consumer(
        child: child,
        builder: (context, ref, child) {
          final appearance = ref.watch(ambientAppearanceProvider);
          final interval = ref.watch(ambientIntervalProvider);
          final work = ref.watch(ambientWorkProvider);
          final automatic = ref.watch(smoothAmbientProvider);
          final sync = ref.watch(videoPlayerSettingsProvider.select((settings) => settings.ambientSyncToPlayback));
          return AmbientBlur(
            topBottom: ref.watch(ambientTopBottomProvider),
            enabled: ambientEnabled && work != AmbientWork.suspended,
            maxCaptureDimension: work.captureDimension,
            playing: ambientPlaying,
            composition: composition,
            diagnostics: _ambientDiagnostics,
            opacity: appearance.intensity,
            spread: appearance.spread,
            duration: work.interval(ambientIntervalDuration(interval), automatic: automatic),
            synchronizeToPlayback: automatic || sync,
            frameSource: source,
            captureFrame: kIsWeb ? playerController.captureAmbientFrame : null,
            child: child!,
          );
        },
      ),
    );

    return BackIntentDpad(
      child: Material(
        color: Colors.black,
        child: Theme(
          data: JmsCinematicStyle.theme(ThemesData.of(context).dark),
          child: Container(
            color: Colors.black,
            child: GestureDetector(
              onScaleStart: (_) => lastScale = 1.0,
              onScaleUpdate: (details) {
                if (!locked && (!mobile || details.pointerCount >= 2)) lastScale = details.scale;
              },
              onScaleEnd: (details) {
                final threshold = phone ? .04 : 0.0;
                if (locked) return;
                if (mobile && (lastScale - 1.0).abs() > .04) {
                  ref.read(phonePlayerPreferencesProvider.notifier).setZoom(
                    ref.read(playBackModel)?.item.id, lastScale > 1 ? PhoneZoom.fill : PhoneZoom.original,
                  );
                } else if (!mobile && lastScale < 1.0 - threshold) {
                  ref.read(videoPlayerSettingsProvider.notifier).setFillScreen(false, context: context);
                } else if (!mobile && lastScale > 1.0 + threshold) {
                  ref.read(videoPlayerSettingsProvider.notifier).setFillScreen(true, context: context);
                }
                lastScale = 1.0;
              },
              child: Stack(children: [
                switch (currentPlaybackModel) {
                  TvPlaybackModel _ => VideoPlayerGuideWrapper(
                      key: const Key("VideoPlayerGuideWrapper"),
                      child: player,
                    ),
                  _ => VideoPlayerNextWrapper(
                      video: ValueListenableBuilder<bool>(
                        valueListenable: _overlayVisible,
                        child: player,
                        builder: (context, visible, child) {
                          final size = MediaQuery.sizeOf(context);
                          return AnimatedPadding(
                            duration: const Duration(milliseconds: 250),
                            curve: Curves.easeOutCubic,
                            padding: EdgeInsets.only(
                              bottom: !pip && visible && usesPortraitPlayer(size) ? size.height * .38 : 0,
                            ),
                            child: child,
                          );
                        },
                      ),
                      controlsBuilder: (nextUpVisible) => DesktopControls(
                        nextUpVisible: nextUpVisible,
                        onOverlayChanged: (visible) => _overlayVisible.value = visible,
                      ),
                      overlays: [
                        if (errorPlaying || ref.watch(mediaPlaybackProvider.select((state) => state.errorPlaying)))
                          const _VideoErrorWidget(),
                      ],
                    ),
                },
                if (!pip) const SyncPlayReactionOverlay(),
                PlaybackDiagnostics(ambient: _ambientDiagnostics, composition: _ambientComposition),
                if (gesture != null && !pip && !playerDisposed && !errorPlaying)
                  Center(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: gesture,
                      builder: (context, blocked, _) => blocked
                          ? FilledButton.icon(
                              icon: const Icon(Icons.play_arrow),
                              onPressed: () => unawaited(playerController.playFromGesture()),
                              label: Text(Localizations.localeOf(context).languageCode == 'zh'
                                  ? '點一下開始播放'
                                  : 'Tap to start playback'),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoErrorWidget extends StatelessWidget {
  const _VideoErrorWidget();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.error_rounded,
            size: 46,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(width: 8),
          Text(
            "Error playing file",
            style: Theme.of(context).textTheme.headlineMedium,
          ),
        ],
      ),
    );
  }
}
