import 'dart:math' as math;
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart' show RenderAbstractViewport, RenderRepaintBoundary;
import 'package:flutter/services.dart' show KeyUpEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'package:jms/services/viewing_history.dart';
import 'package:jms/widgets/shared/viewing_trends.dart';

/// Only the aggregate summary is included in the saved image. Titles,
/// genre names, and account information stay outside the export boundary.
class ViewingRecap extends StatefulWidget {
  const ViewingRecap({super.key, required this.summary, required this.isCurrent, this.history});
  final ViewingHistory? history;
  final ViewingSummary summary;
  final bool Function() isCurrent;

  @override
  State<ViewingRecap> createState() => _ViewingRecapState();
}

class _ViewingRecapState extends State<ViewingRecap> {
  final _card = GlobalKey();
  bool _expanded = false, _saving = false;
  String? _status;
  ViewingSummary get data => widget.summary;
  bool get zh => Localizations.localeOf(context).languageCode == 'zh';
  String t(String cn, String en) => zh ? cn : en;

  @override
  void didUpdateWidget(ViewingRecap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary != data) {
      _expanded = false;
      _status = null;
    }
  }

  String duration(int seconds) {
    if (seconds == 0) return t('時長未知', 'Time unknown');
    if (seconds < 60) return t('不到 1 分鐘', '< 1 min');
    final h = seconds ~/ 3600, m = seconds ~/ 60 % 60;
    if (h == 0) return t('$m 分鐘', '$m min');
    return t('$h 小時 $m 分', '$h h $m min');
  }

  Future<void> _save() async {
    final summary = data;
    bool current() => mounted && identical(summary, data) && widget.isCurrent();
    if (_saving || !current()) return;
    setState(() {
      _saving = true;
      _status = null;
    });
    String? feedback;
    try {
      final boundary = _card.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final ratio = math.min(1080 / boundary.size.width, 2160 / boundary.size.height);
      final image = await boundary.toImage(pixelRatio: ratio);
      final ByteData? png;
      try {
        png = await image.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        image.dispose();
      }
      if (!current()) return;
      final path = await FilePicker.saveFile(
        fileName: 'JMS-${summary.year}.png',
        mimeType: 'image/png',
        bytes: png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
      if (!current()) return;
      if (kIsWeb) {
        feedback = t('已交由瀏覽器下載。', 'Download requested.');
      } else if (path != null) {
        feedback = t('已儲存年度回顧卡。', 'Recap card saved.');
      }
    } catch (_) {
      if (current()) {
        feedback = t('無法儲存回顧卡，請再試一次。', 'Could not save the card. Please try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _status = feedback;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final havePlays = data.movies + data.episodes > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RepaintBoundary(
          key: _card,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final wide = havePlays && bounds.maxWidth >= 550 && MediaQuery.textScalerOf(context).scale(14) <= 17;
              return _overview(havePlays, wide: wide);
            },
          ),
        ),
        if (havePlays) ...[
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton.icon(
                icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
                onPressed: () => setState(() => _expanded = !_expanded),
                label: Text(_expanded ? t('收起回顧', 'Hide highlights') : t('展開年度回顧', 'Show highlights')),
              ),
              TextButton.icon(
                icon: const Icon(Icons.download_rounded),
                onPressed: _saving ? null : _save,
                label: Text(t('儲存回顧卡', 'Save card')),
              ),
            ],
          ),
          Text(
            _status ?? t('回顧卡不含片名、類型或帳號資料。', 'The card excludes titles, genres and account details.'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (_expanded) ..._highlights(),
        ],
      ],
    );
  }

  Widget _overview(bool havePlays, {required bool wide}) {
    final days = data.activeDays;
    final year = data.year;
    final compact = !wide && havePlays && MediaQuery.sizeOf(context).height <= 720;
    final (gap, inset, footer) = compact
        ? (6.0, 12.0, 8.0)
        : wide
        ? (10.0, 16.0, 10.0)
        : (18.0, 18.0, 14.0);
    const brand = Text(
      'JMS',
      style: TextStyle(letterSpacing: 3, fontWeight: FontWeight.w800, color: _mint),
    );
    final heading = Text(
      t('$year 年度回顧', '$year in review'),
      style: TextStyle(fontSize: compact ? 20 : 23, fontWeight: FontWeight.w700, height: 1.15),
    );
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compact)
          Wrap(
            spacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [brand, heading],
          )
        else ...[
          brand,
          SizedBox(height: wide ? 5 : 14),
          heading,
        ],
        SizedBox(height: gap),
        if (!havePlays)
          Text(t('這一年還沒有觀看紀錄。', 'No viewing history for this year yet.'))
        else ...[
          Text(t('預估觀看時間', 'Estimated viewing time'), style: const TextStyle(color: _mint)),
          Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                duration(data.total),
                style: TextStyle(fontWeight: FontWeight.w800, height: 1.2, fontSize: compact ? 32 : 38),
              ),
            ),
          ),
          SizedBox(height: wide || compact ? 6 : 12),
          Text(t('有 $days 天留下觀看足跡', days == 1 ? '1 day with a play' : '$days days with a play')),
        ],
      ],
    );
    final breakdown = Column(
      children: [
        if (data.total > 0) ...[if (!wide) SizedBox(height: compact ? 6 : 12), _months(compact ? 38 : 58)],
        SizedBox(height: gap),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _metric(t('電影', data.movies == 1 ? 'Movie' : 'Movies'), data.movies),
            _metric(t('影集', 'Series'), data.series),
            _metric(t('集數', data.episodes == 1 ? 'Episode' : 'Episodes'), data.episodes),
          ],
        ),
      ],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: ColoredBox(
        color: const Color(0xff101826),
        child: CustomPaint(
          painter: const _Lens(),
          child: DefaultTextStyle(
            style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Colors.white),
            child: Padding(
              padding: EdgeInsets.all(inset),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide)
                    Row(
                      children: [
                        Expanded(flex: 9, child: summary),
                        const SizedBox(width: 24),
                        Expanded(flex: 11, child: breakdown),
                      ],
                    )
                  else ...[
                    summary,
                    if (havePlays) breakdown,
                  ],
                  if (havePlays) ...[
                    SizedBox(height: footer),
                    Text(
                      t('依 Jellyfin 各項目的最後播放紀錄估算', 'Estimated from the last play of each item in Jellyfin'),
                      style: const TextStyle(color: Color(0xffbbc8de), fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _metric(String label, int value) => Expanded(
    child: Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$value',
            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: _mint),
          ),
        ),
        Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
      ],
    ),
  );

  String _month(int i) => t(
    '${i + 1} 月',
    const [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ][i],
  );

  Widget _months(double height) {
    final peak = data.months.reduce(math.max);
    final recorded = {for (final day in data.days.keys) day.month};
    String value(int i, int seconds) =>
        seconds > 0 || recorded.contains(i + 1) ? duration(seconds) : t('沒有紀錄', 'No records');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (i, seconds) in data.months.indexed)
          Expanded(
            child: Tooltip(
              triggerMode: TooltipTriggerMode.tap,
              message: '${_month(i)} · ${value(i, seconds)}',
              child: ColoredBox(
                color: Colors.transparent,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    SizedBox(height: height - height * seconds / peak),
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      height: 3 + height * seconds / peak,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        color: seconds == peak
                            ? const Color(0xffffcf86)
                            : seconds > 0
                            ? _mint
                            : Colors.white24,
                      ),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('${i + 1}', style: const TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  String _lifetime(ViewingHistory history) {
    final count = history.items, total = history.total;
    final items = t('$count 項有日期的影片', count == 1 ? '1 dated item' : '$count dated items');
    final time = duration(total);
    return '$items · ${total == 0 ? time : t('預估 $time', '$time estimated')}';
  }

  List<Widget> _highlights() {
    int peak(List<int> values) => values.indexOf(values.reduce(math.max));
    final month = peak(data.months), weekday = peak(data.weekdays), hour = peak(data.hours);
    final day = zh
        ? '星期${'一二三四五六日'[weekday]}'
        : const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][weekday];
    final from = hour.toString().padLeft(2, '0');
    final to = ((hour + 1) % 24).toString().padLeft(2, '0');
    return [
      if (data.days.isEmpty) const SizedBox(height: 18),
      if (data.days.isNotEmpty) ...[ViewingTrends(summary: data, formatDuration: duration), const Divider(height: 36)],
      RecapSection(
        children: [
          Text(t('你的觀影習慣', 'Your viewing habits'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (data.total > 0)
            Text('${t('觀影時間最長的月份', 'Peak month')} · ${_month(month)} · ${duration(data.months[month])}'),
          if (data.weekdays[weekday] > 0) Text('${t('最常觀影的日子', 'Peak day')} · $day'),
          if (data.hours[hour] > 0) Text('${t('熱門時段', 'Peak hour')} · $from:00 – $to:00'),
          Text(t('已標為看完 · ${data.completed} 項', 'Marked as played · ${data.completed}')),
        ],
      ),
      ..._ranking(t('觀看時間最長的作品', 'Most watched titles'), data.titles),
      ..._ranking(t('觀看時間最長的類型', 'Top genres'), data.genres),
      if (widget.history case final history?) ...[
        const Divider(height: 36),
        RecapSection(
          children: [
            Text(t('所有年份的紀錄', 'Across all years'), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(_lifetime(history)),
            if (history.estimatedReplays case final repeats?)
              Text(
                t(
                  '累計約重播 $repeats 次（${history.countedItems} 項有播放次數）',
                  '$repeats estimated replays across ${history.countedItems} items with play counts',
                ),
              )
            else
              Text(t('缺少播放次數，無法推算重播。', 'Replay counts are unavailable.')),
            Text(
              t(
                '重播依 Jellyfin 累計次數扣除首次播放，無法分年，未加入估算時數。',
                'Replays use lifetime counts after the first play. They cannot be dated and add no extra time.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _ranking(String label, Map<String, int> values) {
    final rows = values.entries.where((e) => e.value > 0).take(5);
    if (rows.isEmpty) return const [];
    return [
      const SizedBox(height: 18),
      RecapSection(
        children: [
          Text(label, style: Theme.of(context).textTheme.titleMedium),
          for (final (i, entry) in rows.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '0${i + 1}',
                    style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(entry.key),
                        Text(duration(entry.value), style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ];
  }
}

/// A single keyboard stop for a block of text below the interactive chart.
/// Text remains readable without making individual labels into controls.
class RecapSection extends StatelessWidget {
  const RecapSection({super.key, required this.children});

  final List<Widget> children;

  // Flutter reveals the far edge during directional traversal. For sections
  // taller than the viewport, start at the near edge and page with overlap.
  static (ScrollPosition, double, double)? _overflow(BuildContext context) {
    final scroll = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    final box = context.findRenderObject();
    if (scroll == null ||
        !scroll.hasContentDimensions ||
        scroll.viewportDimension <= 0 ||
        box is! RenderBox ||
        !box.hasSize ||
        box.size.height <= scroll.viewportDimension) {
      return null;
    }
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return null;
    return (scroll, viewport.getOffsetToReveal(box, 0).offset, viewport.getOffsetToReveal(box, 1).offset);
  }

  @override
  Widget build(BuildContext context) => Focus(
    onFocusChange: (active) {
      if (!active || !context.mounted) return;
      if (_overflow(context) case (final scroll, final top, final bottom)) {
        if ((scroll.pixels - bottom).abs() < 1) {
          scroll.jumpTo(top);
        } else if ((scroll.pixels - top).abs() < 1) {
          scroll.jumpTo(bottom);
        }
      }
    },
    onKeyEvent: (node, event) {
      final key = event.logicalKey;
      final down = key == LogicalKeyboardKey.arrowDown;
      if (event is KeyUpEvent || !down && key != LogicalKeyboardKey.arrowUp) return KeyEventResult.ignored;
      if (_overflow(context) case (final scroll, final top, final bottom)) {
        final step = scroll.viewportDimension * .75;
        final target = down ? math.min(bottom, scroll.pixels + step) : math.max(top, scroll.pixels - step);
        if ((target - scroll.pixels).abs() >= 1) {
          scroll.jumpTo(target);
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    },
    child: Builder(
      builder: (context) {
        final focused = Focus.of(context).hasPrimaryFocus;
        final color = Theme.of(context).colorScheme.primary;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: focused ? color.withValues(alpha: .12) : null,
            border: focused ? Border.all(color: color, width: 2, strokeAlign: BorderSide.strokeAlignOutside) : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        );
      },
    ),
  );
}

const _mint = Color(0xff99f6de);

class _Lens extends CustomPainter {
  const _Lens();

  @override
  void paint(Canvas canvas, Size size) {
    final centre = Offset(size.width * (size.width > size.height * 2 ? .40 : .91), 30);
    final radius = math.min(200.0, size.width * .53);
    final lens = Rect.fromCircle(center: centre, radius: radius);
    canvas.drawRect(
      lens,
      Paint()..shader = const RadialGradient(colors: [Color(0xff286a72), Color(0x00286a72)]).createShader(lens),
    );
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white12;
    for (int i = 0; i < 9; i++) {
      canvas.drawCircle(centre, radius * (.35 + i / 14), ring);
    }
    final star = Paint()..color = _mint;
    canvas.drawCircle(centre.translate(-radius * .35, 0), 3.5, star);
    canvas.drawCircle(centre.translate(-radius * .76, -radius * .2), 2, star);
  }

  @override
  bool shouldRepaint(_Lens oldDelegate) => false;
}
