import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/models/items/images_models.dart';
import 'package:jms/providers/image_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/widgets/shared/panel_entry_key.dart';

class ViewingWeek extends StatefulWidget {
  const ViewingWeek({
    super.key,
    required this.tracker,
    required this.now,
    required this.onOpen,
    required this.loading,
    this.footer = const [],
  });

  final SeriesTracker tracker;
  final DateTime now;
  final ValueChanged<String> onOpen;
  final bool loading;
  final List<Widget> footer;

  @override
  State<ViewingWeek> createState() => _ViewingWeekState();
}

enum _Filter { ready, resume }

class _ViewingWeekState extends State<ViewingWeek> {
  final _schedule = FollowSchedule();
  _Filter? _filter;
  DateTime? _anchor;
  int? _selected;
  bool get zh => Localizations.localeOf(context).languageCode == 'zh';
  String t(String chinese, String english) => zh ? chinese : english;
  DateTime get _first {
    final date = _anchor ?? widget.now;
    return DateUtils.addDaysToDate(date, 1 - date.weekday);
  }

  @override
  void didUpdateWidget(ViewingWeek oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tracker, widget.tracker)) {
      _filter = null;
      _anchor = null;
      _selected = null;
    }
  }

  void _move(int days) => setState(() {
    _anchor = days == 0 ? null : DateUtils.addDaysToDate(_first, days);
    _selected = null;
  });

  void _toggleDay(int i) => setState(() => _selected = _selected == i ? null : i);

  Widget _navigation(List<DateTime> days, bool wide) {
    final first = days.first, last = days.last;
    final end = first.year == last.year ? '' : '${last.year}/';
    final range = '${first.year}/${first.month}/${first.day} – $end${last.month}/${last.day}';
    final title = Text(range, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium);
    return Row(
      children: [
        IconButton(
          tooltip: t('上一週', 'Previous week'),
          onPressed: () => _move(-7),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          // The seven compact tiles can be narrower than a touch target on a phone.
          child: wide
              ? title
              : PopupMenuButton<int>(
                  key: ValueKey(first),
                  tooltip: t('選擇日期', 'Choose date'),
                  initialValue: _selected,
                  onSelected: _toggleDay,
                  itemBuilder: (context) => [
                    for (final (i, date) in days.indexed)
                      PopupMenuItem<int>(value: i, child: Text(MaterialLocalizations.of(context).formatFullDate(date))),
                  ],
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(child: title),
                        const Icon(Icons.arrow_drop_down, size: 18),
                      ],
                    ),
                  ),
                ),
        ),
        IconButton(tooltip: t('下一週', 'Next week'), onPressed: () => _move(7), icon: const Icon(Icons.chevron_right)),
        IconButton(
          tooltip: t('回到本週', 'Back to this week'),
          onPressed: () => _move(0),
          icon: const Icon(Icons.today_outlined),
        ),
      ],
    );
  }

  String _weekday(int i) => zh ? '一二三四五六日'[i] : const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][i];

  Widget _day(DateTime date, List<FollowEpisode> episodes, bool wide) {
    final count = episodes.fold<int>(0, (n, e) => n + e.episodeCount);
    final i = date.weekday - 1;
    final today = DateUtils.isSameDay(date, widget.now);
    final selected = !wide && _selected == i;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = today ? t('今天', 'Today') : (wide && zh ? '週${_weekday(i)}' : _weekday(i));
    final foreground = selected
        ? colors.onPrimary
        : today
        ? colors.primary
        : colors.onSurface;
    final countLabel = count == 0 ? '–' : t('$count 集', count == 1 ? '1 ep' : '$count eps');
    final fullDate = MaterialLocalizations.of(context).formatFullDate(date);
    final heading = today ? '$label $fullDate' : fullDate;
    final day = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          child: Text(label, style: theme.textTheme.labelMedium?.copyWith(color: foreground)),
        ),
        FittedBox(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) Icon(Icons.check, size: 14, color: foreground),
              Text('${date.day}', style: theme.textTheme.titleMedium?.copyWith(color: foreground)),
            ],
          ),
        ),
        FittedBox(
          child: Text(
            countLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: selected
                  ? colors.onPrimary
                  : count > 0
                  ? colors.primary
                  : colors.onSurfaceVariant,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
    return Semantics(
      selected: selected,
      button: !wide,
      label: t('$heading，$count 集', '$heading, $count scheduled'),
      child: Material(
        color: selected
            ? colors.primary
            : today
            ? colors.primaryContainer.withValues(alpha: 0.45)
            : colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          side: today ? BorderSide(color: colors.primary) : BorderSide.none,
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: wide ? null : () => _toggleDay(i),
          child: ExcludeSemantics(
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2), child: day),
          ),
        ),
      ),
    );
  }

  Widget _episode(FollowEpisode e, bool wide, {bool horizontal = false}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final date = e.date!;
    final progress = e.percent;
    final (status, color, icon) = switch (e.stateAt(widget.now)) {
      EpisodeState.watched => (t('已觀看', 'Watched'), colors.onSurfaceVariant, Icons.check_circle_outline),
      EpisodeState.started => (t('看到 $progress%', '$progress% watched'), colors.primary, Icons.play_circle_outline),
      EpisodeState.ready => (t('已上架', 'Available'), colors.primary, Icons.play_arrow_rounded),
      EpisodeState.upcoming => (
        e.hasAirTime ? airCountdown(date, widget.now, chinese: zh) : t('即將播出', 'Upcoming'),
        colors.tertiary,
        Icons.schedule,
      ),
      EpisodeState.today => (t('今日排播・時間未定', 'Expected today · Time TBD'), colors.tertiary, Icons.today_outlined),
      EpisodeState.unavailable => (t('尚未上架', 'Unavailable'), colors.error, Icons.pending_outlined),
      EpisodeState.unknown => (t('上架狀態未確認', 'Availability unknown'), colors.onSurfaceVariant, Icons.help_outline),
      EpisodeState.undated => (t('日期未定', 'Date TBD'), colors.onSurfaceVariant, Icons.event_busy_outlined),
    };
    final name = widget.tracker.names[e.series] ?? e.label;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
        if (e.label.isNotEmpty && name != e.label)
          Text(e.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
      ],
    );
    final info = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          children: [
            Text(e.code, style: theme.textTheme.labelMedium),
            if (e.hasAirTime) Text(TimeOfDay.fromDateTime(date).format(context), style: theme.textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                status,
                style: theme.textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        if (e.available && !e.played && progress > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: LinearProgressIndicator(value: progress / 100, minHeight: 3),
          ),
      ],
    );
    final details = horizontal
        ? Row(
            children: [
              Expanded(flex: 3, child: title),
              const SizedBox(width: 16),
              Expanded(flex: 2, child: info),
            ],
          )
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, const SizedBox(height: 5), info]);
    final poster = _Poster(series: e.series);
    return Padding(
      key: wide ? PanelEntryKey(this, (widget.tracker, e.series, e.id)) : null,
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => widget.onOpen(e.available ? e.id : e.series),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: wide
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [poster, const SizedBox(height: 8), details],
                  )
                : Row(
                    children: [
                      SizedBox(width: horizontal ? 44 : 60, child: poster),
                      const SizedBox(width: 12),
                      Expanded(child: details),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final first = _first;
    final days = List.generate(7, (i) => DateUtils.addDaysToDate(first, i));
    final tracker = widget.tracker;
    final ids = tracker.store.ids;
    final incomplete = ids.any((id) => tracker.failures.contains(id) || !tracker.calendars.containsKey(id));
    final episodes = _schedule.week(first, ids, tracker.calendars);
    final groups = List.generate(7, (_) => <FollowEpisode>[]);
    var ready = 0, started = 0;
    for (final episode in episodes) {
      final state = episode.stateAt(widget.now);
      final resume = state == EpisodeState.started;
      final playable = resume || state == EpisodeState.ready;
      if (playable) ready += episode.episodeCount;
      if (resume) started += episode.episodeCount;
      if ((_filter == _Filter.ready && !playable) || (_filter == _Filter.resume && !resume)) continue;
      groups[episode.date!.weekday - 1].add(episode);
    }

    Widget filter(_Filter type, String label) => FilterChip(
      selected: _filter == type,
      onSelected: (value) => setState(() => _filter = value ? type : null),
      label: Text(label),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 7 * 124 * MediaQuery.textScalerOf(context).scale(14) / 14;
        final selected = wide ? null : _selected;
        final empty = selected == null ? groups.every((g) => g.isEmpty) : groups[selected].isEmpty;
        final filters = episodes.isEmpty && _filter == null
            ? null
            : Wrap(
                spacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  filter(_Filter.ready, t('可看 · $ready', 'Ready · $ready')),
                  filter(_Filter.resume, t('繼續看 · $started', 'Resume · $started')),
                ],
              );
        final inline = bounds.maxWidth >= 640 * MediaQuery.textScalerOf(context).scale(14) / 14;
        Widget dayRow(Widget Function(int) build) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < days.length; i++) ...[
              if (i > 0) SizedBox(width: wide ? 8 : 3),
              Expanded(child: build(i)),
            ],
          ],
        );
        return ListView(
          padding: EdgeInsets.zero,
          shrinkWrap: !bounds.hasBoundedHeight,
          children: [
            if (inline && filters != null)
              Row(
                children: [
                  Expanded(child: _navigation(days, wide)),
                  const SizedBox(width: 12),
                  Flexible(child: filters),
                ],
              )
            else ...[
              _navigation(days, wide),
              if (filters != null) filters,
            ],
            const SizedBox(height: 4),
            if (widget.loading) const LinearProgressIndicator(),
            dayRow((i) => _day(days[i], groups[i], wide)),
            if (wide)
              for (var row = 0; groups.any((g) => row < g.length); row++)
                Builder(
                  builder: (_) =>
                      dayRow((i) => row < groups[i].length ? _episode(groups[i][row], true) : const SizedBox.shrink()),
                ),
            if (selected != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: () => setState(() => _selected = null),
                  icon: const Icon(Icons.calendar_view_week_outlined),
                  label: Text(t('顯示整週', 'Show full week')),
                ),
              ),
            if (!wide)
              for (var i = 0; i < groups.length; i++)
                if ((selected == null || selected == i) && groups[i].isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      MaterialLocalizations.of(context).formatFullDate(days[i]),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  for (final e in groups[i])
                    Builder(
                      key: ValueKey((tracker, e.series, e.id)),
                      builder: (_) => _episode(e, false, horizontal: inline),
                    ),
                ],
            if (!widget.loading && incomplete)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  t('部分影集未能更新，週表可能不完整。', 'Some series could not be updated. This schedule may be incomplete.'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else if (!widget.loading && empty && _filter != null)
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(t('沒有符合的集數', 'No matching episodes')),
                  TextButton(onPressed: () => setState(() => _filter = null), child: Text(t('清除篩選', 'Clear filter'))),
                ],
              )
            else if (!widget.loading && empty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  selected == null
                      ? t('本週沒有排定的集數', 'No episodes scheduled this week')
                      : t('這天沒有排定的集數', 'No episodes scheduled on this day'),
                  textAlign: TextAlign.center,
                ),
              ),
            ...widget.footer,
          ],
        );
      },
    );
  }
}

// Fetch artwork only for visible week entries, not every episode checked
// in the background. The normal JMS image cache handles repeated series.
class _Poster extends ConsumerWidget {
  const _Poster({required this.series});
  final String series;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(userProvider.select((user) => user?.credentials.serverId));
    final url = server == null ? '' : ref.read(imageUtilityProvider).getItemsImageUrl(series);
    final fallback = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.live_tv_outlined)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            fallback,
            if (url.isNotEmpty)
              JmsImage(
                image: ImageData(path: url, key: 'week_${server}_$series'),
                imageErrorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
          ],
        ),
      ),
    );
  }
}
