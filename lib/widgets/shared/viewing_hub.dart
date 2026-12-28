import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/screens/seerr/seerr_report_dialog.dart';
import 'package:jms/services/notification_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/providers/viewing_history_provider.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/widgets/shared/viewing_recap.dart';
import 'package:jms/widgets/shared/viewing_week.dart';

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
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              saved
                  ? (pinned ? _t(context, '已取消置頂', 'Unpinned') : _t(context, '已在首頁置頂', 'Pinned to Home'))
                  : (full ? _t(context, '最多置頂 12 部影集', 'Pin up to 12 series') : _t(context, '無法儲存', 'Could not save')),
            ),
          ),
        );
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
  int? year;
  bool _local = false;
  late final Timer _ticker;
  // Repeated taps share one lookup. Each new choice revokes earlier work,
  // including A → B → A or a visit to statistics and back.
  int _selection = 0;
  String? _opening;
  bool _choosing = false;
  Route<dynamic>? _prompt;

  int _choose({String? item, bool gap = false}) {
    _opening = item;
    _choosing = gap;
    return ++_selection;
  }

  bool _current(int selection, SeriesTracker tracker) =>
      mounted &&
      selection == _selection &&
      !stats &&
      identical(tracker, ref.read(seriesTrackerProvider)) &&
      ModalRoute.of(context)?.isCurrent == true;

  void _switchTab(bool showStats) {
    if (stats == showStats) return;
    _choose();
    setState(() => stats = showStats);
  }

  Future<T?> _ask<T>(WidgetBuilder builder) async {
    if (_prompt != null) return null;
    final navigator = Navigator.of(context, rootNavigator: true);
    final dialog = DialogRoute<T>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: builder,
    );
    _prompt = dialog;
    try {
      return await navigator.push(dialog);
    } finally {
      if (identical(_prompt, dialog)) _prompt = null;
    }
  }

  void _dismissPrompt() {
    final dialog = _prompt;
    if (dialog == null) return;
    _prompt = null;
    scheduleMicrotask(() {
      if (dialog.isActive) dialog.navigator?.removeRoute(dialog);
    });
  }

  String t(String zh, String en) => _t(context, zh, en);
  String duration(int n) {
    final h = n ~/ 3600, m = n ~/ 60 % 60;
    return n > 0 && n < 60 ? t('不到 1 分鐘', '< 1 min') : t('$h 小時 $m 分', '$h h $m min');
  }

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && !stats) setState(() {});
    });
  }

  @override
  void dispose() {
    _dismissPrompt();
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
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(t('請檢查裝置的通知權限', 'Check your device notification permissions'))));
    }
  }

  Future<void> _reportGap(SeriesTracker tracker, String id, List<EpisodeGap> gaps) async {
    if (_choosing) return;
    final selection = _choose(gap: true);
    bool current() => _current(selection, tracker) && tracker.store.ids.contains(id);
    try {
      final gap = await _ask<EpisodeGap>(
        (c) => SimpleDialog(
          title: Text(t('選擇可能缺少的集數', 'Select a possible gap')),
          children: [
            for (final gap in gaps) SimpleDialogOption(onPressed: () => Navigator.pop(c, gap), child: Text(gap.code)),
          ],
        ),
      );
      if (gap == null || !current()) return;
      await tracker.refreshSeries(id);
      if (!mounted || !current()) return;
      if (tracker.failures.contains(id) || tracker.calendars[id]?.gaps(DateTime.now()).contains(gap) != true) {
        setState(() {});
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(t('無法再確認缺集，請重新檢查。', 'Could not confirm this gap. Check the list again.'))),
        );
        return;
      }
      final response = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: id);
      if (!mounted || !current()) return;
      final item = response.body;
      if (item is SeriesModel && item.id == id && response.statusCode == 200) {
        await openSeerrReport(
          context,
          ref,
          item: item,
          isTv: true,
          gap: (
            season: gap.season,
            episode: gap.first,
            message: t('可能缺少 ${gap.code}，請協助確認。', 'Could you check whether ${gap.code} is missing?'),
          ),
        );
        return;
      }
    } catch (_) {
      // Keep the hub open so a failed lookup can be retried.
    } finally {
      if (_selection == selection) _choosing = false;
    }
    if (mounted && current()) {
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
    if (tracker == null || id.isEmpty || id == _opening) return;
    final selection = _choose(item: id);
    try {
      final response = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: id);
      if (!mounted || !_current(selection, tracker)) return;
      final item = response.body;
      if (response.statusCode == 200 && item != null && item.id == id) {
        final navigator = Navigator.of(context);
        navigator.pop();
        await item.navigateTo(navigator.context);
        return;
      }
    } catch (_) {
      /* Keep the list available when the server is unreachable. */
    } finally {
      if (_selection == selection) _opening = null;
    }
    if (mounted && _current(selection, tracker)) {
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

  Widget _calendar(SeriesTracker tracker) {
    final store = tracker.store;
    final ids = store.ids;
    final now = DateTime.now();
    if (ids.isEmpty) {
      return ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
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
        ],
      );
    }
    final names = <String>{};
    final repeated = <String>{''};
    for (final id in ids) {
      final name = tracker.names[id]?.trim() ?? '';
      if (!names.add(name)) repeated.add(name);
    }
    return ViewingWeek(
      key: ObjectKey(tracker),
      tracker: tracker,
      now: now,
      loading: loading,
      onOpen: _open,
      footer: [
        const Divider(height: 30),
        if (!kIsWeb)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(t('新集系統通知', 'System notifications for new episodes')),
            subtitle: Text(t('在首頁檢查追番更新時提醒，不顯示片名。', 'Notify when Home checks for arrivals. Titles stay private.')),
            value: store.alerts,
            onChanged: (enabled) => _toggleAlerts(tracker, enabled),
          ),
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
        for (final id in ids) Builder(key: ValueKey(id), builder: (_) => _series(tracker, id, now, repeated)),
        Text(
          t(
            '依伺服器播出日期與集數判斷。在首頁開啟期間檢查新集。',
            'Based on server air dates and episode numbers. Arrivals are checked on the home screen.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Future<void> _unfollow(SeriesTracker tracker, String id, String name, bool ambiguous) async {
    if (_prompt != null || !identical(tracker, ref.read(seriesTrackerProvider)) || !tracker.store.ids.contains(id)) {
      return;
    }
    final selection = _choose();
    if (ambiguous) {
      final remove = await _ask<bool>(
        (c) => AlertDialog(
          scrollable: true,
          title: Text(t('取消追番？', 'Unfollow this series?')),
          content: Text(
            [
              if (name.isNotEmpty) name,
              'Jellyfin ID · $id',
              t(
                '請先核對影集。取消追番也會清除此影集的上架提醒。',
                'Check the series before removing it. Its arrival alerts will also be cleared.',
              ),
            ].join('\n'),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(c, false),
              child: Text(t('保留追番', 'Keep following')),
            ),
            TextButton(onPressed: () => Navigator.pop(c, true), child: Text(t('取消追番', 'Unfollow series'))),
          ],
        ),
      );
      if (remove != true || !_current(selection, tracker) || !tracker.store.ids.contains(id)) return;
    }
    await tracker.toggle(id, '');
    if (mounted) setState(() {});
  }

  Widget _series(SeriesTracker tracker, String id, DateTime now, Set<String> repeated) {
    final name = tracker.names[id]?.trim() ?? '';
    final ambiguous = repeated.contains(name);
    final label = name.isEmpty ? t('追蹤的影集', 'Followed series') : name;
    final suffix = ambiguous && id.length > 12 ? '…${id.characters.takeLast(8)}' : id;
    final list = tracker.calendars[id];
    final gaps = tracker.failures.contains(id) ? <EpisodeGap>[] : list?.gaps(now) ?? <EpisodeGap>[];
    final arrivals = tracker.store.arrivals(id);
    final newItems = arrivals.isEmpty
        ? const <String>[]
        : list?.entries.where((e) => arrivals.contains(e.id)).take(6).map((e) => e.code).toList() ?? const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(ambiguous ? '$label · $suffix' : label),
          subtitle: Text(
            [
              if (tracker.failures.contains(id)) t('暫時無法更新', 'Could not refresh'),
              if (newItems.isNotEmpty) t('新上架 ', 'New ') + newItems.join(', '),
              if (gaps.isNotEmpty) t('可能缺集 ', 'Possible gaps ') + gaps.take(8).map((gap) => gap.code).join(', '),
              if (gaps.isEmpty && newItems.isEmpty && list != null && !tracker.failures.contains(id))
                t('沒有新集', 'No new episodes'),
            ].join('\n'),
          ),
          onTap: () => _open(id),
          trailing: IconButton(
            tooltip: t('取消追番', 'Unfollow series'),
            icon: const Icon(Icons.notifications_off_outlined),
            onPressed: () => _unfollow(tracker, id, name, ambiguous),
          ),
        ),
        if (gaps.isNotEmpty)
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

  Widget _statisticsBody(List<Widget> children) {
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    if (!kIsWeb || !stats || _local) return body;
    // The browser defaults scroll by a line while leaving focus off screen.
    // Give recap sections first chance to page through their own overflow,
    // then move focus and reveal the adjacent section as on a TV.
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down),
        SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up),
      },
      child: body,
    );
  }

  List<Widget> _statistics(ViewingActivity activity, {required bool inline}) {
    final state = ref.watch(viewingHistoryProvider);
    final snapshot = state.isLoading || state.hasError ? null : state.value;
    final hasRemote = snapshot != null && snapshot.years.isNotEmpty;
    final local = _local || !hasRemote;
    if (state.isLoading && !_local) {
      return [
        const SizedBox(height: 16),
        const LinearProgressIndicator(),
        const SizedBox(height: 12),
        Text(t('正在讀取 Jellyfin 觀看紀錄…', 'Loading Jellyfin history…')),
        const SizedBox(height: 16),
      ];
    }
    final now = DateTime.now().year;
    final keys = {if (local) ...activity.years.keys else ...snapshot.years.keys, now}.toList()..sort();
    final selected = year != null && keys.contains(year)
        ? year!
        : local
        ? now
        : snapshot.years.keys.reduce(math.max);
    final index = keys.indexOf(selected);
    final summary = snapshot?.years[selected];
    final small = Theme.of(context).textTheme.bodySmall;
    void toggle() => setState(() => _local = !_local);
    final inlineYear = inline && !local;
    final stepper = _stepper(
      '$selected',
      index > 0 ? () => setState(() => year = keys[index - 1]) : null,
      index + 1 < keys.length ? () => setState(() => year = keys[index + 1]) : null,
    );
    return [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Jellyfin', style: Theme.of(context).textTheme.titleMedium),
          if (inlineYear) SizedBox(width: 180, child: stepper),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (hasRemote)
                TextButton(
                  onPressed: toggle,
                  child: Text(local ? t('返回年度回顧', 'Year in review') : t('本機紀錄', 'On device')),
                ),
              IconButton(
                tooltip: t('重新讀取 Jellyfin 紀錄', 'Refresh Jellyfin history'),
                onPressed: state.isLoading ? null : () => ref.invalidate(viewingHistoryProvider),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ],
      ),
      if (state.isLoading)
        const LinearProgressIndicator()
      else if (state.hasError)
        Text(t('無法完整讀取 Jellyfin 紀錄，請稍後重新整理。', 'Could not load the full Jellyfin history. Try refreshing.'))
      else if (snapshot == null)
        Text(t('目前無法連線至 Jellyfin。', 'Jellyfin is unavailable.'))
      else if (!hasRemote)
        Text(t('Jellyfin 尚無可按年份整理的觀看紀錄。', 'No dated viewing history on Jellyfin yet.')),
      if (snapshot != null && snapshot.undated > 0)
        Text(
          t('有 ${snapshot.undated} 筆缺少有效日期，未列入回顧。', '${snapshot.undated} records without valid dates were excluded.'),
          style: small,
        ),
      if (local)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(t('這部裝置的實測時間', 'Time tracked on this device'), style: Theme.of(context).textTheme.titleMedium),
        ),
      if (!inlineYear) stepper,
      if (local)
        ..._localStatistics(activity, selected)
      else if (summary == null)
        Center(child: Text(t('這一年還沒有觀看紀錄。', 'No viewing history for this year yet.')))
      else ...[
        ViewingRecap(
          key: ObjectKey(summary),
          summary: summary,
          history: snapshot,
          isCurrent: () {
            if (!mounted || !stats || _local || ref.read(viewingActivityProvider) != activity) return false;
            final current = ref.read(viewingHistoryProvider);
            return !current.isLoading && !current.hasError && identical(current.value, snapshot);
          },
        ),
        const SizedBox(height: 14),
        RecapSection(
          children: [
            if (summary.unknownDuration > 0)
              Text(
                t(
                  '其中 ${summary.unknownDuration} 筆缺少片長或進度，只計入數量。',
                  '${summary.unknownDuration} items have no usable duration and count only as items.',
                ),
                style: small,
              ),
            Text(
              t(
                '依此帳號在各裝置的 Jellyfin 最後播放日期歸年。已看項目按片長、續播按進度估計，每項只算一次。重看會改變歸屬年份，手動標記也可能影響結果。類型可重疊，本機時間另計。',
                'Each item counts once, by its last Jellyfin play date across devices. Time uses runtime for watched items and progress for unfinished ones. Replays can move items to a new year. Manual marks may affect results. Genres overlap. Device time is separate.',
              ),
              style: small,
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _localStatistics(ViewingActivity activity, int selected) {
    final data = activity.years[selected] ?? ViewingYear();
    final peak = data.seconds.fold(1, math.max);
    return [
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
      if (data.genres.isNotEmpty) Text(t('觀看時間最長的類型', 'Top genres'), style: Theme.of(context).textTheme.titleMedium),
      for (final genre in data.topGenres)
        ListTile(dense: true, title: Text(genre), subtitle: Text(duration(data.genres[genre]!))),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: activity.enabled,
        title: Text(t('在本機記錄觀看時間', 'Record viewing time on this device')),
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
            final ok = await _ask<bool>(
              (c) => AlertDialog(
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
          child: Text(t('清除本機統計', 'Clear local statistics')),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final activity = ref.watch(viewingActivityProvider);
    final tracker = ref.watch(seriesTrackerProvider);
    ref.listen(seriesTrackerProvider, (previous, next) {
      _choose();
      _dismissPrompt();
      _progress?.cancel();
      _loading = null;
      year = null;
      _local = false;
      if (next != null) unawaited(_reload());
    });
    final size = MediaQuery.sizeOf(context);
    final short = size.height <= 520 && size.width >= 560 && MediaQuery.textScalerOf(context).scale(14) <= 17;
    final compact = short || size.width < 600;
    final tabs = Wrap(
      alignment: short ? WrapAlignment.start : WrapAlignment.center,
      spacing: 8,
      children: [
        ChoiceChip(label: Text(t('追番中心', 'Following')), selected: !stats, onSelected: (_) => _switchTab(false)),
        ChoiceChip(label: Text(t('觀看統計', 'Viewing stats')), selected: stats, onSelected: (_) => _switchTab(true)),
      ],
    );
    final close = TextButton(
      onPressed: () => Navigator.pop(context),
      child: Text(MaterialLocalizations.of(context).closeButtonLabel),
    );
    final padding = compact ? 12.0 : 20.0;
    return Dialog(
      insetPadding: EdgeInsets.all(compact ? 8 : 18),
      constraints: BoxConstraints(
        maxWidth: stats
            ? 720
            : tracker == null || tracker.store.ids.isEmpty
            ? 520
            : 1160,
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(padding, 8, padding, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: tabs),
                if (short) close,
              ],
            ),
            Flexible(
              child: !stats && tracker != null && activity != null
                  ? _calendar(tracker)
                  : SingleChildScrollView(
                      key: ValueKey(stats),
                      child: SizedBox(
                        width: double.infinity,
                        child: _statisticsBody(
                          tracker == null || activity == null
                              ? [Text(t('請登入並關閉隱私模式。', 'Sign in and turn off private mode.'))]
                              : _statistics(activity, inline: short),
                        ),
                      ),
                    ),
            ),
            if (!short) Align(alignment: AlignmentDirectional.centerEnd, child: close),
          ],
        ),
      ),
    );
  }
}
