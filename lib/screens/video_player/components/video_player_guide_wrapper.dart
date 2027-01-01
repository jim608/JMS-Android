import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/items/channel_program.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/tv_playback_model.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/live_tv/live_tv_guide.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/video_player/components/player_controller_navigation.dart';
import 'package:jms/screens/video_player/tv_player_controls.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/localization_helper.dart';

class VideoPlayerGuideWrapper extends StatefulWidget {
  final Widget child;
  const VideoPlayerGuideWrapper({required this.child, super.key});

  @override
  State<VideoPlayerGuideWrapper> createState() => _VideoPlayerGuideWrapperState();
}

class _VideoPlayerGuideWrapperState extends State<VideoPlayerGuideWrapper> {
  bool guideVisible = false;

  @override
  Widget build(BuildContext context) {
    final animDuration = InterfaceMotion.of(context);
    return AnimatedContainer(
      duration: animDuration,
      curve: Curves.easeOutCubic,
      color: guideVisible ? Theme.of(context).colorScheme.surface : Colors.transparent,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topRight,
            child: AnimatedSwitcher(
              duration: animDuration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: guideVisible
                  ? TvGuidePanel(
                      closeGuide: () => setState(() {
                        guideVisible = false;
                      }),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
          FocusButton(
            onTap: () {
              if (!guideVisible) return;
              setState(() {
                guideVisible = false;
              });
            },
            child: Container(
              color: Colors.black,
              child: AnimatedFractionallySizedBox(
                duration: animDuration,
                curve: Curves.easeOutCubic,
                widthFactor: guideVisible ? 0.5 : 1.0,
                heightFactor: guideVisible ? 0.5 : 1.0,
                alignment: Alignment.topLeft,
                child: widget.child,
              ),
            ),
          ),
          if (!guideVisible)
            Visibility.maintain(
              visible: !guideVisible,
              child: ExcludeFocusTraversal(
                excluding: guideVisible,
                child: IgnorePointer(
                  ignoring: guideVisible,
                  child: TvPlayerControls(
                    showGuide: (value) {
                      setState(() {
                        guideVisible = value;
                      });
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class TvGuidePanel extends ConsumerStatefulWidget {
  final Function() closeGuide;
  const TvGuidePanel({super.key, required this.closeGuide});

  @override
  ConsumerState<TvGuidePanel> createState() => _TvGuidePanelState();
}

class _TvGuidePanelState extends ConsumerState<TvGuidePanel> {
  ({ChannelProgram program, ChannelModel channel})? _selection;
  final _timeline = ScrollController();
  final _close = FocusNode(debugLabel: 'Close TV guide');

  @override
  void dispose() {
    _close.dispose();
    _timeline.dispose();
    super.dispose();
  }

  void _watch(ChannelModel channel) {
    ref.read(playbackModelHelper).loadTVChannel(channel);
    widget.closeGuide();
  }

  @override
  Widget build(BuildContext context) {
    final active = ref.watch(
      playBackModel.select(
        (model) => model is TvPlaybackModel ? (channel: model.channel, program: model.playingProgram) : null,
      ),
    );
    ref.listen(
      playBackModel.select((model) => model is TvPlaybackModel ? model.channel.id : null),
      (_, _) => _selection = null,
    );
    ref.listen(serverUrlProvider, (_, _) => widget.closeGuide());
    ref.listen(userProvider.select((value) => (value?.id, value?.credentials)), (_, _) => widget.closeGuide());
    final program = _selection?.program ?? active?.program;
    final channel = _selection?.channel ?? active?.channel;
    final subtitle = program?.subLabel(context.localized);
    final watch = program?.startDate.isAfter(DateTime.now()) == true
        ? context.localized.watchChannel(channel?.name ?? '')
        : context.localized.watch;
    final text = Theme.of(context).textTheme;

    void confirm(ChannelProgram program, ChannelModel channel) {
      if (channel.id != active?.channel.id) confirmLiveChannel(ref, program, channel, () => _watch(channel));
    }

    final guide = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: FractionallySizedBox(
            widthFactor: .5,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      key: ValueKey((channel?.id, program?.id)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              if (channel?.images?.primary != null)
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(end: 8),
                                  child: SizedBox.square(
                                    dimension: 40,
                                    child: JmsImage(image: channel?.images?.primary, fit: BoxFit.contain),
                                  ),
                                ),
                              Expanded(
                                child: Text(
                                  channel?.name ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.labelLarge,
                                ),
                              ),
                            ],
                          ),
                          if (program != null) Text(program.name, style: text.titleLarge),
                          if (subtitle != null && subtitle != program?.name) Text(subtitle),
                          if (program?.images?.primary != null || program?.overview?.isNotEmpty == true)
                            const Divider(),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (program?.images?.primary != null)
                                Flexible(
                                  flex: 2,
                                  child: Padding(
                                    padding: const EdgeInsetsDirectional.only(end: 10),
                                    child: AspectRatio(
                                      aspectRatio: .75,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          borderRadius: JmsTheme.defaultPosterDecoration.borderRadius,
                                        ),
                                        foregroundDecoration: JmsTheme.defaultPosterDecoration,
                                        clipBehavior: Clip.antiAlias,
                                        child: JmsImage(image: program?.images?.primary, fit: BoxFit.cover),
                                      ),
                                    ),
                                  ),
                                ),
                              if (program?.overview?.isNotEmpty == true)
                                Expanded(flex: 3, child: Text(program!.overview!, style: text.bodyMedium)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 260 || MediaQuery.textScalerOf(context).scale(16) > 26;
                      final play = channel == null ? null : () => _watch(channel);
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        spacing: 8,
                        children: [
                          IconButton(
                            focusNode: _close,
                            tooltip: context.localized.close,
                            onPressed: widget.closeGuide,
                            icon: const Icon(Icons.close),
                          ),
                          if (compact)
                            IconButton.filled(tooltip: watch, onPressed: play, icon: const Icon(Icons.play_arrow))
                          else
                            Flexible(
                              child: FilledButton(
                                onPressed: play,
                                child: Text(watch, maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: LiveTvGuide(
            horizontalScrollController: _timeline,
            currentChannel: active?.channel,
            selectedProgram: program,
            onProgramSelected: (program, channel) {
              if (_selection?.program.id == program.id && _selection?.channel.id == channel.id) {
                confirm(program, channel);
              } else {
                setState(() => _selection = (program: program, channel: channel));
              }
            },
            onLongPressProgram: confirm,
          ),
        ),
      ],
    );
    return PlayerControllerNavigation.panel(
      enabled: AdaptiveLayout.of(context).controllerMode,
      primaryControl: _close,
      onDismiss: widget.closeGuide,
      child: guide,
    );
  }
}
