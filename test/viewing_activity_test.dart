import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/services/viewing_activity.dart';

class _Writes implements SharedPreferences {
  _Writes(this.prefs);
  final SharedPreferences prefs;
  int writes = 0;
  @override
  List<String>? getStringList(String key) => prefs.getStringList(key);
  @override
  Future<bool> setStringList(String key, List<String> value) {
    writes++;
    return prefs.setStringList(key, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  FollowEpisode ep(int n, {bool available = true, int? end, int? day, bool timed = false}) =>
      FollowEpisode('s', 'e$n', 1, n, end ?? n, DateTime(2026, 12, day ?? n), available, 'name', hasAirTime: timed);
  test('calendar has a half-open week and respects multi-episode ranges and unaired dates', () {
    final cal = FollowCalendar([ep(2, end: 3), ep(5), ep(6, available: false), ep(7), ep(8, available: false)]);
    expect(cal.week(DateTime(2026, 12, 1)).map((e) => e.number), [2, 5, 6, 7]);
    expect(cal.missing(DateTime(2026, 12, 7)), ['S1 · E4', 'S1 · E6']);
  });
  test('unchanged snapshots write nothing, a new episode still persists until dismissed', () async {
    final writes = _Writes(prefs);
    final store = FollowStore(writes, 'follow');
    await store.toggle('s');
    await store.update('s', [ep(1)]);
    writes.writes = 0;
    for (int j = 0; j < 6; j++) {
      expect(await store.update('s', [ep(1)]), 0);
    }
    expect(writes.writes, 0);
    expect(await store.update('s', [ep(1), ep(2)]), 1);
    expect(store.arrivals('s'), {'e2'});
    writes.writes = 0;
    await store.update('s', [ep(2), ep(1)]);
    expect(writes.writes, 0);
    await store.update('s', [ep(1)]);
    expect(store.arrivals('s'), isEmpty);
  });
  test('first sync sets a baseline and only newly playable episodes trigger an alert', () async {
    final following = FollowStore(prefs, 'server/account');
    await following.toggle('s');
    expect(await following.update('s', [ep(1), ep(2, available: false)]), 0);
    expect(await following.update('s', [ep(1), ep(2)]), 1);
    expect(await following.update('s', [ep(1), ep(2)]), 0);
    expect(following.arrivals('s'), {'e2'});
    expect(FollowStore(prefs, 'other').arrivals('s'), isEmpty);
    await following.acknowledge('s');
    expect(following.arrivals('s'), isEmpty);
    await following.toggle('s');
    expect(await following.update('s', [ep(3)]), 0);
  });
  test('an acknowledgement during refresh cannot bring back earlier arrivals', () async {
    final store = FollowStore(prefs, 'current');
    await store.toggle('s');
    await store.update('s', [ep(1)]);
    await store.update('s', [ep(1), ep(2)]);
    expect(store.arrivals('s'), {'e2'});
    final loading = store.update('s', [ep(1), ep(2), ep(3)]);
    await store.acknowledge('s');
    expect(await loading, 1);
    expect(store.arrivals('s'), {'e3'});
  });
  test('countdown and gaps respect future releases and range boundaries', () {
    final now = DateTime(2026, 12, 6);
    final gaps = FollowCalendar([
      ep(1),
      ep(5),
      ep(6, available: false, end: 7, timed: true),
      ep(9, available: false),
    ]).gaps(now);
    expect(gaps, [(season: 1, first: 2, last: 4), (season: 1, first: 6, last: 7)]);
    expect(gaps.first.code, 'S1 · E2–4');
    expect(airCountdown(now.add(const Duration(hours: 25)), now, chinese: true), '1 天 1 小時後');
    expect(airCountdown(now.add(const Duration(minutes: 72)), now, chinese: false), 'In 1h 12m');
    expect(airCountdown(now, now, chinese: false), 'Unavailable');
    expect(airCountdown(now.add(const Duration(seconds: 5)), now, chinese: false), 'In < 1 min');
  });
  test('weekly index follows replacements and removals, including an incomplete fetch', () {
    final schedule = FollowSchedule();
    final first = DateTime(2026, 12, 1);
    final sources = {
      's': FollowCalendar([ep(6), ep(4), ep(3), ep(1), ep(9)]),
      'z': FollowCalendar([FollowEpisode('z', 'z', 1, 1, 1, DateTime(2026, 12, 1), true, 'title')]),
    };
    final ids = {'s', 'z', 'pending'};
    List<String> idsFor(DateTime d) => schedule.week(d, ids, sources).map((e) => e.id).toList();
    expect(idsFor(first), ['e1', 'z', 'e3', 'e4', 'e6']);
    expect(idsFor(DateTime(2026, 12, 8)), ['e9']);
    sources['s'] = FollowCalendar([ep(3), ep(5)]);
    expect(idsFor(first), ['z', 'e3', 'e5']);
    ids.remove('s');
    expect(idsFor(first), ['z']);
    sources.remove('z');
    expect(idsFor(first), isEmpty);
    ids.add('s');
    expect(idsFor(first), ['e3', 'e5']);
  });

  test('expiry of a real air time differs from unknown time, playback wins over schedule', () {
    final time = DateTime(2026, 12, 6, 15);
    FollowEpisode example(bool ready, double progress, {bool played = false}) =>
        FollowEpisode('s', 'test', 1, 6, 6, time, ready, '', hasAirTime: true, progress: progress, played: played);
    expect(example(false, 0).stateAt(time.subtract(const Duration(seconds: 1))), EpisodeState.upcoming);
    expect(example(false, 0).stateAt(time), EpisodeState.unavailable);
    expect(ep(6, available: false).stateAt(time), EpisodeState.today);
    expect(example(true, double.nan).stateAt(time), EpisodeState.ready);
    expect(example(true, .4).stateAt(time), EpisodeState.started);
    expect(example(true, 35, played: true).stateAt(time), EpisodeState.watched);
    expect(example(true, 0).stateAt(DateTime(2026)), EpisodeState.ready);
  });
  test('date-only, undated and future airings never become missing early', () {
    final today = DateTime(2026, 12, 6, 16);
    final scheduled = ep(6, available: false);
    final undated = const FollowEpisode('s', 'none', 1, 7, 7, null, false, 'TBD');
    final next = ep(8, available: false);
    final calendar = FollowCalendar([ep(5), scheduled, undated, next, ep(9, day: 4)]);
    expect(calendar.missing(today), isEmpty);
    expect(calendar.missing(DateTime(2026, 12, 7)), ['S1 · E6']);
    expect(calendar.missing(DateTime(2026, 12, 9)), ['S1 · E6', 'S1 · E8']);
  });

  test('playable and combined episodes mask overlapping missing ranges in either order', () {
    final all = [ep(1), ep(2, available: false, end: 6), ep(3, end: 4), ep(6), ep(2, available: false), ep(8)];
    for (final entries in [all, all.reversed.toList()]) {
      expect(FollowCalendar(entries).missing(DateTime(2026, 12, 20)), ['S1 · E2', 'S1 · E5', 'S1 · E7']);
    }
  });

  test('system alerts are opt-in per account', () async {
    final store = FollowStore(prefs, 'one');
    expect(store.alerts, isFalse);
    await store.setAlerts(true);
    expect(FollowStore(prefs, 'one').alerts, isTrue);
    expect(FollowStore(prefs, 'two').alerts, isFalse);
    await store.setAlerts(false);
    expect(store.alerts, isFalse);
  });
  test('elapsed time ignores seeks, stalls, resets, pauses and duplicate genre labels', () async {
    final activity = ViewingActivity(prefs, 'scope');
    void feed(int tick, int pos) => activity.observe(
      id: 'private-id',
      genres: ['A', 'B', 'B'],
      position: Duration(seconds: pos),
      elapsed: Duration(seconds: tick),
      now: DateTime(2026, 12, 2),
    );
    feed(0, 0);
    activity.observe(
      id: 'private-id',
      genres: ['A'],
      position: Duration.zero,
      elapsed: const Duration(milliseconds: 995),
      now: DateTime(2026, 12, 2),
    );
    feed(1, 1);
    feed(2, 130);
    feed(3, 130);
    feed(4, 131);
    feed(600, 700);
    activity.reset();
    feed(601, 701);
    feed(602, 702);
    await activity.flush();
    expect(prefs.getString('scope'), isNot(contains('private-id')));
    final year = ViewingActivity(prefs, 'scope').years[2026]!;
    expect(year.seconds.last, 3);
    expect(year.total, 3);
    expect(year.genres, {'A': 3, 'B': 3});
    await activity.setEnabled(false);
    feed(603, 703);
    feed(604, 704);
    expect(activity.years[2026]!.total, 3);
    await activity.clear();
    expect(ViewingActivity(prefs, 'scope').years, isEmpty);
  });
}
