import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/media_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/playback/tv_playback_model.dart';
import 'package:fladder/providers/pip_provider.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';
import 'package:fladder/widgets/shared/jms_cinematic_style.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/video_player/components/video_player_guide_wrapper.dart';
import 'package:fladder/screens/video_player/components/playback_diagnostics.dart';
import 'package:fladder/screens/video_player/components/centered_video_viewport.dart';
import 'package:fladder/screens/video_player/components/video_player_next_wrapper.dart';
import 'package:fladder/screens/video_player/video_player_controls.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/ambient_interval.dart';
import 'package:fladder/util/themes_data.dart';
import 'package:fladder/widgets/shared/ambient_blur.dart';
import 'package:fladder/widgets/shared/back_intent_dpad.dart';

class VideoPlayer extends ConsumerStatefulWidget {
  const VideoPlayer({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoPlayerState();
}

class _VideoPlayerState extends ConsumerState<VideoPlayer> with WidgetsBindingObserver {
  double lastScale = 0.0;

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
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() {
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.fullScreen));
      final orientations = ref.read(videoPlayerSettingsProvider.select((value) => value.allowedOrientations));
      SystemChrome.setPreferredOrientations(
          orientations?.isNotEmpty == true ? orientations!.toList() : DeviceOrientation.values);
      return ref.read(videoPlayerSettingsProvider.notifier).setSavedBrightness();
    });
  }

  @override
  Widget build(BuildContext context) {
    final fillScreen = ref.watch(videoPlayerSettingsProvider.select((value) => value.fillScreen));
    final videoFit = ref.watch(videoPlayerSettingsProvider.select((value) => value.videoFit));

    final playerController = ref.watch(videoPlayerProvider.select((value) => value));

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
          SystemChrome.setPreferredOrientations(next?.isNotEmpty == true ? next!.toList() : DeviceOrientation.values);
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
              fillScreen ? (MediaQuery.of(context).orientation == Orientation.portrait ? videoFit : BoxFit.cover) : videoFit,
            ),
          );
    final ambientEnabled = ref.watch(videoPlayerSettingsProvider.select((value) => value.ambientBlur));
    final ambientPlaying = ref.watch(mediaPlaybackProvider.select((value) => value.playing && !value.buffering));
    final player = ValueListenableBuilder<AmbientComposition>(
      valueListenable: _ambientComposition,
      child: video,
      builder: (context, composition, child) => Consumer(
        child: child,
        builder: (context, ref, child) {
          final appearance = ref.watch(ambientAppearanceProvider);
          final interval = ref.watch(ambientIntervalProvider);
          final sync = ref.watch(videoPlayerSettingsProvider.select((settings) => settings.ambientSyncToPlayback));
          return AmbientBlur(
            enabled: ambientEnabled,
            playing: ambientPlaying,
            composition: composition,
            diagnostics: _ambientDiagnostics,
            opacity: appearance.intensity,
            spread: appearance.spread,
            duration: ambientIntervalDuration(interval),
            synchronizeToPlayback: sync,
            frameSource: playerController.ambientFrameSource,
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
              onScaleUpdate: (details) {
                lastScale = details.scale;
              },
              onScaleEnd: (details) {
                if (lastScale < 1.0) {
                  ref.read(videoPlayerSettingsProvider.notifier).setFillScreen(false, context: context);
                } else if (lastScale > 1.0) {
                  ref.read(videoPlayerSettingsProvider.notifier).setFillScreen(true, context: context);
                }
                lastScale = 0.0;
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
                PlaybackDiagnostics(ambient: _ambientDiagnostics, composition: _ambientComposition),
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
