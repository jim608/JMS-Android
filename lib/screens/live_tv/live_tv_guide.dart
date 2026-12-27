import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/items/channel_program.dart';
import 'package:jms/providers/live_tv_provider.dart';
import 'package:jms/screens/live_tv/widgets/channel_row.dart';
import 'package:jms/screens/live_tv/widgets/guide_constants.dart';
import 'package:jms/screens/live_tv/widgets/timeline_header.dart';
import 'package:jms/screens/shared/default_alert_dialog.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/jms_smooth_scroll.dart';

Future<void> confirmLiveChannel(WidgetRef ref, ChannelProgram program, ChannelModel channel, VoidCallback accept) {
  final context = ref.context;
  return showDefaultAlertDialog(
    context,
    context.localized.switchChannel,
    context.localized.switchChannelDesc(program.name, channel.name),
    (dialog) {
      Navigator.of(dialog).pop();
      if (context.mounted && ref.read(liveTvProvider).channels.any((item) => identical(item, channel))) accept();
    },
    context.localized.watch,
    (dialog) => Navigator.of(dialog).pop(),
    context.localized.decline,
  );
}

class LiveTvGuide extends ConsumerStatefulWidget {
  final ChannelModel? currentChannel;
  final ChannelProgram? selectedProgram;
  final ScrollController horizontalScrollController;
  final Function(ChannelProgram program, ChannelModel channel)? onProgramSelected;
  final Function(ChannelProgram program, ChannelModel channel)? onLongPressProgram;
  const LiveTvGuide({
    this.currentChannel,
    this.selectedProgram,
    required this.horizontalScrollController,
    this.onProgramSelected,
    this.onLongPressProgram,
    super.key,
  });

  @override
  ConsumerState<LiveTvGuide> createState() => _LiveTvGuideState();
}

class _LiveTvGuideState extends ConsumerState<LiveTvGuide> {
  final ScrollController _verticalScrollController = JmsSmoothScrollController();
  String? _lastScrolledChannelId;
  Timer? _nowTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeScrollToSelection());
    _startNowTimer();
  }

  void _startNowTimer() {
    _nowTimer?.cancel();
    final now = DateTime.now();
    final nextMinute = DateTime(now.year, now.month, now.day, now.hour, now.minute).add(const Duration(minutes: 1));
    final initialDelay = nextMinute.difference(now);
    _nowTimer = Timer(initialDelay, () {
      if (!mounted) return;
      setState(() {});
      _nowTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (!mounted) return;
        setState(() {});
      });
    });
  }

  @override
  void dispose() {
    _verticalScrollController.dispose();
    _nowTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LiveTvGuide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentChannel?.id != widget.currentChannel?.id ||
        oldWidget.selectedProgram?.id != widget.selectedProgram?.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeScrollToSelection());
    }
  }

  void _maybeScrollToSelection() {
    if (!mounted || widget.currentChannel == null || !_verticalScrollController.hasClients) return;
    final state = ref.read(liveTvProvider);
    final channels = state.channels;

    final channelIndex = channels.indexWhere((c) => c.id == widget.currentChannel!.id);
    if (channelIndex >= 0 && _lastScrolledChannelId != widget.currentChannel!.id) {
      final target = (channelIndex * GuideConstants.channelRowHeight).clamp(
        0.0,
        _verticalScrollController.position.maxScrollExtent,
      );
      if (MediaQuery.disableAnimationsOf(context)) {
        _verticalScrollController.jumpTo(target);
      } else {
        _verticalScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
      _lastScrolledChannelId = widget.currentChannel!.id;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(liveTvProvider);

    final channels = state.channels;
    if (widget.currentChannel != null && _lastScrolledChannelId != widget.currentChannel?.id && channels.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeScrollToSelection());
    }
    final startDate = state.startDate;
    final endDate = state.endDate;

    final now = DateTime.now();
    final timelineWidth = (endDate.difference(startDate).inMinutes * GuideConstants.widthPerMinute).toDouble();
    final nowLeftRaw = (now.difference(startDate).inMinutes * GuideConstants.widthPerMinute).toDouble();
    final nowLeft = nowLeftRaw.clamp(0.0, timelineWidth);

    final timeLineTopPadding = 60.0;

    final timeLabels = _generateTimeLabels(startDate, endDate, 30);

    return Container(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(8.0)),
      width: double.infinity,
      child: Stack(
        children: [
          Column(
            children: [
              TimelineHeader(
                horizontalScrollController: widget.horizontalScrollController,
                startDate: startDate,
                endDate: endDate,
                timeLabels: timeLabels,
                timelineWidth: timelineWidth,
                now: now,
                nowLeft: nowLeft,
                timeLineTopPadding: timeLineTopPadding,
              ),
              Container(
                height: 1,
                width: double.infinity,
                color: Theme.of(context).colorScheme.onSurface.withAlpha(50),
              ),
              Expanded(
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  controller: _verticalScrollController,
                  itemCount: channels.length,
                  itemExtent: GuideConstants.channelRowHeight,
                  itemBuilder: (context, index) {
                    final channel = channels[index];
                    final selected = channel.id == widget.currentChannel?.id;
                    return RepaintBoundary(
                      key: ValueKey(channel.id),
                      child: SizedBox(
                        height: GuideConstants.channelRowHeight,
                        child: Row(
                          children: [
                            Container(
                              width: GuideConstants.leftColumnWidth,
                              height: GuideConstants.channelRowHeight,
                              alignment: Alignment.center,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? Theme.of(context).colorScheme.primaryContainer
                                        : Theme.of(context).colorScheme.surfaceContainer,
                                    borderRadius: BorderRadius.circular(8.0),
                                  ),
                                  alignment: Alignment.center,
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: channel.images?.primary != null
                                        ? Semantics(
                                            label: channel.name,
                                            child: AspectRatio(
                                              aspectRatio: 1,
                                              child: JmsImage(image: channel.images?.primary, fit: BoxFit.contain),
                                            ),
                                          )
                                        : Text(
                                            channel.name,
                                            textAlign: TextAlign.center,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: ChannelRow(
                                channel: channel,
                                selectedProgram: widget.selectedProgram,
                                onProgramSelected: (program) => widget.onProgramSelected?.call(program, channel),
                                onLongPressProgram: (program) => widget.onLongPressProgram?.call(program, channel),
                                timelineStart: startDate,
                                timelineEnd: endDate,
                                header: widget.horizontalScrollController,
                                loading: state.loadingChannelIds.contains(channel.id),
                                loaded: state.loadedChannelIds.contains(channel.id),
                                failed: state.failedChannelIds.contains(channel.id),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          AnimatedBuilder(
            animation: widget.horizontalScrollController,
            builder: (context, child) {
              final scrollOffset = widget.horizontalScrollController.hasClients
                  ? widget.horizontalScrollController.offset
                  : 0.0;
              final start = (GuideConstants.leftColumnWidth + nowLeft - scrollOffset);
              final lineStart = start.clamp(
                GuideConstants.leftColumnWidth,
                GuideConstants.leftColumnWidth + timelineWidth,
              );
              final bubbleStart = (start - 24).clamp(
                GuideConstants.leftColumnWidth,
                GuideConstants.leftColumnWidth + timelineWidth,
              );
              return Stack(
                children: [
                  PositionedDirectional(
                    start: lineStart - 2,
                    top: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Container(width: 2, color: Theme.of(context).colorScheme.primary.withAlpha(200)),
                    ),
                  ),
                  PositionedDirectional(
                    start: bubbleStart,
                    top: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 4.0),
                      decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(4.0)),
                      child: Text(
                        "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}",
                        style: Theme.of(
                          context,
                        ).textTheme.bodyMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

List<DateTime> _generateTimeLabels(DateTime start, DateTime end, int intervalMinutes) {
  DateTime alignToInterval(DateTime dt) {
    return dt.subtract(
      Duration(
        minutes: dt.minute % intervalMinutes,
        seconds: dt.second,
        milliseconds: dt.millisecond,
        microseconds: dt.microsecond,
      ),
    );
  }

  final labels = <DateTime>[];
  for (
    var t = alignToInterval(start);
    t.isBefore(end.add(const Duration(minutes: 1)));
    t = t.add(Duration(minutes: intervalMinutes))
  ) {
    labels.add(t);
  }
  return labels;
}
