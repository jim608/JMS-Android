import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:jms/services/viewing_history.dart';

/// One focusable timeline instead of hundreds of tiny tab stops. The same
/// period selection is accessible by touch, mouse, keyboard or D-pad.
class ViewingTrends extends StatefulWidget {
  const ViewingTrends({super.key, required this.summary, required this.formatDuration});
  final ViewingSummary summary;
  final String Function(int seconds) formatDuration;

  @override
  State<ViewingTrends> createState() => _ViewingTrendsState();
}

class _ViewingTrendsState extends State<ViewingTrends> {
  DialogRoute<DateTime>? _picker;
  ViewingScale _scale = ViewingScale.day;
  late List<ViewingPeriod> _points;
  late DateTime _anchor;
  late int _index, _peak, _run;

  String t(String zh, String en) => Localizations.localeOf(context).languageCode == 'zh' ? zh : en;
  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(ViewingTrends oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.summary != oldWidget.summary) {
      _dismissPicker();
      _reset();
    }
  }

  @override
  void dispose() {
    _dismissPicker();
    super.dispose();
  }

  void _dismissPicker() {
    final dialog = _picker;
    if (dialog == null) return;
    _picker = null;
    // The selected date can disclose the previous account's busiest day.
    scheduleMicrotask(() {
      if (dialog.isActive) dialog.navigator?.removeRoute(dialog);
    });
  }

  void _reset() {
    _scale = ViewingScale.day;
    _points = widget.summary.periods(_scale);
    _index = 0;
    for (var i = 1; i < _points.length; i++) {
      final p = _points[i], best = _points[_index];
      if (p.seconds > best.seconds || (p.seconds == best.seconds && p.items > best.items)) _index = i;
    }
    _anchor = _points[_index].start;
    _peak = _points[_index].seconds;
    _run = widget.summary.longestStreak;
  }

  void _zoom(ViewingScale scale) {
    if (scale == _scale) return;
    setState(() {
      _scale = scale;
      _points = widget.summary.periods(scale);
      _peak = _points.map((p) => p.seconds).reduce(math.max);
      _index = _points.indexWhere((p) => !p.end.isBefore(_anchor));
    });
  }

  Future<void> _jump() async {
    if (_picker != null) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final year = widget.summary.year;
    final picker = DatePickerDialog(initialDate: _anchor, firstDate: DateTime(year), lastDate: DateTime(year, 12, 31));
    final locale = DatePickerTheme.of(context).locale;
    final child = locale == null ? picker : Localizations.override(context: context, locale: locale, child: picker);
    final dialog = DialogRoute<DateTime>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (_) => child,
    );
    _picker = dialog;
    try {
      final picked = await navigator.push(dialog);
      if (!mounted || picked == null || _picker != dialog) return;
      _zoom(ViewingScale.day);
      _select(DateTime.utc(picked.year, picked.month, picked.day).difference(_points.first.start).inDays);
    } finally {
      if (_picker == dialog) _picker = null;
    }
  }

  void _select(int index) {
    if (index == _index || index < 0 || index >= _points.length) return;
    setState(() {
      _index = index;
      _anchor = _points[index].start;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final local = MaterialLocalizations.of(context);
    String dateOf(ViewingPeriod point) => switch (_scale) {
      ViewingScale.day => local.formatMediumDate(point.start),
      ViewingScale.week
          when point.start.year == point.end.year && Localizations.localeOf(context).languageCode == 'zh' =>
        '${local.formatShortDate(point.start)} – ${point.end.month}月${point.end.day}日',
      ViewingScale.week => '${local.formatShortDate(point.start)} – ${local.formatShortDate(point.end)}',
      ViewingScale.month => local.formatMonthYear(point.start),
    };
    String valueOf(ViewingPeriod point) {
      final count = point.items;
      final time = count == 0
          ? t('沒有紀錄', 'No records')
          : point.seconds == 0
          ? t('時長未知', 'Time unknown')
          : widget.formatDuration(point.seconds);
      return count == 0 ? time : '$time · ${t('$count 項', count == 1 ? '1 item' : '$count items')}';
    }

    String description(int i) => '${dateOf(_points[i])} · ${valueOf(_points[i])}';
    final date = dateOf(_points[_index]), label = valueOf(_points[_index]);
    final run = _run;
    final VoidCallback? back = _index > 0 ? () => _select(_index - 1) : null;
    final VoidCallback? next = _index + 1 < _points.length ? () => _select(_index + 1) : null;
    final isDay = _scale == ViewingScale.day;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('觀影節奏', 'Viewing rhythm'), style: theme.textTheme.titleMedium),
                if (run > 0)
                  Text(
                    t('最長連續 $run 天有紀錄', run == 1 ? 'Longest run · 1 day' : 'Longest run · $run consecutive days'),
                    style: theme.textTheme.bodyMedium?.copyWith(color: colors.primary),
                  ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final scale in ViewingScale.values)
                  ChoiceChip(
                    showCheckmark: false,
                    selected: scale == _scale,
                    onSelected: (_) => _zoom(scale),
                    label: Text(switch (scale) {
                      ViewingScale.day => t('每日', 'Daily'),
                      ViewingScale.week => t('每週', 'Weekly'),
                      ViewingScale.month => t('每月', 'Monthly'),
                    }),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        Semantics(
          label: t('預估觀看時間', 'Estimated viewing time'),
          value: '$date · $label',
          decreasedValue: back == null ? null : description(_index - 1),
          increasedValue: next == null ? null : description(_index + 1),
          onDecrease: back,
          onIncrease: next,
          child: ExcludeSemantics(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final split = isDay && bounds.maxWidth < 490
                    ? DateTime.utc(widget.summary.year, 7).difference(_points.first.start).inDays
                    : 0;
                return Column(
                  children: [
                    for (final (first, end) in [if (split > 0) (0, split), (split, _points.length)]) ...[
                      _plot(first, end, bounds.maxWidth, _peak, colors),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          for (int m = _points[first].start.month; m <= _points[end - 1].end.month; m++)
                            Expanded(
                              child: Center(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text('$m', style: theme.textTheme.labelSmall),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
        Row(
          children: [
            IconButton(onPressed: back, tooltip: t('上一個區間', 'Previous period'), icon: const Icon(Icons.chevron_left)),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Tooltip(
                  message: t('選擇日期', 'Choose date'),
                  child: TextButton(
                    onPressed: _jump,
                    child: Column(
                      children: [
                        Text(date, textAlign: TextAlign.center, style: theme.textTheme.labelMedium),
                        Text(
                          label,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleSmall?.copyWith(color: colors.primary),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            IconButton(onPressed: next, tooltip: t('下一個區間', 'Next period'), icon: const Icon(Icons.chevron_right)),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          isDay
              ? t(
                  '每欄從週一到週日，顏色越亮代表看得越久。點箭頭間的日期可跳至指定日。',
                  'Each column runs Monday to Sunday. Brighter means more time. '
                      'Select the date between the arrows to choose a day.',
                )
              : t(
                  '長條高度代表預估時長。點長條查看該區間，點箭頭間的日期可切換到指定日。',
                  'Bar height shows estimated time. Select a bar for details '
                      'or the date between the arrows to choose a day.',
                ),
          style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _plot(int first, int end, double width, int peak, ColorScheme colors) {
    final grid = _scale == ViewingScale.day;
    final offset = grid ? _points[first].start.weekday - 1 : 0;
    final length = end - first;
    final columns = grid ? ((length + offset + 6) ~/ 7) : length;
    final cellWidth = width / columns;
    final height = grid ? 7.0 * math.min(cellWidth, 15.0) : 84.0;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    void choose(Offset pos) {
      final x = rtl ? width - pos.dx : pos.dx;
      final col = (x / cellWidth).floor().clamp(0, columns - 1);
      final index = grid ? col * 7 + (pos.dy / height * 7).floor().clamp(0, 6) - offset : col;
      if (index >= 0 && index < length) _select(first + index);
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => choose(d.localPosition),
        onHorizontalDragUpdate: (d) => choose(d.localPosition),
        child: CustomPaint(
          size: Size(width, height),
          painter: _TrendPainter(_points, first, end, peak, cellWidth, grid, offset, _index, colors, rtl),
        ),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(
    this.values,
    this.first,
    this.end,
    this.peak,
    this.width,
    this.grid,
    this.offset,
    this.selected,
    this.colors,
    this.rtl,
  );
  final List<ViewingPeriod> values;
  final int first, end, peak, offset, selected;
  final double width;
  final bool grid, rtl;
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) {
    final h = grid ? size.height / 7 : size.height;
    final paint = Paint();
    final gap = math.min(width * .18, grid ? 2.0 : 4.0);
    final base = colors.onSurface.withValues(alpha: .08);
    for (var i = first; i < end; i++) {
      final p = values[i];
      final pos = i - first + offset;
      final x = (grid ? pos ~/ 7 : pos) * width;
      final y = grid ? (pos % 7) * h : 0.0;
      final ratio = peak == 0 ? 0.0 : p.seconds / peak;
      final height = grid ? h : math.max(gap + 3.0, h * ratio);
      final rect = Rect.fromLTWH(rtl ? size.width - x - width : x, y + h - height, width, height).deflate(gap / 2);
      final bar = RRect.fromRectAndRadius(rect, Radius.circular(grid ? 2 : 4));
      paint.color = p.items == 0
          ? base
          : p.seconds == 0
          ? colors.outline
          : Color.lerp(base, colors.primary, .26 + .74 * math.sqrt(ratio))!;
      canvas.drawRRect(bar, paint);
      if (i == selected) {
        final ring = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = colors.onSurface;
        canvas.drawRRect(bar.inflate(.3), ring);
      }
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.values != values ||
      old.selected != selected ||
      old.width != width ||
      old.rtl != rtl ||
      old.colors != colors ||
      old.first != first ||
      old.end != end;
}
