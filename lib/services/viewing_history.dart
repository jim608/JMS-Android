import 'package:collection/collection.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';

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
  });

  final int year, movies, episodes, series, completed, activeDays, unknownDuration;
  final List<int> months, weekdays, hours;
  final Map<String, int> genres, titles;
  int get total => months.sum;
}

class ViewingHistory {
  const ViewingHistory(this.years, {this.undated = 0});

  final Map<int, ViewingSummary> years;
  final int undated;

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
      while (true) {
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
              startIndex: start,
              limit: limit,
            )
            .timeout(const Duration(seconds: 25));
        check();
        final page = response.body;
        final items = page?.items;
        total ??= page?.totalRecordCount;
        if (response.statusCode != 200 ||
            items == null ||
            (page?.startIndex ?? start) != start ||
            (total != null && (page?.totalRecordCount != total || total < start + items.length))) {
          throw StateError('Incomplete viewing history');
        }
        for (final item in items) {
          final id = item.id;
          if (id == null || id.isEmpty || !seen.add(id)) {
            throw StateError('Viewing history changed while paging');
          }
          snapshot.add(item);
        }
        start += items.length;
        if (total == null ? items.length < limit : start == total) break;
        if (items.isEmpty) throw StateError('Missing viewing history page');
      }
    }

    // Episodes often lack genres. Fetch parent metadata in batches, never
    // once per episode. A missing parent must not discard playback history.
    for (final ids in snapshot.missingParents.toList().slices(40)) {
      check();
      try {
        final response = await api
            .usersUserIdItemsGet(
              userId: userId,
              recursive: true,
              ids: ids,
              fields: const [ItemFields.genres],
              enableUserData: false,
              enableImages: false,
            )
            .timeout(const Duration(seconds: 12));
        if (response.statusCode != 200) break;
        for (final item in response.body?.items ?? const <BaseItemDto>[]) {
          if (item.type == BaseItemKind.series && ids.contains(item.id)) {
            snapshot.parents[item.id!] = (item.name, item.genres);
          }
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

  void add(BaseItemDto item) {
    final data = item.userData;
    final episode = item.type == BaseItemKind.episode;
    if (data == null || (!episode && item.type != BaseItemKind.movie)) return;
    final completed = data.played == true;
    final position = data.playbackPositionTicks ?? 0;
    if (!completed && position <= 0) return;
    final date = data.lastPlayedDate?.toLocal();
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
    );
  }

  ViewingHistory finish() {
    final years = <int, _Year>{};
    for (final MapEntry(:key, value: video) in videos.entries) {
      (years[video.date.year] ??= _Year()).record(key, video, parents[video.parent]);
    }
    return ViewingHistory(years.map((year, value) => MapEntry(year, value.summary(year))), undated: undated.length);
  }
}

class _Year {
  final months = List.filled(12, 0);
  final weekdays = List.filled(7, 0);
  final hours = List.filled(24, 0);
  final days = <int>{};
  final series = <String>{};
  final titles = <String, int>{};
  final names = <(bool, String), String>{};
  final genres = <String, int>{};
  int movies = 0, episodes = 0, completed = 0, unknown = 0;

  void record(String id, _Video video, _Parent? parent) {
    final date = video.date;
    final seconds = video.seconds;
    days.add(date.month * 100 + date.day);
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
    // Use stable media IDs for grouping. Distinguish remakes or a film
    // and a series sharing a name without exposing IDs on the recap.
    if (name.isNotEmpty) {
      final key = (video.episode, video.episode ? video.parent ?? name : id);
      final label = names.putIfAbsent(key, () {
        var text = name;
        for (var i = 2; titles.containsKey(text); i++) {
          text = '$name ($i)';
        }
        return text;
      });
      titles[label] = (titles[label] ?? 0) + seconds;
    }
    final labels = video.genres.isEmpty ? parent?.$2 ?? const <String>[] : video.genres;
    for (final label in labels.map((s) => s.trim()).where((s) => s.isNotEmpty).toSet()) {
      genres[label] = (genres[label] ?? 0) + seconds;
    }
  }

  static Map<String, int> ranked(Map<String, int> totals) => Map.fromEntries(
    totals.entries
        .sorted((a, b) {
          final comparison = b.value.compareTo(a.value);
          return comparison != 0 ? comparison : a.key.compareTo(b.key);
        })
        .take(10),
  );

  ViewingSummary summary(int year) => ViewingSummary(
    year: year,
    movies: movies,
    episodes: episodes,
    series: series.length,
    completed: completed,
    activeDays: days.length,
    months: months,
    weekdays: weekdays,
    hours: hours,
    genres: ranked(genres),
    titles: ranked(titles),
    unknownDuration: unknown,
  );
}
