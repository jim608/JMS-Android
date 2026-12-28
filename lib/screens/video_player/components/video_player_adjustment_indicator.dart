import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/screens/video_player/components/player_notice.dart';
import 'package:jms/screens/video_player/components/video_volume_slider.dart' show volumeIcon;
import 'package:jms/util/localization_helper.dart';

/// One feedback surface for settings that occupy the center of the video.
/// The TV layout shows only volume here and has its own controls for the rest.
class VideoPlayerAdjustmentIndicator extends ConsumerStatefulWidget {
  const VideoPlayerAdjustmentIndicator({this.volumeOnly = false, super.key});
  final bool volumeOnly;

  @override
  ConsumerState<VideoPlayerAdjustmentIndicator> createState() => _AdjustmentState();
}

class _AdjustmentState extends ConsumerState<VideoPlayerAdjustmentIndicator> {
  Timer? _timer;
  ({IconData icon, String Function(AppLocalizations) label, bool inverted})? _notice;

  void _show(IconData icon, String Function(AppLocalizations) label, {bool inverted = false}) {
    _timer?.cancel();
    setState(() {
      _notice = (icon: icon, label: label, inverted: inverted);
      _timer = Timer(const Duration(seconds: 1), () {
        setState(() {
          _timer = null;
          _notice = null;
        });
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(videoPlayerSettingsProvider.select((s) => s.internalVolume), (_, value) {
      _show(volumeIcon(value), (text) => text.volumeIndicator(value.round()));
    });
    if (!widget.volumeOnly) {
      ref.listen(videoPlayerSettingsProvider.select((s) => s.screenBrightness), (_, value) {
        if (value == null) return;
        _show(IconsaxPlusLinear.sun_1, (text) => text.brightnessIndicator((value * 100).round()));
      });
      ref.listen(playbackRateProvider, (_, value) {
        final icon = switch (value) {
          < 1 => IconsaxPlusBroken.flash,
          1 => IconsaxPlusLinear.flash_slash,
          _ => IconsaxPlusLinear.flash,
        };
        _show(icon, (text) => text.speedIndicator(value), inverted: value < 1);
      });
      ref.listen(subtitleTimingOffsetProvider, (previous, next) {
        if (previous == next) return;
        final ms = next.inMilliseconds;
        _show(IconsaxPlusLinear.textalign_left, (text) => '${text.subtitleOffset} ${ms < 0 ? '' : '+'}${ms}ms');
      });
    }

    final notice = _notice;
    return PlayerNotice(
      message: notice == null
          ? null
          : (icon: notice.icon, label: notice.label(context.localized), inverted: notice.inverted),
    );
  }
}
