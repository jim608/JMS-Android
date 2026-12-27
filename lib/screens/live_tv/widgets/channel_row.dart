import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/items/channel_program.dart';
import 'package:jms/providers/live_tv_provider.dart';
import 'package:jms/screens/live_tv/widgets/guide_constants.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/jms_smooth_scroll.dart';
import 'package:jms/util/localization_helper.dart';

class ChannelRow extends ConsumerStatefulWidget {
  final ChannelProgram? selectedProgram;
  final ChannelModel channel;
  final DateTime timelineStart;
  final DateTime timelineEnd;
  final ScrollController header;
  final bool loading, loaded, failed;
  final ValueChanged<ChannelProgram>? onProgramSelected;
  final ValueChanged<ChannelProgram>? onLongPressProgram;
  const ChannelRow({
    this.selectedProgram,
    required this.channel,
    required this.timelineStart,
    required this.timelineEnd,
    required this.header,
    required this.loading,
    required this.loaded,
    required this.failed,
    this.onProgramSelected,
    this.onLongPressProgram,
    super.key,
  });

  bool get needsPrograms => !loaded && !loading && !failed && channel.programs.isEmpty;

  @override
  ConsumerState<ChannelRow> createState() => _ChannelRowState();
}

class _ChannelRowState extends ConsumerState<ChannelRow> {
  // Buffer a full hour on either side so remote focus can advance off screen.
  static const _step = GuideConstants.widthPerMinute * 60;
  late final ScrollController _lane;
  late int _segment;
  bool _following = false;
  double get _offset => widget.header.hasClients ? widget.header.offset : widget.header.initialScrollOffset;

  @override
  void initState() {
    super.initState();
    _segment = _offset ~/ _step;
    _lane = JmsSmoothScrollController(initialScrollOffset: _offset, keepScrollOffset: false)..addListener(_drive);
    widget.header.addListener(_follow);
    _loadIfNeeded();
  }

  @override
  void didUpdateWidget(ChannelRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.header != widget.header) {
      oldWidget.header.removeListener(_follow);
      widget.header.addListener(_follow);
    }
    if (oldWidget.header != widget.header || oldWidget.channel.programs.isEmpty && widget.channel.programs.isNotEmpty) {
      _segment = _offset ~/ _step;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _follow();
      });
    }
    if (oldWidget.channel.id != widget.channel.id || !oldWidget.needsPrograms) _loadIfNeeded();
  }

  @override
  void dispose() {
    widget.header.removeListener(_follow);
    _lane.dispose();
    super.dispose();
  }

  void _loadIfNeeded() {
    if (!widget.needsPrograms) return;
    scheduleMicrotask(() {
      if (mounted && widget.needsPrograms) _fetch();
    });
  }

  void _fetch() => unawaited(ref.read(liveTvProvider.notifier).fetchPrograms(widget.channel));

  void _follow() {
    if (!_lane.hasClients || _lane.offset == _offset) return;
    _following = true;
    try {
      _lane.jumpTo(_offset);
    } finally {
      _following = false;
    }
  }

  void _drive() {
    final offset = _lane.offset;
    if (!_following && widget.header.hasClients && _offset != offset) widget.header.jumpTo(offset);
    final segment = offset ~/ _step;
    if (_segment != segment) setState(() => _segment = segment);
  }

  void _reveal(double left) {
    if (!widget.header.hasClients) return;
    final position = widget.header.position;
    final target = (left - GuideConstants.widthPerMinute * 10).clamp(0.0, position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(target);
    } else {
      position.animateTo(target, duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loading) return const Center(child: CircularProgressIndicator());
    final programs = widget.channel.programs;
    if (programs.isEmpty) {
      return Center(
        child: widget.failed
            ? OutlinedButton(
                onPressed: _fetch,
                child: Text(context.localized.retry, maxLines: 1, overflow: TextOverflow.ellipsis),
              )
            : Text(
                context.localized.noPrograms,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
      );
    }
    final start = widget.timelineStart;
    final end = widget.timelineEnd;
    const scale = GuideConstants.widthPerMinute / 60;
    final width = end.difference(start).inSeconds * scale;
    final now = DateTime.now();
    return LayoutBuilder(
      builder: (context, constraints) {
        final before = (_segment - 1) * _step;
        final after = (_segment + 2) * _step + constraints.maxWidth;
        final cards = <Widget>[];
        for (final (i, program) in programs.indexed) {
          final left = program.startDate.difference(start).inSeconds * scale;
          final right = program.endDate.difference(start).inSeconds * scale;
          if (right <= 0 || left >= width || right <= left) continue;
          final selected = widget.selectedProgram?.id == program.id;
          if (!selected && (left > after || right < before)) continue;
          final x = left.clamp(0.0, width);
          final w = (right.clamp(0.0, width) - x).clamp(GuideConstants.padding, width);
          cards.add(
            PositionedDirectional(
              key: ValueKey((i, program.id)),
              start: x,
              top: GuideConstants.padding / 2,
              bottom: 0,
              width: w,
              child: _card(
                program,
                selected,
                program.endDate.isBefore(now),
                x,
                w,
                i == 0 || programs[i - 1].name != program.name,
              ),
            ),
          );
        }
        return SingleChildScrollView(
          controller: _lane,
          scrollDirection: Axis.horizontal,
          physics: const ClampingScrollPhysics(),
          child: SizedBox(
            width: width,
            height: GuideConstants.channelRowHeight,
            child: Stack(children: cards),
          ),
        );
      },
    );
  }

  Widget _card(ChannelProgram program, bool selected, bool past, double x, double width, bool first) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final ink = selected ? colors.onPrimaryContainer : colors.onSurface;
    final large = MediaQuery.textScalerOf(context).scale(16) > 21;
    final subtitle = program.subLabel(context.localized);
    final time = "${_clock(program.startDate)} – ${_clock(program.endDate)}";
    final label = [program.name, if (subtitle != program.name) subtitle, time].join(', ');
    return Semantics(
      label: label,
      button: true,
      child: Opacity(
        opacity: past ? .65 : 1,
        child: FocusButton(
          onTap: () => widget.onProgramSelected?.call(program),
          onLongPress: () => widget.onLongPressProgram?.call(program),
          autoFocus: selected && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
          borderRadius: BorderRadius.circular(8),
          onFocusChanged: (focus) {
            if (focus) _reveal(x);
          },
          child: ExcludeSemantics(
            child: Container(
              margin: const EdgeInsetsDirectional.only(end: GuideConstants.padding),
              decoration: BoxDecoration(
                color: colorFromString(program.name, inPast: past, selectedProgram: selected),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: ink.withAlpha(past ? 35 : 55)),
              ),
              clipBehavior: Clip.antiAlias,
              child: width < 38
                  ? null
                  : Row(
                      children: [
                        if (first && width > 180 && program.images?.primary != null)
                          AspectRatio(
                            aspectRatio: .7,
                            child: JmsImage(image: program.images?.primary, fit: BoxFit.cover),
                          ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Flexible(
                                  flex: large ? 1 : 2,
                                  child: Text(
                                    program.name,
                                    style: text.titleMedium?.copyWith(color: ink, fontWeight: FontWeight.bold),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (!large && program.name != subtitle)
                                  Flexible(
                                    child: Text(
                                      subtitle,
                                      style: text.bodyMedium?.copyWith(color: ink),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                Flexible(
                                  child: Text(
                                    time,
                                    style: text.bodySmall?.copyWith(color: ink),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  String _clock(DateTime time) => "${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}";

  Color colorFromString(String input, {bool inPast = false, bool selectedProgram = false}) {
    if (selectedProgram) {
      return Theme.of(context).colorScheme.primaryContainer;
    }
    final hash = input.codeUnits.fold(0, (prev, elem) => prev + elem);
    final r = (hash * 123) % 256;
    final g = (hash * 456) % 256;
    final b = (hash * 789) % 256;

    final base = Theme.of(context).colorScheme.surfaceContainer;
    final generated = Color.fromARGB(255, r, g, b);

    final harmonized = generated.harmonizeWith(base);

    return Color.lerp(base, harmonized, inPast ? 0.25 : 0.05) ?? harmonized;
  }
}
