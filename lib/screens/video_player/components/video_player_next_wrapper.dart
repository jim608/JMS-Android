import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:screen_brightness/screen_brightness.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/pip_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/sleep_timer_provider.dart';
import 'package:jms/screens/shared/default_title_bar.dart';
import 'package:jms/screens/video_player/components/player_controller_navigation.dart';
import 'package:jms/screens/video_player/components/subtitle_offset_dialog.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:jms/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:jms/widgets/shared/progress_floating_button.dart';

class VideoPlayerNextWrapper extends ConsumerStatefulWidget {
  final Widget video;
  final Widget Function(bool nextUpVisible) controlsBuilder;
  final List<Widget> overlays;
  const VideoPlayerNextWrapper({
    required this.video,
    required this.controlsBuilder,
    this.overlays = const [],
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoPlayerNextWrapperState();
}

class _VideoPlayerNextWrapperState extends ConsumerState<VideoPlayerNextWrapper> {
  bool _show = false;
  bool _dismissed = false;
  final _playNext = FocusNode(debugLabel: 'Play next video');
  late final _timer = RestartableTimerController(
    const Duration(seconds: 30),
    const Duration(milliseconds: 33),
    onTimeout: _advance,
  );

  void _advance() {
    if (!_show) return;
    _hide();
    final next = ref.read(playBackModel)?.nextVideo;
    if (next != null && !ref.read(sleepTimerProvider).blocksAutoNext) {
      ref.read(playbackModelHelper).loadNewVideo(next);
    }
  }

  void _hide({bool dismissed = true}) {
    _dismissed = dismissed;
    if (!_show) return;
    _timer.cancel();
    setState(() => _show = false);
  }

  bool _nearEnd(MediaPlaybackModel model, AutoNextType type) {
    if (model.state != VideoPlayerState.fullScreen ||
        type == AutoNextType.off ||
        model.duration < const Duration(seconds: 40)) {
      return false;
    }
    if (type == AutoNextType.smart) {
      final credits = ref.read(playBackModel)?.mediaSegments?.outro;
      if (credits != null && model.duration - credits.end < const Duration(seconds: 30)) {
        final maxTime = ref.read(userProvider)?.serverConfiguration?.maxResumePct ?? 90;
        if (credits.end > model.duration * (maxTime / 100)) return model.position >= credits.start;
      }
    }
    return (model.duration - model.position).abs() < const Duration(seconds: 32);
  }

  void _update(MediaPlaybackModel model, AutoNextType type) {
    if (!_nearEnd(model, type)) {
      _hide(dismissed: false);
    } else if (!_show &&
        !_dismissed &&
        model.playing &&
        !model.buffering &&
        !ref.read(sleepTimerProvider).blocksAutoNext &&
        ref.read(playBackModel)?.nextVideo != null) {
      setState(() => _show = true);
      _timer
        ..reset()
        ..play();
    }
  }

  Future<void> _close() async {
    _hide();
    if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.pointer) {
      ScreenBrightness().resetApplicationScreenBrightness();
    } else {
      fullScreenHelper.closeFullScreen(ref);
    }
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(statusBarIconBrightness: ref.read(clientSettingsProvider).statusBarBrightness(context)),
    );
    ref.read(videoPlayerProvider).stop();
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _playNext.dispose();
    _timer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pip = ref.watch(pipStateProvider).asData?.value ?? false;
    ref.listen(
      mediaPlaybackProvider,
      (_, model) => _update(model, ref.read(videoPlayerSettingsProvider).nextVideoType),
    );
    ref.listen(sleepTimerProvider.select((timer) => timer.blocksAutoNext), (_, blocked) {
      if (blocked && _show) _hide();
    });
    ref.listen(videoPlayerSettingsProvider.select((settings) => settings.nextVideoType), (_, type) {
      if (type == AutoNextType.off) _hide(dismissed: false);
    });
    ref.listen(playBackModel, (previous, current) {
      if (previous?.item.id != current?.item.id || (_show && current?.nextVideo == null)) {
        _hide(dismissed: false);
      }
    });
    // Android resizes the surface and reports PiP in separate callbacks.
    // Keep the video and subtitle subtree mounted during both changes.
    final size = MediaQuery.sizeOf(context);
    final compact = pip || size.shortestSide < 224 || size.width < 300;
    final model = _show && !compact ? ref.watch(playBackModel) : null;
    final next = model?.nextVideo;
    final visible = next != null;
    final portrait = size.height > size.width;
    const side = .36;
    const bottom = .46;
    final desktop = visible && AdaptiveLayout.of(context).isDesktop;
    final controllerMode = AdaptiveLayout.of(context).controllerMode;
    final active = visible && !ref.watch(subtitleOffsetVisibleProvider) && (ModalRoute.isCurrentOf(context) ?? true);
    final content = Hero(
      tag: videoPlayerHeroTag,
      child: Padding(
        padding: visible ? MediaQuery.paddingOf(context) : EdgeInsets.zero,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedFractionallySizedBox(
              alignment: Alignment.topLeft,
              widthFactor: visible && !portrait ? 1 - side : 1,
              heightFactor: visible && portrait ? 1 - bottom : 1,
              duration: compact ? Duration.zero : InterfaceMotion.of(context),
              curve: Curves.easeOutCubic,
              child: Column(
                children: [
                  if (visible) _heading(model!.item) else const SizedBox.shrink(),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        widget.video,
                        ExcludeFocus(excluding: active && controllerMode, child: widget.controlsBuilder(visible)),
                        ...widget.overlays,
                      ],
                    ),
                  ),
                  if (visible) _SimpleControls(skip: _advance, playNext: _playNext),
                ],
              ),
            ),
            if (visible)
              FractionallySizedBox(
                alignment: Alignment.bottomRight,
                heightFactor: portrait ? bottom : 1,
                widthFactor: portrait ? 1 : side,
                child: Padding(
                  padding: EdgeInsets.only(top: desktop ? 36 : 0),
                  child: _details(next),
                ),
              ),
            if (desktop) const Align(alignment: Alignment.topRight, child: DefaultTitleBar()),
          ],
        ),
      ),
    );
    // Keep video and subtitles mounted while handing controller input to the
    // countdown. Back cancels it and returns to the current video.
    return PlayerControllerNavigation.panel(
      active: active,
      enabled: controllerMode,
      primaryControl: _playNext,
      onDismiss: _hide,
      child: content,
    );
  }

  Widget _heading(ItemBaseModel item) {
    final text = Theme.of(context).textTheme;
    final label = item.label(context.localized);
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleLarge),
                ),
                if (label != null)
                  Flexible(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall),
                  ),
              ],
            ),
          ),
          IconButton.filledTonal(
            onPressed: _hide,
            tooltip: context.localized.resumeVideo,
            icon: const Icon(IconsaxPlusBold.maximize_4),
          ),
          IconButton.filledTonal(
            onPressed: _close,
            tooltip: context.localized.closeVideo,
            icon: const Icon(IconsaxPlusBold.close_square),
          ),
        ],
      ),
    );
  }

  Widget _details(ItemBaseModel item) {
    final text = Theme.of(context).textTheme;
    final label = item.label(context.localized);
    final movie = item is MovieModel;
    return Card(
      elevation: 10,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.localized.nextUp,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleLarge,
                  ),
                ),
                SizedBox.square(dimension: 45, child: ProgressFloatingButton(controller: _timer)),
              ],
            ),
            const Divider(),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Text(item.title, style: text.titleLarge),
                    if (label != null) Text(label),
                    Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: movie ? 150 : double.infinity),
                        child: AspectRatio(
                          aspectRatio: movie ? .67 : 2.1,
                          child: Card(child: JmsImage(image: item.images?.primary)),
                        ),
                      ),
                    ),
                    Text(context.localized.overview, style: text.titleLarge),
                    Text(item.overview.summary),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SimpleControls extends ConsumerWidget {
  final VoidCallback skip;
  final FocusNode playNext;
  const _SimpleControls({required this.skip, required this.playNext});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(mediaPlaybackProvider.select((state) => state.playing));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.filledTonal(
          onPressed: () => ref.read(videoPlayerProvider).playOrPause(),
          icon: Icon(playing ? IconsaxPlusBold.pause : IconsaxPlusBold.play),
        ),
        IconButton.filledTonal(
          focusNode: playNext,
          onPressed: skip,
          tooltip: context.localized.playNextVideo,
          icon: const Icon(IconsaxPlusBold.next),
        ),
      ],
    );
  }
}
