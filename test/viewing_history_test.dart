import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show UserPolicy;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart' show offlineStateProvider;
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/providers/viewing_history_provider.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/services/viewing_history.dart';
import 'package:jms/widgets/shared/viewing_hub.dart';
import 'package:jms/widgets/shared/viewing_recap.dart';

final _account = AccountModel(
  name: 'Fixture',
  id: 'one',
  avatar: '',
  lastUsed: DateTime.utc(2026),
  incognitoMode: false,
  credentials: CredentialsModel(
    url: 'https://history.example.invalid/jellyfin',
    token: 'synthetic-access',
    serverId: 'fixture',
  ),
);

class _User extends User {
  @override
  AccountModel? build() => _account;
  void switchTo(AccountModel? next) => state = next;
}

Map<String, Object?> video(String id, DateTime? date, {bool episode = false, int duration = 7200, int? position}) => {
  'Id': id,
  'Name': id,
  'Type': episode ? 'Episode' : 'Movie',
  if (episode) 'SeriesId': 'show',
  if (!episode) 'Genres': ['Drama', ' Drama ', 'Sci-Fi'],
  'RunTimeTicks': duration * 10000000,
  'UserData': {
    'Played': position == null,
    'PlayCount': 7,
    'PlaybackPositionTicks': (position ?? 0) * 10000000,
    'LastPlayedDate': date?.toUtc().toIso8601String(),
  },
};

http.Response page(List<Map<String, Object?>> items, {int start = 0, int? total, bool includeTotal = true}) =>
    http.Response(
      jsonEncode({'Items': items, if (includeTotal) 'TotalRecordCount': total ?? items.length, 'StartIndex': start}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

typedef Handler = Future<http.Response> Function(http.Request);
ProviderContainer scope(Handler handler, {bool offline = false, SharedPreferences? prefs}) {
  final container = ProviderContainer(
    overrides: [
      userProvider.overrideWith(_User.new),
      jellyfinPrivateClientFactoryProvider.overrideWithValue(() => MockClient(handler)),
      offlineStateProvider.overrideWithValue(offline),
      if (prefs != null) ...[
        sharedPreferencesProvider.overrideWithValue(prefs),
        viewingActivityProvider.overrideWithValue(
          ViewingActivity(prefs, 'test')..years[2026] = (ViewingYear()..record(9, 18000, ['Local'])),
        ),
      ],
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<ViewingHistory?> read(ProviderContainer container) {
  final subscription = container.listen(viewingHistoryProvider, (_, _) {});
  addTearDown(subscription.close);
  return container.read(viewingHistoryProvider.future);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final night = DateTime(2026, 1, 1, 0, 20);
  final previous = DateTime(2025, 12, 31, 23, 50);
  test('scoped Jellyfin transport pages, resolves episode genres, and ignores lifetime repeat counts', () async {
    final calls = <http.Request>[];
    final film = video('film', night);
    final container = scope((request) async {
      calls.add(request);
      final q = request.url.queryParameters;
      if (q.containsKey('ids')) {
        return page([
          {
            'Id': 'show',
            'Type': 'Series',
            'Name': '海邊',
            'Genres': ['Drama'],
          },
        ]);
      }
      if (q['filters'] == 'IsResumable') {
        return page([film, video('partial', night, episode: true, position: 500), video('bad', night, position: 0)]);
      }
      if (q['startIndex'] == '0') {
        return page([film, video('episode', night, episode: true, duration: 1200)], total: 5);
      }
      return page(
        [video('old', previous), video('undated', null), video('unknown', night, duration: 0)],
        start: 2,
        total: 5,
      );
    });
    final result = (await read(container))!;
    expect(calls, hasLength(4));
    for (final request in calls) {
      expect(request.method, 'GET');
      expect(request.url.path, '/jellyfin/Users/one/Items');
      expect(request.headers['authorization'], contains('synthetic-access'));
      expect(request.url.queryParameters['enableImages'], 'false');
      expect(request.url.queryParameters['fields'], 'Genres');
      expect(request.url.queryParameters.containsKey('years'), isFalse);
    }
    expect(calls.last.url.queryParameters['ids'], 'show');
    expect(calls[1].url.queryParameters['startIndex'], '2');
    expect(calls[0].url.queryParameters['filters'], 'IsPlayed');
    expect(calls[0].url.queryParameters['enableUserData'], 'true');
    expect(result.undated, 1);
    expect(result.years.keys, unorderedEquals([2025, 2026]));
    expect(result.years[2025]!.months.last, 7200);
    final year = result.years[2026]!;
    expect((year.movies, year.series, year.episodes, year.completed), (2, 1, 2, 3));
    expect(year.unknownDuration, 1);
    expect(year.total, 8900);
    expect(year.months.first, 8900);
    expect(year.activeDays, 1);
    expect(year.hours.first, 4);
    expect(year.weekdays[night.weekday - 1], 4);
    expect(year.genres, {'Drama': 8900, 'Sci-Fi': 7200});
    expect(year.titles, {'film': 7200, '海邊': 1700});
  });

  test('history ignores invalid playback-only metadata and preserves UTF-8 fields on the wire', () async {
    final data = {
      ...video('film', night),
      'Name': '折返・雨',
      'Genres': ['雨季', '雨季'],
      'MediaSources': 'not needed by history',
      'PremiereDate': 'TBD',
      'Chapters': 7,
    };
    final container = scope((request) async {
      final rows = request.url.queryParameters['filters'] == 'IsPlayed' ? [data] : [];
      return http.Response.bytes(
        utf8.encode(jsonEncode({'Items': rows, 'TotalRecordCount': rows.length, 'StartIndex': 0})),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final result = (await read(container))!;
    expect(result.years[2026]!.titles, {'折返・雨': 7200});
    expect(result.years[2026]!.genres, {'雨季': 7200});
    expect(result.estimatedReplays, 6);
  });

  for (final invalid in ['missing items', 'wrong shape', 'invalid date', 'corrupt genre', 'invalid count']) {
    test('history rejects incomplete results on $invalid', () async {
      final film = video('film', night);
      final body = switch (invalid) {
        'missing items' => {'TotalRecordCount': 0},
        'wrong shape' => {'Items': 1},
        'invalid date' => {
          'Items': [
            {
              ...film,
              'UserData': {'LastPlayedDate': 'yesterday'},
            },
          ],
        },
        'corrupt genre' => {
          'Items': [
            {
              ...film,
              'Genres': [42],
            },
          ],
        },
        _ => {
          'Items': [film],
          'TotalRecordCount': 'one',
        },
      };
      final container = scope((_) async => http.Response(jsonEncode(body), 200));
      await expectLater(read(container), throwsStateError);
    });
  }

  test('a bulk timestamp keeps separate movies and a later partial play still wins', () async {
    final later = night.add(const Duration(milliseconds: 1));
    final container = scope((request) async {
      if (request.url.queryParameters['filters'] == 'IsResumable') {
        return page([video('a', later, position: 120)]);
      }
      return page([video('a', night), video('b', night), video('c', night)]);
    });
    final summary = (await read(container))!.years[2026]!;
    expect(summary.days.values.single, (items: 3, seconds: 14520));
    expect(summary.movies, 3);
    expect(summary.titles, {'a': 120, 'b': 7200, 'c': 7200});
    expect(summary.completed, 2);
  });

  test('large histories bound page requests and preserve server order even when replies reverse', () async {
    const total = 1201;
    final items = List.generate(total, (i) => {...video('f$i', night, duration: i + 1), 'Name': 'Remake'});
    final offsets = <int>[];
    var active = 0, peak = 0;
    final result = await read(
      scope((request) async {
        final q = request.url.queryParameters;
        if (q['filters'] != 'IsPlayed') return page([]);
        final start = int.parse(q['startIndex']!);
        final length = int.parse(q['limit']!);
        offsets.add(start);
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(Duration(milliseconds: start == 200 ? 20 : 1));
        active--;
        return page(items.skip(start).take(length).toList(), start: start, total: total);
      }),
    );
    expect(peak, inInclusiveRange(2, 3));
    expect(active, 0);
    expect(offsets, [0, 200, 400, 600, 800, 1000, 1200]);
    expect(result!.items, total);
    expect(result.total, total * (total + 1) ~/ 2);
    expect(result.years[2026]!.titles.keys.first, 'Remake (1201)');
    expect(result.years[2026]!.titles['Remake (1201)'], total);
  });

  test('pagination recovers when a proxy begins capping pages after the first full response', () async {
    const total = 850;
    final rows = List.generate(total, (i) => video('v$i', night));
    final result = await read(
      scope((request) async {
        final q = request.url.queryParameters;
        if (q['filters'] != 'IsPlayed') return page([]);
        final start = int.parse(q['startIndex']!);
        return page(rows.skip(start).take(start == 0 ? 200 : 63).toList(), start: start, total: total);
      }),
    );
    expect(result!.items, total);
    expect(result.total, total * 7200);
  });

  for (final issue in ['forbidden', 'changed total', 'wrong offset', 'duplicate']) {
    test('a concurrent page with $issue invalidates the entire snapshot before later requests', () async {
      final offsets = <int>[];
      final pending = read(
        scope((request) async {
          final start = int.parse(request.url.queryParameters['startIndex']!);
          offsets.add(start);
          if (start == 400 && issue == 'forbidden') return http.Response('denied', 403);
          return page(
            [for (int i = 0; i < 200; i++) video('f${start == 400 && issue == 'duplicate' ? i : start + i}', night)],
            start: start == 400 && issue == 'wrong offset' ? 0 : start,
            total: start == 400 && issue == 'changed total' ? 1040 : 1100,
          );
        }),
      );
      await expectLater(pending, throwsStateError);
      expect(offsets, containsAll([0, 200, 400]));
      expect(offsets.every((e) => e < 800), isTrue);
    });
  }

  test('short pages without totals advance by the returned count until each filter is empty', () async {
    final shared = video('shared', night, duration: 100);
    final played = [shared, video('film', night, duration: 200), video('old', previous, duration: 300)];
    final resumable = [shared, video('partial', night, position: 40), video('last', night, position: 50)];
    final starts = <String, List<int>>{};
    final container = scope((request) async {
      final q = request.url.queryParameters;
      final filter = q['filters']!;
      final start = int.parse(q['startIndex']!);
      (starts[filter] ??= []).add(start);
      final rows = filter == 'IsPlayed' ? played : resumable;
      return page(rows.skip(start).take(2).toList(), start: start, includeTotal: false);
    });
    final history = (await read(container))!;
    expect(history.items, 5);
    expect(history.years[2025]!.total, 300);
    expect(history.years[2026]!.total, 390);
    expect(starts, {
      'IsPlayed': [0, 2, 3],
      'IsResumable': [0, 2, 3],
    });
  });

  for (final scenario in ['duplicate', 'wrong offset', 'access denied']) {
    test('a short page without a total cannot hide a later $scenario', () async {
      final starts = <int>[];
      final container = scope((request) async {
        final q = request.url.queryParameters;
        if (q['filters'] != 'IsPlayed') return page([]);
        final start = int.parse(q['startIndex']!);
        starts.add(start);
        if (start == 0) return page([video('first', night)], includeTotal: false);
        return switch (scenario) {
          'duplicate' => page([video('first', night)], start: 1, includeTotal: false),
          'wrong offset' => page([video('other', night)], includeTotal: false),
          _ => http.Response('private error', 403),
        };
      });
      await expectLater(read(container), throwsStateError);
      expect(starts, [0, 1]);
    });
  }

  test('newest dated entry wins and unavailable parent cannot erase a partial play', () async {
    final container = scope((request) async {
      final q = request.url.queryParameters;
      if (q.containsKey('ids')) return http.Response('', 404);
      if (q['filters'] == 'IsPlayed') return page([video('same', previous)]);
      return page([video('same', night, episode: true, position: 1000, duration: 720)]);
    });
    final result = (await read(container))!;
    expect(result.years.keys, [2026]);
    expect(result.years[2026]!.total, 720);
    expect(result.years[2026]!.completed, 0);
  });

  test('remakes stay distinct while episodes with different names share a single series ID', () async {
    final container = scope((request) async {
      if (request.url.queryParameters['filters'] != 'IsPlayed') return page([]);
      return page([
        {...video('one', night), 'Name': 'Twins'},
        {...video('two', night), 'Name': 'Twins'},
        for (final id in ['Sun', 'Moon'])
          {
            ...video(id, night, episode: true),
            'SeriesName': id,
            'Genres': ['Drama'],
          },
      ]);
    });
    final year = (await read(container))!.years[2026]!;
    expect(year.titles, {'Twins': 7200, 'Twins (2)': 7200, 'Sun': 14400});
    expect(year.titles.keys.first, 'Sun');
    expect(year.series, 1);
  });

  for (final condition in ['next page', 'forbidden', 'repeated']) {
    test('optional series metadata handles a capped response followed by $condition', () async {
      final offsets = <int>[];
      final result = await read(
        scope((request) async {
          final q = request.url.queryParameters;
          if (q['filters'] == 'IsResumable') return page([]);
          if (q['filters'] == 'IsPlayed') {
            return page([
              {...video('a', night, episode: true, duration: 600), 'SeriesId': 'x'},
              {...video('b', night, episode: true, duration: 1600), 'SeriesId': 'y'},
            ]);
          }
          final start = int.parse(q['startIndex'] ?? '0');
          offsets.add(start);
          if (start > 0 && condition == 'forbidden') return http.Response('', 403);
          final first = start == 0 || condition == 'repeated';
          return page(
            [
              {
                'Id': first ? 'x' : 'y',
                'Type': 'Series',
                'Name': first ? 'Sun' : 'Moon',
                'Genres': [first ? 'Comedy' : 'Sci-Fi'],
              },
            ],
            start: start,
            total: 2,
          );
        }),
      );
      final year = result!.years[2026]!;
      expect(year.total, 2200);
      expect(year.episodes, 2);
      expect(year.titles, {'Sun': 600, if (condition == 'next page') 'Moon': 1600});
      expect(year.genres, {'Comedy': 600, if (condition == 'next page') 'Sci-Fi': 1600});
      expect(offsets, [0, 1]);
    });
  }

  test('a malformed optional parent cannot invalidate viewing time', () async {
    final container = scope((request) async {
      final q = request.url.queryParameters;
      if (q.containsKey('ids')) {
        return page([
          {'Id': 'show', 'Type': 'Series', 'Genres': 42},
        ]);
      }
      return page(q['filters'] == 'IsPlayed' ? [video('episode', night, episode: true)] : []);
    });
    expect((await read(container))!.years[2026]!.total, 7200);
  });

  for (final scenario in ['wrong offset', 'duplicate', 'missing page', 'access denied']) {
    test('does not silently count incomplete results after $scenario', () async {
      var count = 0;
      final container = scope((request) async {
        if (count++ == 0) return page([video('id', night)], total: 2);
        return switch (scenario) {
          'wrong offset' => page([video('other', night)], total: 2),
          'duplicate' => page([video('id', night)], start: 1, total: 2),
          'missing page' => page([], start: 1, total: 2),
          _ => http.Response('private error', 403),
        };
      });
      await expectLater(
        read(container),
        throwsA(
          isA<StateError>().having((error) => error.message, 'sanitized error', 'Jellyfin viewing history unavailable'),
        ),
      );
      expect(count, 2);
    });
  }

  test('offline, signed out and private sessions never send a history request', () async {
    var requests = 0;
    Future<http.Response> count(http.Request request) async {
      requests++;
      return page([]);
    }

    expect(await read(scope(count, offline: true)), isNull);
    final container = scope(count);
    final user = container.read(userProvider.notifier) as _User;
    user.switchTo(_account.copyWith(incognitoMode: true));
    expect(await read(container), isNull);
    user.switchTo(null);
    expect(await read(container), isNull);
    expect(requests, 0);
  });

  test('account change cancels pagination and discards the old response', () async {
    final gate = Completer<http.Response>();
    final started = Completer<void>();
    final paths = <String>[];
    final container = scope((request) async {
      paths.add(request.url.path);
      if (request.url.path.contains('/one/')) {
        if (!started.isCompleted) started.complete();
        return gate.future;
      }
      return page([]);
    });
    final pending = read(container);
    await started.future;
    (container.read(userProvider.notifier) as _User).switchTo(_account.copyWith(id: 'two'));
    final next = read(container);
    gate.complete(page([video('id', night)], total: 2));
    expect((await next)!.years, isEmpty);
    await pending;
    expect(paths.where((p) => p.contains('/one/')), hasLength(1));
    expect(paths.where((p) => p.contains('/two/')), hasLength(2));
  });

  testWidgets('load on demand, refresh, switch years and isolate device statistics', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final container = scope((request) async {
      calls++;
      if (calls > 2) return http.Response('', 503);
      if (request.url.queryParameters['filters'] == 'IsPlayed') {
        return page([video('current', night), video('prior', previous)]);
      }
      return page([]);
    }, prefs: prefs);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ViewingHub())),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('Viewing stats'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(tester.widget<ViewingRecap>(find.byType(ViewingRecap)).summary.total, 7200);
    await tester.tap(find.byTooltip('Previous page'));
    await tester.pumpAndSettle();
    expect(tester.widget<ViewingRecap>(find.byType(ViewingRecap)).summary.year, 2025);
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('On device'));
    await tester.pumpAndSettle();
    expect(find.text('Local'), findsOneWidget);
    expect(find.byType(ViewingRecap), findsNothing);
    await tester.tap(find.text('Year in review'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(prefs.getKeys(), isEmpty);
    await tester.tap(find.byTooltip('Refresh Jellyfin history'));
    await tester.pumpAndSettle();
    expect(calls, 3);
    expect(find.byType(ViewingRecap), findsNothing);
    expect(find.textContaining('Could not load the full'), findsOneWidget);
    expect(find.text('Local'), findsOneWidget);
  });

  test('calendar buckets preserve leap day, missing durations, week boundaries and duplicate plays', () async {
    final leap = DateTime(2024, 2, 29, 23, 59);
    final sample = video('leap', leap, duration: 60);
    final container = scope((request) async {
      if (request.url.queryParameters['filters'] == 'IsResumable') return page([sample]);
      return page([
        video('end', DateTime(2024, 12, 31), duration: 1),
        video('zero', DateTime(2024, 3, 1), duration: 0),
        sample,
        video('later', DateTime(2024, 3, 4), duration: 30),
        video('other', leap, duration: 120),
        video('undated', null),
        video('different-year', DateTime(2023, 12, 31), duration: 10),
        video('start', DateTime(2024, 1, 1), duration: 5),
      ]);
    });
    final history = (await read(container))!;
    final y = history.years[2024]!;
    expect(history.estimatedReplays, 42);
    expect(history.countedItems, 7);
    expect(history.total, 226);
    expect(history.undated, 1);
    expect(y.longestStreak, 2);
    expect(y.activeDays, 5);
    final days = y.periods(ViewingScale.day);
    final weeks = y.periods(ViewingScale.week);
    final months = y.periods(ViewingScale.month);
    expect(days, hasLength(366));
    expect((days[59].seconds, days[59].items), (180, 2));
    expect((days[60].seconds, days[60].items), (0, 1));
    expect(weeks, hasLength(53));
    expect(weeks.first.start, DateTime.utc(2024, 1, 1));
    expect(weeks.last.start, DateTime.utc(2024, 12, 30));
    expect(weeks.last.end, DateTime.utc(2024, 12, 31));
    expect((weeks[8].seconds, weeks[8].items), (180, 3));
    expect(months, hasLength(12));
    expect((months[1].seconds, months[2].seconds), (180, 30));
    for (final periods in [days, weeks, months]) {
      expect(periods.fold<int>(0, (t, p) => t + p.seconds), 216);
      expect(periods.fold<int>(0, (t, p) => t + p.items), 6);
    }
    final prior = history.years[2023]!.periods(ViewingScale.week);
    expect(prior.first.end, DateTime.utc(2023, 1, 1));
    expect(prior[1].start, DateTime.utc(2023, 1, 2));
    expect(prior.last.seconds, 10);
  });

  test('unavailable play counts are unknown, never counted as zero or multiplied by runtime', () async {
    final item = video('unknown-count', night);
    (item['UserData']! as Map).remove('PlayCount');
    final res = (await read(scope((r) async => page(r.url.queryParameters['filters'] == 'IsPlayed' ? [item] : []))))!;
    expect(res.countedItems, 0);
    expect(res.estimatedReplays, isNull);
    expect(res.total, 7200);
  });

  test('repeat title suffixes cannot overwrite real names or merge remakes', () async {
    final res = (await read(
      scope(
        (r) async => page(
          r.url.queryParameters['filters'] == 'IsPlayed'
              ? [
                  for (final (i, name) in ['A', 'A (2)', 'A', 'A', 'A (2)', 'A (3)'].indexed)
                    {...video('$i', night, duration: i + 1), 'Name': name},
                ]
              : [],
        ),
      ),
    ))!;
    expect(res.years[2026]!.titles, {'A': 1, 'A (2)': 2, 'A (3)': 3, 'A (4)': 4, 'A (2) (2)': 5, 'A (3) (2)': 6});
  });

  test('top ten use duration then canonical order, including repeated genres', () async {
    final rows = [for (var i = 20; i >= 0; i--) video('movie$i', night, duration: i > 9 ? 120 : i)];
    final result = (await read(scope((r) async => page(r.url.queryParameters['filters'] == 'IsPlayed' ? rows : []))))!;
    expect(result.years[2026]!.titles.keys.toList(), [
      'movie10',
      'movie11',
      'movie12',
      'movie13',
      'movie14',
      'movie15',
      'movie16',
      'movie17',
      'movie18',
      'movie19',
    ]);
    expect(result.years[2026]!.genres, {'Drama': 1365, 'Sci-Fi': 1365});
  });

  test('retained snapshot is never reused for another server, login or private session', () async {
    final container = scope(
      (request) async =>
          page(request.url.queryParameters['filters'] == 'IsPlayed' ? [video(request.url.host, night)] : []),
    );
    final login = container.read(userProvider.notifier) as _User;
    final sub = container.listen(viewingHistoryProvider, (_, _) {});
    expect((await container.read(viewingHistoryProvider.future))!.items, 1);
    sub.close();
    await container.pump();
    login.switchTo(_account.copyWith(incognitoMode: true));
    expect(await read(container), isNull);
    login.switchTo(
      _account.copyWith(
        credentials: _account.credentials.copyWith(
          url: 'https://second.example.invalid',
          serverId: 'elsewhere',
          token: 'new-synthetic-token',
        ),
      ),
    );
    expect((await read(container))!.years[2026]!.titles.keys, ['second.example.invalid']);
    login.switchTo(null);
    expect(await read(container), isNull);
  });

  test('only completed results can be retained and failed requests retry on re-entry', () async {
    var calls = 0;
    final container = scope((request) async => ++calls == 1 ? http.Response('', 503) : page([]));
    final sub = container.listen(viewingHistoryProvider, (_, _) {});
    await expectLater(container.read(viewingHistoryProvider.future), throwsStateError);
    sub.close();
    await container.pump();
    expect((await read(container))!.years, isEmpty);
    expect(calls, 3);
  });

  testWidgets('returning to the stats tab reuses complete results and refresh is explicit', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var calls = 0;
    final container = scope((request) async {
      calls++;
      return page(request.url.queryParameters['filters'] == 'IsPlayed' ? [video('a', night)] : []);
    }, prefs: await SharedPreferences.getInstance());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ViewingHub())),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.text('Viewing stats'));
      await tester.pumpAndSettle();
      expect(find.byType(ViewingRecap), findsOneWidget);
      if (i < 5) {
        await tester.tap(find.text('Following'));
        await tester.pumpAndSettle();
      }
    }
    expect(calls, 2);
    await tester.tap(find.byTooltip('Refresh Jellyfin history'));
    await tester.pumpAndSettle();
    expect(calls, 4);
    await tester.tap(find.text('Following'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 2));
    await tester.tap(find.text('Viewing stats'));
    await tester.pumpAndSettle();
    expect(calls, 6);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<_User> openRecap(
    WidgetTester tester, {
    List<Map<String, Object?>>? rows,
    Locale locale = const Locale('en'),
    double scale = 1,
    bool expand = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final container = scope(
      (request) async => page(
        request.url.queryParameters['filters'] == 'IsPlayed' && request.url.path.contains('/one/')
            ? rows ?? [video('leap', DateTime(2024, 2, 29)), video('march', DateTime(2024, 3, 1), duration: 1800)]
            : [],
      ),
      prefs: await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const Scaffold(body: ViewingHub()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final zh = locale.languageCode == 'zh';
    await press(tester, find.text(zh ? '觀看統計' : 'Viewing stats'));
    if (expand) await press(tester, find.text(zh ? '展開年度回顧' : 'Show highlights'));
    return container.read(userProvider.notifier) as _User;
  }

  for (final size in [const Size(320, 568), const Size(320, 640), const Size(390, 640)]) {
    testWidgets('a small portrait shows the recap actions without a blind scroll at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await openRecap(
        tester,
        locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        expand: false,
      );
      final recap = find.byType(ViewingRecap);
      final viewport = tester.getRect(find.ancestor(of: recap, matching: find.byType(SingleChildScrollView)).first);
      for (final label in ['展開年度回顧', '儲存回顧卡']) {
        final button = find.text(label);
        expect(tester.getRect(button).bottom, lessThanOrEqualTo(viewport.bottom), reason: '$label $viewport');
        expect(button.hitTestable(), findsOneWidget);
      }
      await tester.tap(find.text('展開年度回顧'));
      await tester.pumpAndSettle();
      expect(find.text('觀影節奏'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the same year is shown once in the Chinese week label even across months', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await openRecap(
      tester,
      locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      rows: [video('monday', DateTime(2026, 3, 30))],
    );
    await press(tester, find.text('每週'));
    expect(find.text('2026年3月30日 – 4月5日'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final locale in [const Locale('en'), const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')]) {
    testWidgets('trend guidance identifies the date button that returns to a single day in $locale', (tester) async {
      await openRecap(tester, locale: locale);
      final zh = locale.languageCode == 'zh';
      final daily = find.widgetWithText(ChoiceChip, zh ? '每日' : 'Daily');
      for (final period in zh ? ['每週', '每月'] : ['Weekly', 'Monthly']) {
        await press(tester, find.text(period));
        expect(find.textContaining(zh ? '箭頭間' : 'between the arrows'), findsOneWidget);
        final jump = find.byTooltip(zh ? '選擇日期' : 'Choose date');
        final date = find.descendant(of: jump, matching: find.byType(Text)).first;
        await press(tester, date);
        final picker = find.byType(DatePickerDialog);
        expect(tester.widget<DatePickerDialog>(picker).initialDate, DateTime(2024, 2, 29));
        final local = MaterialLocalizations.of(tester.element(picker));
        await press(tester, find.text(local.okButtonLabel));
        expect(tester.widget<ChoiceChip>(daily).selected, isTrue);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('a short landscape screen shows the full recap on the first frame in $locale', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(844, 390);
      addTearDown(tester.view.reset);
      await openRecap(tester, locale: locale, expand: false);
      final recap = find.byType(ViewingRecap);
      final viewport = tester.getRect(find.ancestor(of: recap, matching: find.byType(SingleChildScrollView)).first);
      final overview = find.descendant(of: recap, matching: find.byType(RepaintBoundary)).first;
      final card = tester.getRect(overview);
      expect(card.top, greaterThanOrEqualTo(viewport.top));
      expect(card.bottom, lessThanOrEqualTo(viewport.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a short screen keeps the chart period and its value together in $locale', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(844, 390);
      addTearDown(tester.view.reset);
      await openRecap(tester, locale: locale);
      final zh = locale.languageCode == 'zh';
      final title = find.text(zh ? '觀影節奏' : 'Viewing rhythm');
      await Scrollable.ensureVisible(tester.element(title), alignment: 0.01);
      await tester.pumpAndSettle();
      final viewport = tester.getRect(find.ancestor(of: title, matching: find.byType(SingleChildScrollView)).first);
      final jump = find.byTooltip(zh ? '選擇日期' : 'Choose date');
      expect(tester.getRect(jump).bottom, lessThanOrEqualTo(viewport.bottom));
      expect(tester.getRect(title).top, greaterThanOrEqualTo(viewport.top));
      expect(tester.takeException(), isNull);
    });
  }

  for (final change in ['account', 'private', 'logout', 'permission', 'server']) {
    testWidgets('the private peak date leaves with its source on $change', (tester) async {
      final user = await openRecap(tester);
      await press(tester, find.byTooltip('Choose date'));
      final picker = find.byType(DatePickerDialog);
      expect(tester.widget<DatePickerDialog>(picker).initialDate, DateTime(2024, 2, 29));
      if (change == 'logout') {
        unawaited(
          showDialog<void>(
            context: tester.element(picker),
            builder: (_) => const AlertDialog(title: Text('Other dialog')),
          ),
        );
        await tester.pumpAndSettle();
      }
      user.switchTo(switch (change) {
        'account' => _account.copyWith(id: 'two'),
        'private' => _account.copyWith(incognitoMode: true),
        'server' => _account.copyWith(credentials: _account.credentials.copyWith(serverId: 'different')),
        'permission' => _account.copyWith(
          policy: const UserPolicy(
            enableMediaPlayback: false,
            authenticationProviderId: 'stub',
            passwordResetProviderId: 'stub',
          ),
        ),
        _ => null,
      });
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog, skipOffstage: false), findsNothing);
      if (change == 'logout') expect(find.text('Other dialog'), findsOneWidget);
      expect(find.byType(ViewingHub), findsOneWidget);
    });
  }

  testWidgets('the calendar accepts typed dates using the active Material locale', (tester) async {
    await openRecap(
      tester,
      locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    );
    await press(tester, find.byTooltip('選擇日期'));
    final at = tester.element(find.byType(DatePickerDialog));
    expect(Localizations.localeOf(at).languageCode, 'zh');
    final local = MaterialLocalizations.of(at);
    await press(tester, find.byTooltip(local.inputDateModeButtonLabel));
    await tester.enterText(find.byType(TextField), local.formatCompactDate(DateTime(2024, 3, 1)));
    await press(tester, find.text(local.okButtonLabel));
    expect(find.text('30 分鐘 · 1 項'), findsOneWidget);
  });

  testWidgets('missing runtime remains unknown in the lifetime total', (tester) async {
    await openRecap(tester, rows: [video('untimed', night, duration: 0)]);
    expect(find.text('Time unknown'), findsOneWidget);
    expect(find.textContaining('· Time unknown'), findsOneWidget);
    expect(find.textContaining('0 min estimated'), findsNothing);
  });

  testWidgets('a month with no usable time and a month with no records have different labels', (tester) async {
    await openRecap(tester, rows: [video('unknown', night, duration: 0), video('known', DateTime(2026, 2, 2))]);
    await press(tester, find.text('Monthly'));
    await press(tester, find.byTooltip('Previous period'));
    expect(find.text('Time unknown · 1 item'), findsOneWidget);
    expect(find.byTooltip('January · Time unknown'), findsOneWidget);
    expect(find.byTooltip('February · 2 h 0 min'), findsOneWidget);
    expect(find.byTooltip('March · No records'), findsOneWidget);
  });

  testWidgets('the source and actions fit at 200% text size on a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openRecap(tester, scale: 2);
    await press(tester, find.text('On device'));
    expect(tester.getSize(find.text('Jellyfin')).height, lessThan(60));
    await press(tester, find.text('Year in review'));
    expect(find.byType(ViewingRecap), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rotating into the compact header keeps the selected day and highlights', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await openRecap(tester);
    await press(tester, find.byTooltip('Next period'));
    for (final size in [const Size(844, 390), const Size(390, 844)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(find.text('Hide highlights'), findsOneWidget);
      expect(find.text('30 min · 1 item'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('weekly and monthly zoom preserve the selected date, including leap day', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final container = scope(
      (r) async => page(
        r.url.queryParameters['filters'] == 'IsPlayed'
            ? [
                video('a', DateTime(2024, 2, 29), duration: 3600),
                video('b', DateTime(2024, 3, 1), duration: 1800),
                video('c', DateTime(2024, 2, 10), duration: 900),
              ]
            : [],
      ),
      prefs: await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: const Scaffold(body: ViewingHub()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Viewing stats'));
    await tap(find.text('Show highlights'));
    expect(find.text('1 h 0 min · 1 item'), findsOneWidget);
    await tap(find.text('Weekly'));
    expect(find.text('1 h 30 min · 2 items'), findsOneWidget);
    await tap(find.text('Monthly'));
    expect(find.text('1 h 15 min · 2 items'), findsOneWidget);
    await tap(find.byTooltip('Next period'));
    expect(find.text('30 min · 1 item'), findsOneWidget);
    await tap(find.text('Daily'));
    expect(find.text('30 min · 1 item'), findsOneWidget);
    await tap(find.byTooltip('Previous period'));
    expect(find.text('1 h 0 min · 1 item'), findsOneWidget);
    await tap(find.byTooltip('Choose date'));
    await tap(find.text('14').last);
    await tap(find.text('OK'));
    expect(find.text('No records'), findsOneWidget);
    await tap(find.text('Monthly'));
    expect(find.text('1 h 15 min · 2 items'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final size in [const Size(844, 390), const Size(1280, 720), const Size(390, 640), const Size(320, 480)]) {
    testWidgets('D-pad readers can reach the rankings, lifetime totals and calculation note at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await openRecap(
        tester,
        scale: size.width == 390
            ? 1.7
            : size.width == 320
            ? 2
            : 1,
        rows: [
          for (int i = 0; i < 6; i++)
            {
              ...video('Movie $i', DateTime(2024, 3, i + 1)),
              'Genres': ['Genre $i'],
            },
        ],
      );
      final date = find.descendant(of: find.byTooltip('Choose date'), matching: find.byType(Text)).first;
      await tester.ensureVisible(date);
      final selected = Focus.of(tester.element(date));
      selected.requestFocus();
      await tester.pumpAndSettle();
      expect(selected.hasPrimaryFocus, isTrue);
      final viewport = tester.getRect(find.ancestor(of: date, matching: find.byType(SingleChildScrollView)).first);
      final targets = [
        find.text('Your viewing habits'),
        find.text('Most watched titles'),
        find.text('Top genres'),
        find.text('Across all years'),
        find.textContaining('Each item counts once'),
      ];
      final visited = <int>{};
      for (int i = 0; i < 18; i++) {
        for (final (index, target) in targets.indexed) {
          if (viewport.contains(tester.getCenter(target))) visited.add(index);
        }
        if (visited.length == targets.length) break;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(visited, containsAll([0, 1, 2, 3, 4]));
      expect(selected.hasPrimaryFocus, isFalse, reason: 'Arrow keys should move focus to the recap sections');
      for (int i = 0; i < 18 && !selected.hasPrimaryFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
      }
      expect(selected.hasPrimaryFocus, isTrue);
      expect(viewport.contains(tester.getCenter(date)), isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('daily detail, streak and lifetime count are separate from the annual export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = scope((request) async {
      final leap = DateTime(2024, 2, 29);
      return page(
        request.url.queryParameters['filters'] == 'IsPlayed'
            ? [
                video('one', DateTime(2024, 2, 28)),
                video('two', leap),
                video('three', DateTime(2024, 3, 1), duration: 0),
                video('four', DateTime(2023, 12, 31)),
              ]
            : [video('two', leap)],
      );
    }, prefs: await SharedPreferences.getInstance());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ViewingHub())),
      ),
    );
    await tester.tap(find.text('Viewing stats'));
    await tester.pumpAndSettle();
    final expand = find.text('Show highlights');
    await tester.ensureVisible(expand);
    await tester.pumpAndSettle();
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(find.textContaining('3 consecutive days'), findsOneWidget);
    expect(find.textContaining('24 estimated replays'), findsOneWidget);
    expect(find.text('Daily'), findsOneWidget);
    expect(find.text('Weekly'), findsOneWidget);
    expect(find.text('Monthly'), findsOneWidget);
    final recap = find.byType(ViewingRecap);
    final boundary = find.descendant(of: recap, matching: find.byType(RepaintBoundary)).first;
    expect(find.descendant(of: boundary, matching: find.textContaining('replays')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
