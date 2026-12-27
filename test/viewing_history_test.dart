import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

http.Response page(List<Map<String, Object?>> items, {int start = 0, int? total}) => http.Response(
  jsonEncode({'Items': items, 'TotalRecordCount': total ?? items.length, 'StartIndex': start}),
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
}
