import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/pip_provider.dart';
import 'package:jms/providers/playback_orientation_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/wrappers/pip_manager.dart';

class PipLifecycleController extends ConsumerStatefulWidget {
  const PipLifecycleController({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PipLifecycleController> createState() => _PipLifecycleControllerState();
}

class _PipLifecycleControllerState extends ConsumerState<PipLifecycleController> {
  @override
  void initState() {
    super.initState();
    if (pipPlatformSupported) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyCurrent());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ref.read(playbackOrientationProvider).launch(View.of(context));
  }

  void _applyCurrent() {
    if (!mounted) return;
    final state = ref.read(mediaPlaybackProvider).state;
    final autoEnter = ref.read(videoPlayerSettingsProvider).enablePictureInPicture;
    final isAudioPlayback = ref.read(playBackModel)?.isAudioPlayback ?? false;
    _apply(state, autoEnter, isAudioPlayback: isAudioPlayback);
  }

  void _apply(
    VideoPlayerState state,
    bool autoEnter, {
    required bool isAudioPlayback,
  }) {
    final manager = ref.read(pipManagerProvider);
    final autoEnterAllowed = autoEnter && !isAudioPlayback;
    final active = state == VideoPlayerState.fullScreen || state == VideoPlayerState.minimized;
    // Media3 owns a separate Android activity. Auto-entering from Flutter here
    // would put the library or details page on top of the video.
    if (active && ref.read(videoPlayerProvider).backend != PlayerOptions.nativePlayer) {
      manager.enable(aspectWidth: 16.0, aspectHeight: 9.0, autoEnter: autoEnterAllowed);
    } else {
      manager.disable();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!pipPlatformSupported) {
      return widget.child;
    }
    ref.listen<VideoPlayerState>(
      mediaPlaybackProvider.select((v) => v.state),
      (previous, next) {
        if (previous == next) return;
        final autoEnter = ref.read(videoPlayerSettingsProvider).enablePictureInPicture;
        final isAudioPlayback = ref.read(playBackModel)?.isAudioPlayback ?? false;
        _apply(next, autoEnter, isAudioPlayback: isAudioPlayback);
      },
    );
    ref.listen<bool>(
      videoPlayerSettingsProvider.select((v) => v.enablePictureInPicture),
      (previous, next) {
        if (previous == next) return;
        final state = ref.read(mediaPlaybackProvider).state;
        final isAudioPlayback = ref.read(playBackModel)?.isAudioPlayback ?? false;
        _apply(state, next, isAudioPlayback: isAudioPlayback);
      },
    );
    ref.listen<bool>(
      playBackModel.select((value) => value?.isAudioPlayback ?? false),
      (previous, next) {
        if (previous == next) return;
        final state = ref.read(mediaPlaybackProvider).state;
        final autoEnter = ref.read(videoPlayerSettingsProvider).enablePictureInPicture;
        _apply(state, autoEnter, isAudioPlayback: next);
      },
    );

    ref.listen(pipStateProvider, (_, next) {
      if (next.hasValue) ref.read(playbackOrientationProvider).setPip(next.requireValue);
    });
    final inPip = ref.watch(pipStateProvider).asData?.value ?? false;
    final state = ref.watch(mediaPlaybackProvider.select((v) => v.state));
    if (inPip && state == VideoPlayerState.minimized) {
      final player = ref.watch(videoPlayerProvider);
      final video = player.videoWidget(const ValueKey('pip_minimized_video'), BoxFit.contain);
      final subtitle = player.subtitleWidget(false);
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ?video,
            ?subtitle,
          ],
        ),
      );
    }
    return widget.child;
  }
}
