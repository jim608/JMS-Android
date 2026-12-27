import 'package:collection/collection.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';

enum ViewingScale { day, week, month }

/// Calendar dates, represented at UTC midnight after converting the event
/// to local time. These labels are not instants and must not be shifted again.
typedef ViewingPeriod = ({DateTime start, DateTime end, int seconds, int items});
typedef ViewingVolume = ({int seconds, int items});

/// An in-memory snapshot of the signed-in user's Jellyfin video library.
/// Each item belongs to its last played year. PlayCount is a lifetime counter,
/// so it cannot tell us the year or duration of any previous plays.
class ViewingSummary {
  const ViewingSummary({
    required this.year,
    required this.movies,
    required this.episodes,
    required this.series,
    required this.completed,
    required this.activeDays,
    required this.months,
    required this.weekdays,
    required this.hours,
    required this.genres,
    required this.titles,
    this.unknownDuration = 0,
    this.days = const {},
  });

  final int year, movies, episodes, series, completed, activeDays, unknownDuration;
  final List<int> months, weekdays, hours;
  final Map<String, int> genres, titles;
  final Map<DateTime, ViewingVolume> days;
  int get total => months.sum;

  int get longestStreak {
    // Only the first day of each run looks ahead. Works for unsorted pages.
    const step = Duration(days: 1);
    var longest = 0;
    for (final date in days.keys) {
      if (days.containsKey(date.subtract(step))) continue;
      var length = 1;
      for (var d = date.add(step); days.containsKey(d); d = d.add(step)) {
        length++;
      }
      if (length > longest) longest = length;
    }
    return longest;
  }

  /// Build just the requested view when the user opens the detail panel.
  /// Boundary weeks never include time from another year.
  List<ViewingPeriod> periods(ViewingScale scale) {
    const step = Duration(days: 1);
    final out = <ViewingPeriod>[];
    var day = DateTime.utc(year);
    while (day.year == year) {
      final start = day;
      var seconds = 0, items = 0;
      do {
        final value = days[day];
        seconds += value?.seconds ?? 0;
        items += value?.items ?? 0;
        day = day.add(step);
      } while (day.year == year &&
          switch (scale) {
            ViewingScale.day => false,
            ViewingScale.week => day.weekday != DateTime.monday,
            ViewingScale.month => day.month == start.month,
          });
      out.add((start: start, end: day.subtract(step), items: items, seconds: seconds));
    }
    return out;
  }
}

class ViewingHistory {
  const ViewingHistory(this.years, {this.undated = 0, this.countedItems = 0, this.estimatedReplays});

  final Map<int, ViewingSummary> years;
  final int undated, countedItems;
  // Lifetime only. Unknown counts are excluded, not silently treated as zero.
  final int? estimatedReplays;
  int get total => years.values.map((s) => s.total).sum;
  int get items => years.values.map((s) => s.episodes + s.movies).sum;

  static Future<ViewingHistory> load(JellyfinOpenApi api, String userId, bool Function() current) async {
    void check() {
      if (userId.isEmpty || !current()) {
        throw StateError('Viewing account changed');
      }
    }

    // Jellyfin combines filters with AND. Request completed and resumable
    // videos separately and de-duplicate replays that appear in both lists.
    final snapshot = _Snapshot();
    const limit = 200;
    for (final filter in [ItemFilter.isplayed, ItemFilter.isresumable]) {
      var start = 0;
      int? total;
      final seen = <String>{};
      Future<BaseItemDtoQueryResult> fetch(int offset) async {
        check();
        final response = await api
            .usersUserIdItemsGet(
              userId: userId,
              recursive: true,
              includeItemTypes: const [BaseItemKind.movie, BaseItemKind.episode],
              filters: [filter],
              sortBy: const [ItemSortBy.dateplayed, ItemSortBy.sortname],
              sortOrder: const [SortOrder.descending, SortOrder.ascending],
              collapseBoxSetItems: false,
              fields: const [ItemFields.genres],
              enableUserData: true,
              enableImages: false,
              enableTotalRecordCount: true,
              startIndex: offset,
              limit: limit,
            )
            .timeout(const Duration(seconds: 25));
        check();
        final page = response.body;
        final items = page?.items;
        final count = page?.totalRecordCount;
        if (response.statusCode != 200 ||
            page == null ||
            items == null ||
            (page.startIndex ?? offset) != offset ||
            (total != null && count != total) ||
            (count != null && count < offset + items.length)) {
          throw StateError('Incomplete viewing history');
        }
        return page;
      }

      // Probe one page. Only overlap requests with a known total and a
      // confirmed stride. Process results in server order even on slow links.
      var window = 1;
      pages:
      while (total == null || start < total) {
        final batch = window == 1
            ? [await fetch(start)]
            : await Future.wait([for (var i = 0; i < window; i++) fetch(start + i * limit)], eagerError: true);
        check();
        for (final page in batch) {
          total ??= page.totalRecordCount;
          final items = page.items!;
          if (items.isEmpty) {
            if (total != null && start != total) throw StateError('Missing viewing history page');
            break pages;
          }
          // Bulk marks can share a timestamp. Keep local-time conversion and
          // the calendar breakdown once per exact instant within this page.
          final times = <DateTime, DateTime>{};
          for (final item in items) {
            final id = item.id;
            if (id == null || id.isEmpty || !seen.add(id)) {
              throw StateError('Viewing history changed while paging');
            }
            snapshot.add(item, times);
          }
          start += items.length;
          // A server can lower its cap mid-request. Ignore later pages at
          // the old stride and continue at the first unconsumed row.
          if (items.length != limit) {
            window = 1;
            break;
          }
          if (total != null) window = ((total - start + limit - 1) ~/ limit).clamp(1, 3);
        }
      }
    }

    // Episodes often lack genres. Fetch parent metadata in batches, never
    // once per episode. A missing parent must not discard playback history.
    metadata:
    for (final ids in snapshot.missingParents.toList().slices(40)) {
      var start = 0;
      try {
        while (start < ids.length) {
          check();
          final response = await api
              .usersUserIdItemsGet(
                userId: userId,
                recursive: true,
                ids: ids,
                startIndex: start,
                limit: ids.length - start,
                fields: const [ItemFields.genres],
                enableUserData: false,
                enableImages: false,
                enableTotalRecordCount: true,
              )
              .timeout(const Duration(seconds: 12));
          check();
          if (response.statusCode != 200) break metadata;
          final page = response.body;
          final items = page?.items;
          if (items == null || items.isEmpty || (page?.startIndex ?? start) != start) break;
          final before = snapshot.parents.length;
          for (final item in items) {
            if (item.type == BaseItemKind.series && ids.contains(item.id)) {
              snapshot.parents.putIfAbsent(item.id!, () => (item.name, item.genres));
            }
          }
          start += items.length;
          if ((page?.totalRecordCount ?? start) <= start || before == snapshot.parents.length) break;
        }
      } catch (_) {
        // Malformed optional metadata must not erase valid playback data.
        break;
      }
    }
    check();
    return snapshot.finish();
  }
}

typedef _Parent = (String?, List<String>?);
typedef _Video = ({
  DateTime date,
  String title,
  String? parent,
  List<String> genres,
  int seconds,
  bool completed,
  bool episode,
  int plays,
});

class _Snapshot {
  final now = DateTime.now();
  final parents = <String, _Parent>{};
  final videos = <String, _Video>{};
  final undated = <String>{};

  Iterable<String> get missingParents => videos.values
      .where((v) => v.parent != null && (v.genres.isEmpty || v.title.isEmpty))
      .map((v) => v.parent!)
      .toSet();

  void add(BaseItemDto item, Map<DateTime, DateTime> times) {
    final data = item.userData;
    final episode = item.type == BaseItemKind.episode;
    if (data == null || (!episode && item.type != BaseItemKind.movie)) return;
    final completed = data.played == true;
    final position = data.playbackPositionTicks ?? 0;
    if (!completed && position <= 0) return;
    final played = data.lastPlayedDate;
    final date = played == null ? null : times[played] ??= played.toLocal();
    final id = item.id!;
    if (date == null || date.year < 1900 || date.isAfter(now)) {
      if (!videos.containsKey(id)) undated.add(id);
      return;
    }
    final previous = videos[id];
    if (previous != null && !date.isAfter(previous.date)) return;
    undated.remove(id);
    final runtime = item.runTimeTicks ?? 0;
    final ticks = runtime > 0 ? (completed ? runtime : position.clamp(0, runtime)) : position;
    videos[id] = (
      date: date,
      title: (episode ? item.seriesName : item.name)?.trim() ?? '',
      parent: episode && item.seriesId?.isNotEmpty == true ? item.seriesId : null,
      genres: item.genres ?? const <String>[],
      seconds: ticks > 0 ? ticks ~/ 10000000 : 0,
      completed: completed,
      episode: episode,
      plays: data.playCount ?? 0,
    );
  }

  ViewingHistory finish() {
    final years = <int, _Year>{};
    var counted = 0, repeats = 0;
    for (final video in videos.values) {
      if (video.plays > 0) {
        counted++;
        repeats += video.plays - 1;
      }
      (years[video.date.year] ??= _Year()).record(video, parents[video.parent]);
    }
    return ViewingHistory(
      years.map((year, value) => MapEntry(year, value.summary(year))),
      undated: undated.length,
      countedItems: counted,
      estimatedReplays: counted == 0 ? null : repeats,
    );
  }
}

class _Year {
  final months = List.filled(12, 0);
  final weekdays = List.filled(7, 0);
  final hours = List.filled(24, 0);
  final days = <int, ViewingVolume>{};
  final _suffix = <String, int>{};
  final series = <String>{};
  final titles = <String, int>{};
  final seriesNames = <String, String>{};
  final genres = <String, int>{};
  int movies = 0, episodes = 0, completed = 0, unknown = 0;

  String _uniqueLabel(String name) {
    if (!titles.containsKey(name)) return name;
    var i = _suffix[name] ?? 2;
    while (titles.containsKey('$name ($i)')) {
      i++;
    }
    _suffix[name] = i + 1;
    return '$name ($i)';
  }

  void record(_Video video, _Parent? parent) {
    final date = video.date;
    final seconds = video.seconds;
    final day = date.month * 100 + date.day;
    final prev = days[day];
    days[day] = (seconds: (prev?.seconds ?? 0) + seconds, items: (prev?.items ?? 0) + 1);
    months[date.month - 1] += seconds;
    weekdays[date.weekday - 1]++;
    hours[date.hour]++;
    if (video.completed) completed++;
    final name = video.title.isNotEmpty ? video.title : parent?.$1?.trim() ?? '';
    if (video.episode) {
      episodes++;
      if (video.parent != null || name.isNotEmpty) {
        series.add(video.parent ?? name);
      }
    } else {
      movies++;
    }
    if (seconds == 0) {
      unknown++;
      return;
    }
    // Movies are already unique by ID. Only episodes reuse a parent label.
    if (name.isNotEmpty) {
      final label = video.episode
          ? seriesNames.putIfAbsent(video.parent ?? name, () => _uniqueLabel(name))
          : _uniqueLabel(name);
      titles[label] = (titles[label] ?? 0) + seconds;
    }
    final labels = video.genres.isEmpty ? parent?.$2 ?? const <String>[] : video.genres;
    final unique = <String>{};
    for (final raw in labels) {
      final label = raw.trim();
      if (label.isEmpty || !unique.add(label)) continue;
      genres[label] = (genres[label] ?? 0) + seconds;
    }
  }

  static Map<String, int> ranked(Map<String, int> totals) {
    int order(MapEntry<String, int> a, MapEntry<String, int> b) {
      final comparison = b.value.compareTo(a.value);
      return comparison != 0 ? comparison : a.key.compareTo(b.key);
    }

    // Bound the sorted working set even for a very large movie collection.
    final best = <MapEntry<String, int>>[];
    for (final entry in totals.entries) {
      if (best.length == 10) {
        if (order(entry, best.last) >= 0) continue;
        best.removeLast();
      }
      best.insert(lowerBound(best, entry, compare: order), entry);
    }
    return Map.fromEntries(best);
  }

  ViewingSummary summary(int year) => ViewingSummary(
    year: year,
    movies: movies,
    episodes: episodes,
    series: series.length,
    completed: completed,
    activeDays: days.length,
    days: Map.unmodifiable(days.map((d, v) => MapEntry(DateTime.utc(year, d ~/ 100, d % 100), v))),
    months: months,
    weekdays: weekdays,
    hours: hours,
    genres: ranked(genres),
    titles: ranked(titles),
    unknownDuration: unknown,
  );
}
