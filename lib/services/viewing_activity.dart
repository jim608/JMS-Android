import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

class ViewingYear {
  final List<int> seconds = List.filled(12, 0);
  final Map<String, int> genres = {};
  int get total => seconds.fold(0, (a, b) => a + b);
  List<String> get topGenres {
    final names = genres.keys.toList()..sort((a, b) => genres[b]!.compareTo(genres[a]!));
    return names.take(5).toList();
  }

  void record(int month, int value, List<String> labels) {
    seconds[month - 1] += value;
    for (final genre in labels.map((s) => s.trim()).where((s) => s.isNotEmpty && s.length <= 80).toSet().take(12)) {
      if (genres.length < 256 || genres.containsKey(genre)) genres[genre] = (genres[genre] ?? 0) + value;
    }
  }

  Map<String, dynamic> toJson() => {'months': seconds, 'genres': genres};
  static ViewingYear? parse(Object? data) {
    if (data is! Map) return null;
    final months = data['months'], genres = data['genres'];
    if (months is! List || months.length != 12 || genres is! Map<String, dynamic>) return null;
    final out = ViewingYear();
    for (int i = 0; i < 12; i++) {
      final n = months[i];
      if (n is! int || n < 0) return null;
      out.seconds[i] = n;
    }
    for (final entry in genres.entries.take(256)) {
      final n = entry.value;
      if (n is int && n > 0) out.genres[entry.key] = n;
    }
    return out;
  }
}

/// Measures elapsed viewing time only when the playback clock advances.
/// No media IDs, titles, paths or timestamps are written to the activity log.
class ViewingActivity {
  final SharedPreferences store;
  final String key;
  final Map<int, ViewingYear> years = {};
  bool enabled;
  String? _lastId;
  Duration? _position;
  Duration? _at;
  int _remainder = 0;
  bool _dirty = false;
  ViewingActivity(this.store, this.key) : enabled = store.getBool('$key.enabled') ?? true {
    try {
      final data = jsonDecode(store.getString(key) ?? '{}');
      if (data is Map<String, dynamic>) {
        for (final entry in data.entries) {
          final year = int.tryParse(entry.key);
          final info = ViewingYear.parse(entry.value);
          if (year != null && info != null) years[year] = info;
        }
      }
    } on FormatException {
      /* Rebuild from new sessions. */
    }
  }
  Future<void> setEnabled(bool value) async {
    enabled = value;
    reset();
    await store.setBool('$key.enabled', value);
  }

  Future<void> clear() async {
    reset();
    years.clear();
    _dirty = false;
    await store.remove(key);
  }

  void reset() {
    _lastId = null;
    _at = null;
    _position = null;
    _remainder = 0;
  }

  void observe({
    required String id,
    required List<String> genres,
    required Duration position,
    required Duration elapsed,
    required DateTime now,
  }) {
    if (!enabled || id.isEmpty) {
      reset();
      return;
    }
    final same = _lastId == id;
    final previous = _position, start = _at;
    // Repeated buffer-only events must not reset the clock between frames.
    if (same && previous == position && start != null && elapsed - start < const Duration(seconds: 1)) return;
    _position = position;
    _at = elapsed;
    _lastId = id;
    if (!same || previous == null || start == null) {
      _remainder = 0;
      return;
    }
    final delta = (position - previous).inMilliseconds;
    final wall = (elapsed - start).inMilliseconds;
    if (wall <= 0 || wall > 30000 || delta <= 0 || delta > wall * 4 + 900) return;
    // Bound time attributed to the last frame when a backend failed to
    // signal buffering. Retain normal real-time and half-speed playback.
    _remainder += math.min(wall, delta * 2 + 50);
    if (_remainder < 1000) return;
    final seconds = _remainder ~/ 1000;
    _remainder %= 1000;
    (years[now.year] ??= ViewingYear()).record(now.month, seconds, genres);
    _dirty = true;
  }

  Future<void> flush() async {
    if (!_dirty) return;
    _dirty = false;
    if (!await store.setString(key, jsonEncode(years.map((k, v) => MapEntry(k.toString(), v.toJson()))))) _dirty = true;
  }
}

/// Date-only entries become overdue on the next civil day. A playable copy
/// takes precedence over future or incomplete metadata from the server.
enum EpisodeState { ready, started, watched, upcoming, today, unavailable, undated, unknown }

class FollowEpisode {
  const FollowEpisode(
    this.series,
    this.id,
    this.season,
    this.number,
    this.end,
    this.date,
    this.available,
    this.label, {
    this.played = false,
    this.progress = 0,
    this.hasAirTime = false,
    this.availabilityKnown = true,
  });
  final String series, id, label;
  final int season, number, end;
  final DateTime? date;
  final bool available, played, hasAirTime, availabilityKnown;
  final double progress;
  int get episodeCount => end > number ? end - number + 1 : 1;
  String get code => end > number ? 'S$season · E$number–$end' : 'S$season · E$number';

  int get percent => progress.isFinite && progress > 0 ? progress.floor().clamp(1, 100) : 0;
  EpisodeState stateAt(DateTime now) {
    if (available) {
      if (played) return EpisodeState.watched;
      return percent > 0 ? EpisodeState.started : EpisodeState.ready;
    }
    final when = date;
    if (when == null) return EpisodeState.undated;
    if (!hasAirTime && when.year == now.year && when.month == now.month && when.day == now.day) {
      return EpisodeState.today;
    }
    if (when.isAfter(now)) return EpisodeState.upcoming;
    return availabilityKnown ? EpisodeState.unavailable : EpisodeState.unknown;
  }

  // Jellyfin also sends a date alone as midnight UTC. Keep that calendar
  // day in every time zone, without claiming that midnight is an air time.
  static ({DateTime? date, bool timed}) broadcast(DateTime? premiere, String? airTime) {
    if (premiere == null) return (date: null, timed: false);
    if (premiere.hour != 0 || premiere.minute != 0 || premiere.second != 0) {
      return (date: premiere.toLocal(), timed: true);
    }
    final day = DateTime(premiere.year, premiere.month, premiere.day);
    final clock = _clock.firstMatch(airTime?.trim().toLowerCase() ?? '');
    if (clock == null) return (date: day, timed: false);
    var hour = int.parse(clock[1]!);
    final period = clock[3];
    if (period != null) {
      if (hour < 1 || hour > 12) return (date: day, timed: false);
      hour = hour % 12 + (period == 'pm' ? 12 : 0);
    } else if (hour > 23) {
      return (date: day, timed: false);
    }
    return (date: DateTime(day.year, day.month, day.day, hour, int.parse(clock[2]!)), timed: true);
  }

  static final _clock = RegExp(r'^(\d{1,2}):([0-5]\d)(?::[0-5]\d)?\s*(am|pm)?$');
}

typedef EpisodeGap = ({int season, int first, int last});

extension EpisodeGapLabel on EpisodeGap {
  String get code => 'S$season · E$first${last > first ? '–$last' : ''}';
}

String airCountdown(DateTime date, DateTime now, {required bool chinese}) {
  final duration = date.difference(now);
  if (duration <= Duration.zero) return chinese ? '尚未上架' : 'Unavailable';
  final d = duration.inDays;
  final h = duration.inHours % 24;
  final m = duration.inMinutes % 60;
  if (d > 0) return chinese ? '$d 天 $h 小時後' : 'In ${d}d ${h}h';
  if (h > 0) return chinese ? '$h 小時 $m 分後' : 'In ${h}h ${m}m';
  if (m == 0) return chinese ? '不到 1 分鐘' : 'In < 1 min';
  return chinese ? '$m 分鐘後' : 'In $m min';
}

class FollowCalendar {
  final List<FollowEpisode> entries;
  const FollowCalendar(this.entries);
  List<FollowEpisode> week(DateTime firstDay) {
    final start = DateTime(firstDay.year, firstDay.month, firstDay.day);
    final end = DateTime(start.year, start.month, start.day + 7);
    return entries.where((e) => e.date != null && !e.date!.isBefore(start) && e.date!.isBefore(end)).toList()
      ..sort(_compare);
  }

  static int _compare(FollowEpisode a, FollowEpisode b) {
    final time = a.date!.compareTo(b.date!);
    if (time != 0) return time;
    final series = a.series.compareTo(b.series);
    if (series != 0) return series;
    return a.season != b.season ? a.season.compareTo(b.season) : a.number.compareTo(b.number);
  }

  /// Show explicit past missing episodes and interior numbering gaps. Never
  /// guess a missing first episode for absolute-numbered anime or a finale.
  List<String> missing(DateTime now) => [for (final gap in gaps(now)) gap.code];

  List<EpisodeGap> gaps(DateTime now) {
    final gaps = <EpisodeGap>[];
    final bySeason = <int, List<FollowEpisode>>{};
    for (final e in entries) {
      if (e.season > 0 && e.number > 0) (bySeason[e.season] ??= []).add(e);
    }
    for (final season in bySeason.keys.toList()..sort()) {
      final coverage = <FollowEpisode>[];
      int? first;
      var last = 0;
      for (final e in bySeason[season]!) {
        final missing = e.stateAt(now) == EpisodeState.unavailable;
        if (e.available || missing) {
          first = math.min(first ?? e.number, e.number);
          last = math.max(last, math.max(e.number, e.end));
        }
        // Unknown release dates and future slots cannot justify a report.
        if (!missing) coverage.add(e);
      }
      if (first == null) continue;
      // Subtract the union of known ranges without expanding large episode
      // numbers. A local combined file can cover several virtual entries.
      var next = first;
      for (final e in coverage..sort((a, b) => a.number.compareTo(b.number))) {
        if (next > last || e.number > last) break;
        if (e.number > next) gaps.add((season: season, first: next, last: e.number - 1));
        next = math.max(next, math.max(e.number, e.end) + 1);
      }
      if (next <= last) gaps.add((season: season, first: next, last: last));
    }
    return gaps;
  }
}

/// Scoped to one open schedule. Incoming pages add only their own entries.
/// Removing or replacing any immutable calendar invalidates the day index.
class FollowSchedule {
  final _sources = <String, FollowCalendar>{};
  final _byDay = <int, List<FollowEpisode>>{};

  static int _day(DateTime d) => d.year * 512 + d.month * 32 + d.day;
  List<FollowEpisode> week(DateTime first, Set<String> ids, Map<String, FollowCalendar> calendars) {
    for (final id in _sources.keys) {
      if (!ids.contains(id) || !identical(_sources[id], calendars[id])) {
        _byDay.clear();
        _sources.clear();
        break;
      }
    }
    if (ids.length != _sources.length) {
      for (final id in ids) {
        final calendar = calendars[id];
        if (calendar == null || _sources.containsKey(id)) continue;
        _sources[id] = calendar;
        for (final episode in calendar.entries) {
          final date = episode.date;
          if (date != null) (_byDay[_day(date.toLocal())] ??= []).add(episode);
        }
      }
    }
    return <FollowEpisode>[
      // UTC is used only for normalizing *calendar labels*. No time-zone
      // offset lookup is needed for each of the seven days.
      for (var i = 0; i < 7; i++) ...?_byDay[_day(DateTime.utc(first.year, first.month, first.day + i))],
    ]..sort(FollowCalendar._compare);
  }
}

class FollowStore {
  FollowStore(this.store, this.key);
  final SharedPreferences store;
  final String key;
  bool get alerts => store.getBool('$key.alerts') ?? false;
  Future<bool> setAlerts(bool enabled) => store.setBool('$key.alerts', enabled);
  Set<String> get ids => (store.getStringList(key) ?? []).toSet();
  Future<void> toggle(String id) async {
    if (id.isEmpty) return;
    final next = ids;
    final removed = next.remove(id);
    if (!removed) next.add(id);
    await store.setStringList(key, next.toList());
    if (removed) {
      await store.remove('$key.seen.$id');
      await store.remove('$key.new.$id');
    }
  }

  Set<String> arrivals(String series) => (store.getStringList('$key.new.$series') ?? []).toSet();
  Future<void> acknowledge(String id) => store.remove('$key.new.$id');
  Future<int> update(String series, List<FollowEpisode> list) async {
    if (!ids.contains(series)) return 0;
    final known = store.getStringList('$key.seen.$series')?.toSet();
    final current = list.where((e) => e.available && e.series == series && e.id.isNotEmpty).map((e) => e.id).toSet();
    final added = known == null ? <String>{} : current.difference(known);
    if (known == null || added.isNotEmpty) {
      await store.setStringList('$key.seen.$series', {...?known, ...current}.toList());
      if (!ids.contains(series)) return 0;
    }
    // The user may have acknowledged the previous alerts while the baseline was saved.
    final previous = arrivals(series);
    final unread = previous.intersection(current)..addAll(added);
    // A missing location neither announces an arrival nor clears an unread
    // notification for an episode the server had already confirmed.
    if (previous.isNotEmpty) {
      for (final e in list) {
        if (!e.availabilityKnown && e.series == series && previous.contains(e.id)) unread.add(e.id);
      }
    }
    if (added.isNotEmpty || previous.length != unread.length) {
      await store.setStringList('$key.new.$series', unread.toList());
    }
    return added.length;
  }
}
