import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/services/viewing_activity.dart';

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  FollowEpisode ep(int n, {bool available = true, int? end, int? day}) =>
      FollowEpisode('s', 'e$n', 1, n, end ?? n, DateTime(2026, 12, day ?? n), available, 'name');
  test('calendar has a half-open week and respects multi-episode ranges and unaired dates', () {
    final cal = FollowCalendar([ep(2, end: 3), ep(5), ep(6, available: false), ep(7), ep(8, available: false)]);
    expect(cal.week(DateTime(2026, 12, 1)).map((e) => e.number), [2, 5, 6, 7]);
    expect(cal.missing(DateTime(2026, 12, 7)), ['S1 · E4', 'S1 · E6']);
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
