import 'package:material_ui/material_ui.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/player_notice.dart';
import 'package:jms/util/input_handler.dart';
import 'package:jms/util/localization_helper.dart';

/// Controller to trigger the seek indicator from outside (e.g., double-tap).
/// The parent widget creates this controller and passes it to [VideoPlayerSeekIndicator],
/// then calls [seekBack] or [seekForward] to trigger the indicator.
class SeekIndicatorController {
  VoidCallback? _seekBack;
  VoidCallback? _seekForward;

  void seekBack() => _seekBack?.call();
  void seekForward() => _seekForward?.call();
}

class VideoPlayerSeekIndicator extends ConsumerStatefulWidget {
  final SeekIndicatorController? controller;

  const VideoPlayerSeekIndicator({this.controller, super.key});
  @override
  ConsumerState<ConsumerStatefulWidget> createState() => VideoPlayerSeekIndicatorState();
}

class VideoPlayerSeekIndicatorState extends ConsumerState<VideoPlayerSeekIndicator> {
  RestartableTimer? timer;

  int seekPosition = 0;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    widget.controller?._seekBack = seekBack;
    widget.controller?._seekForward = seekForward;
  }

  void _detach(SeekIndicatorController? controller) {
    if (controller == null) return;
    if (controller._seekBack == seekBack) controller._seekBack = null;
    if (controller._seekForward == seekForward) {
      controller._seekForward = null;
    }
  }

  @override
  void didUpdateWidget(VideoPlayerSeekIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      _detach(oldWidget.controller);
      _attach();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    _detach(widget.controller);
    super.dispose();
  }

  void onSeekEnd() {
    timer = null;
    final delta = seekPosition;
    if (delta == 0) return;
    setState(() => seekPosition = 0);
    final mediaPlayback = ref.read(mediaPlaybackProvider);
    final newPosition = (mediaPlayback.position.inSeconds + delta).clamp(0, mediaPlayback.duration.inSeconds);
    ref.read(videoPlayerProvider).seek(Duration(seconds: newPosition));
  }

  void onSeekStart(int value) {
    setState(() => seekPosition += value);
    if (seekPosition == 0) {
      timer?.cancel();
      timer = null;
    } else if (timer == null) {
      timer = RestartableTimer(const Duration(milliseconds: 500), onSeekEnd);
    } else {
      timer?.reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isForward = seekPosition > 0;
    final displayValue = seekPosition.abs();

    return InputHandler<VideoHotKeys>(
      autoFocus: false,
      listenRawKeyboard: true,
      keyMap: ref.watch(videoPlayerSettingsProvider.select((value) => value.currentShortcuts)),
      keyMapResult: (result) => _onKey(result),
      child: PlayerNotice(
        message: displayValue == 0
            ? null
            : (
                icon: isForward ? IconsaxPlusLinear.forward : IconsaxPlusLinear.backward,
                label: "$displayValue ${context.localized.seconds(displayValue)}",
                inverted: false,
              ),
      ),
    );
  }

  void seekBack() {
    final seconds = -ref.read(
      userProvider.select(
        (value) => (value?.userSettings?.skipBackDuration ?? UserSettings().skipBackDuration).inSeconds,
      ),
    );
    onSeekStart(seconds);
  }

  void seekForward() {
    final seconds = ref.read(
      userProvider.select(
        (value) => (value?.userSettings?.skipForwardDuration ?? UserSettings().skipForwardDuration).inSeconds,
      ),
    );
    onSeekStart(seconds);
  }

  bool _onKey(VideoHotKeys value) {
    switch (value) {
      case VideoHotKeys.seekForward:
        seekForward();
        return true;
      case VideoHotKeys.seekBack:
        seekBack();
        return true;
      default:
        return false;
    }
  }
}
