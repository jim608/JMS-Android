import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/screens/seerr/seerr_report_dialog.dart';
import 'package:jms/services/notification_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/services/viewing_activity.dart';

String _t(BuildContext c, String zh, String en) => Localizations.localeOf(c).languageCode == 'zh' ? zh : en;
String hubTitle(BuildContext c) => _t(c, '追番與觀看統計', 'Following & viewing stats');
Future<void> showViewingHub(BuildContext c) => showDialog<void>(context: c, builder: (_) => const ViewingHub());

class PinSeriesButton extends ConsumerWidget {
  const PinSeriesButton({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pins = ref.watch(homePinsProvider.notifier);
    if (!pins.available || id.isEmpty) return const SizedBox.shrink();
    final pinned = ref.watch(homePinsProvider.select((ids) => ids.contains(id)));
    return IconButton(
      icon: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined),
      tooltip: pinned ? _t(context, '從首頁取消置頂', 'Unpin from Home') : _t(context, '在首頁置頂', 'Pin to Home'),
      onPressed: () async {
        final full = !pinned && ref.read(homePinsProvider).length >= HomePins.limit;
        final saved = await pins.toggle(id);
        if (!context.mounted || pins != ref.read(homePinsProvider.notifier)) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(saved
              ? (pinned ? _t(context, '已取消置頂', 'Unpinned') : _t(context, '已在首頁置頂', 'Pinned to Home'))
              : (full ? _t(context, '最多置頂 12 部影集', 'Pin up to 12 series')
                  : _t(context, '無法儲存', 'Could not save'))),
        ));
      },
    );
  }
}

class FollowSeriesButton extends ConsumerStatefulWidget {
  const FollowSeriesButton({super.key, required this.id, required this.name});
  final String id, name;
  @override
  ConsumerState<FollowSeriesButton> createState() => _FollowSeriesButtonState();
}

class _FollowSeriesButtonState extends ConsumerState<FollowSeriesButton> {
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final tracker = ref.watch(seriesTrackerProvider);
    if (tracker == null || widget.id.isEmpty) return const SizedBox.shrink();
    final following = tracker.store.ids.contains(widget.id);
    return IconButton(
      icon: Icon(following ? Icons.notifications_active_rounded : Icons.notifications_none_rounded),
      tooltip: following ? _t(context, '取消追番', 'Unfollow series') : _t(context, '追番提醒', 'Follow series'),
      onPressed: busy
          ? null
          : () async {
              setState(() => busy = true);
              try {
                await tracker.toggle(widget.id, widget.name);
                if (!mounted || !identical(ref.read(seriesTrackerProvider), tracker)) return;
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(
                    content: Text(
                      following
                          ? _t(context, '已取消追番', 'Series unfollowed')
                          : _t(context, '已加入追番中心', 'Added to Following'),
                    ),
                    action: SnackBarAction(
                      label: _t(context, '查看', 'View'),
                      onPressed: () {
                        if (mounted) showViewingHub(context);
                      },
                    ),
                  ),
                );
              } finally {
                if (mounted) setState(() => busy = false);
              }
            },
    );
  }
}

class ViewingHub extends ConsumerStatefulWidget {
  const ViewingHub({super.key});
  @override
  ConsumerState<ViewingHub> createState() => _ViewingHubState();
}

class _ViewingHubState extends ConsumerState<ViewingHub> {
  bool stats = false;
  SeriesTracker? _loading;
  bool get loading => _loading != null;
  Timer? _progress;
  int year = DateTime.now().year;
  late DateTime first;
  late final Timer _ticker;
  bool _choosing = false;
  String t(String zh, String en) => _t(context, zh, en);
  String day(DateTime d) => MaterialLocalizations.of(context).formatShortDate(d);
  String duration(int n) {
    final h = n ~/ 3600, m = n ~/ 60 % 60;
    return n > 0 && n < 60 ? t('不到 1 分鐘', '< 1 min') : t('$h 小時 $m 分', '$h h $m min');
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    first = DateTime(now.year, now.month, now.day - now.weekday + 1);
    unawaited(_reload());
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && !stats) setState(() {});
    });
  }

  @override
  void dispose() {
    _progress?.cancel();
    _ticker.cancel();
    super.dispose();
  }

  Future<void> _toggleAlerts(SeriesTracker tracker, bool enabled) async {
    try {
      final granted = !enabled || await NotificationService.requestPermission();
      if (!mounted || tracker != ref.read(seriesTrackerProvider)) return;
      if (granted && await tracker.store.setAlerts(enabled)) {
        if (mounted) setState(() {});
        return;
      }
    } catch (_) {
      // Continue showing in-app notifications when the OS integration is unavailable.
    }
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(t('請檢查裝置的通知權限', 'Check your device notification permissions')),
      ));
    }
  }

  Future<void> _reportGap(SeriesTracker tracker, String id, List<EpisodeGap> gaps) async {
    if (_choosing) return;
    _choosing = true;
    bool current() => mounted && tracker == ref.read(seriesTrackerProvider) && tracker.store.ids.contains(id);
    try {
      final gap = await showDialog<EpisodeGap>(
        context: context,
        builder: (c) => SimpleDialog(
          title: Text(t('選擇可能缺少的集數', 'Select a possible gap')),
          children: [
            for (final gap in gaps)
              SimpleDialogOption(onPressed: () => Navigator.pop(c, gap), child: Text(gap.code)),
          ],
        ),
      );
      if (gap == null || !current()) return;
      await tracker.refreshSeries(id);
      if (!mounted || !current()) return;
      if (tracker.failures.contains(id) || tracker.calendars[id]?.gaps(DateTime.now()).contains(gap) != true) {
        setState(() {});
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(t('無法再確認缺集，請重新檢查。', 'Could not confirm this gap. Check the list again.')),
        ));
        return;
      }
      final response = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: id);
      if (!mounted || !current()) return;
      final item = response.body;
      if (item is SeriesModel && item.id == id && response.statusCode == 200) {
        await openSeerrReport(context, ref, item: item, isTv: true, gap: (
          season: gap.season,
          episode: gap.first,
          message: t('可能缺少 ${gap.code}，請協助確認。', 'Could you check whether ${gap.code} is missing?'),
        ));
        return;
      }
    } catch (_) {
      // Keep the hub open so a failed lookup can be retried.
    } finally {
      _choosing = false;
    }
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t('無法開啟回報', 'Report unavailable'))));
    }
  }

  Future<void> _reload({bool force = false}) async {
    final tracker = ref.read(seriesTrackerProvider);
    if (tracker == null || identical(tracker, _loading)) return;
    setState(() => _loading = tracker);
    bool current() => mounted && identical(tracker, ref.read(seriesTrackerProvider));
    try {
      await tracker.refresh(
        all: true,
        force: force,
        onProgress: () {
          if (!current() || stats || _progress?.isActive == true) return;
          // Paint available rows while slow series are pending, grouping bursts of responses.
          _progress = Timer(const Duration(milliseconds: 100), () {
            if (current() && !stats) setState(() {});
          });
        },
      );
    } finally {
      if (mounted && identical(_loading, tracker)) {
        _progress?.cancel();
        setState(() => _loading = null);
      }
    }
  }

  Future<void> _open(String id) async {
    final tracker = ref.read(seriesTrackerProvider);
    try {
      final response = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: id);
      if (!mounted || tracker != ref.read(seriesTrackerProvider)) return;
      final item = response.body;
      if (item != null && item.id == id) {
        final navigator = Navigator.of(context);
        navigator.pop();
        await item.navigateTo(navigator.context);
        return;
      }
    } catch (_) {
      /* Keep the list available when the server is unreachable. */
    }
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t('無法開啟項目', 'Item unavailable'))));
    }
  }

  Widget _stepper(String text, VoidCallback? previous, VoidCallback? next) => Row(
    children: [
      IconButton(
        tooltip: MaterialLocalizations.of(context).previousPageTooltip,
        onPressed: previous,
        icon: const Icon(Icons.chevron_left),
      ),
      Expanded(
        child: Text(text, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
      ),
      IconButton(
        tooltip: MaterialLocalizations.of(context).nextPageTooltip,
        onPressed: next,
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );

  List<Widget> _calendar(SeriesTracker tracker) {
    final store = tracker.store;
    final ids = store.ids;
    final last = DateTime(first.year, first.month, first.day + 6);
    final week = FollowCalendar([for (final id in ids) ...?tracker.calendars[id]?.entries]).week(first);
    final now = DateTime.now();
    void move(int days) => setState(() => first = DateTime(first.year, first.month, first.day + days));
    return [
      if (ids.isEmpty) ...[
        const SizedBox(height: 24),
        const Icon(Icons.notifications_none_rounded, size: 44),
        Padding(
          padding: const EdgeInsets.all(18),
          child: Text(
            t(
              '在影集詳情點鈴鐺，就能在這裡查看每週更新、上架提醒與可能缺集。',
              'Tap the bell on a series to see its weekly schedule, arrivals and possible gaps.',
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ] else ...[
        if (!kIsWeb)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(t('新集系統通知', 'System notifications for new episodes')),
            subtitle: Text(t('在首頁檢查追番更新時提醒，不顯示片名。', 'Notify when Home checks for arrivals. Titles stay private.')),
            value: store.alerts,
            onChanged: (enabled) => _toggleAlerts(tracker, enabled),
          ),
        _stepper('${day(first)} – ${day(last)}', () => move(-7), () => move(7)),
        if (loading) const LinearProgressIndicator(),
        if (!loading && week.isEmpty) Center(child: Text(t('本週沒有已知排程', 'No known air dates this week'))),
        for (final e in week)
          ListTile(
            leading: Text(day(e.date!)),
            title: Text(tracker.names[e.series] ?? e.label),
            subtitle: Text(
              '${e.code}  ·  ${e.available
                  ? t("已上架", "Available")
                  : airCountdown(e.date!, now, chinese: Localizations.localeOf(context).languageCode == 'zh')}',
            ),
            onTap: () => _open(e.available ? e.id : e.series),
          ),
        const Divider(),
        Row(
          children: [
            Expanded(child: Text(t('我的追番', 'Following'), style: Theme.of(context).textTheme.titleMedium)),
            IconButton(
              tooltip: t('重新整理', 'Refresh'),
              onPressed: loading ? null : () => _reload(force: true),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        for (final id in ids) _series(tracker, id, now),
        Text(
          t(
            '依伺服器播出日期與集數判斷。在首頁開啟期間檢查新集。',
            'Based on server air dates and episode numbers. Arrivals are checked on the home screen.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ];
  }

  Widget _series(SeriesTracker tracker, String id, DateTime now) {
    final list = tracker.calendars[id];
    final gaps = list?.gaps(now) ?? <EpisodeGap>[];
    final arrivals = tracker.store.arrivals(id);
    final newItems = list?.entries.where((e) => arrivals.contains(e.id)).map((e) => e.code).toList() ?? [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tracker.names[id] ?? t('追蹤的影集', 'Followed series')),
          subtitle: Text(
            [
              if (tracker.failures.contains(id)) t('暫時無法更新', 'Could not refresh'),
              if (newItems.isNotEmpty) t('新上架 ', 'New ') + newItems.take(6).join(', '),
              if (gaps.isNotEmpty) t('可能缺集 ', 'Possible gaps ') + gaps.take(8).map((gap) => gap.code).join(', '),
              if (gaps.isEmpty && newItems.isEmpty && list != null && !tracker.failures.contains(id))
                t('沒有新集', 'No new episodes'),
            ].join('\n'),
          ),
          onTap: () => _open(id),
          trailing: IconButton(
            tooltip: t('取消追番', 'Unfollow series'),
            icon: const Icon(Icons.notifications_off_outlined),
            onPressed: () async {
              if (!tracker.store.ids.contains(id)) return;
              await tracker.toggle(id, '');
              if (mounted) setState(() {});
            },
          ),
        ),
        if (gaps.isNotEmpty && !tracker.failures.contains(id))
          TextButton.icon(
            onPressed: loading ? null : () => _reportGap(tracker, id, gaps),
            icon: const Icon(Icons.report_outlined),
            label: Text(t('預覽 Seerr 缺集回報', 'Preview a gap report in Seerr')),
          ),
        if (arrivals.isNotEmpty)
          TextButton(
            onPressed: () async {
              await tracker.store.acknowledge(id);
              if (mounted) setState(() {});
            },
            child: Text(t('清除上架提醒', 'Dismiss arrivals')),
          ),
      ],
    );
  }

  List<Widget> _statistics(ViewingActivity activity) {
    final keys = {...activity.years.keys, DateTime.now().year}.toList()..sort();
    final index = keys.indexOf(year);
    final data = activity.years[year] ?? ViewingYear();
    final peak = data.seconds.fold(1, math.max);
    return [
      _stepper(
        '$year',
        index > 0 ? () => setState(() => year = keys[index - 1]) : null,
        index + 1 < keys.length ? () => setState(() => year = keys[index + 1]) : null,
      ),
      Center(child: Text(duration(data.total), style: Theme.of(context).textTheme.headlineSmall)),
      const SizedBox(height: 16),
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (int month = 1; month <= 12; month++)
            Expanded(
              child: Tooltip(
                message: duration(data.seconds[month - 1]),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      height: 3 + 68 * data.seconds[month - 1] / peak,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        color: data.seconds[month - 1] > 0
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).dividerColor,
                      ),
                    ),
                    FittedBox(child: Text('$month', style: Theme.of(context).textTheme.bodySmall)),
                  ],
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 18),
      if (data.genres.isNotEmpty) Text(t('最常看的類型', 'Top genres'), style: Theme.of(context).textTheme.titleMedium),
      for (final genre in data.topGenres)
        ListTile(dense: true, title: Text(genre), subtitle: Text(duration(data.genres[genre]!))),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: activity.enabled,
        title: Text(t('記錄觀看時間', 'Record viewing time')),
        subtitle: Text(
          t(
            '只記錄本機啟用後的播放時間，不含暫停、緩衝或隱私模式。類型可重疊。',
            'On this device since enabled. Pauses, buffering and private sessions are excluded. Genres may overlap.',
          ),
        ),
        onChanged: (v) async {
          await activity.setEnabled(v);
          if (mounted) setState(() {});
        },
      ),
      if (activity.years.isNotEmpty)
        TextButton(
          onPressed: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: Text(t('清除這個帳號在本機的觀看統計？', 'Clear this account’s local statistics?')),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: Text(MaterialLocalizations.of(c).cancelButtonLabel),
                  ),
                  TextButton(onPressed: () => Navigator.pop(c, true), child: Text(t('清除', 'Clear'))),
                ],
              ),
            );
            if (ok == true && mounted && identical(ref.read(viewingActivityProvider), activity)) {
              await activity.clear();
              if (mounted) setState(() => year = DateTime.now().year);
            }
          },
          child: Text(t('清除統計', 'Clear statistics')),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final activity = ref.watch(viewingActivityProvider);
    final tracker = ref.watch(seriesTrackerProvider);
    ref.listen(seriesTrackerProvider, (previous, next) {
      _progress?.cancel();
      _loading = null;
      if (next != null) unawaited(_reload());
    });
    return AlertDialog(
      insetPadding: const EdgeInsets.all(16),
      title: Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            label: Text(t('追番中心', 'Following')),
            selected: !stats,
            onSelected: (_) => setState(() => stats = false),
          ),
          ChoiceChip(
            label: Text(t('觀看統計', 'Viewing stats')),
            selected: stats,
            onSelected: (_) => setState(() => stats = true),
          ),
        ],
      ),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          key: ValueKey(stats),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: tracker == null || activity == null
                ? [Text(t('請登入並關閉隱私模式。', 'Sign in and turn off private mode.'))]
                : stats
                ? _statistics(activity)
                : _calendar(tracker),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}
