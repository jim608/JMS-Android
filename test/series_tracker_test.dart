import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart' show offlineStateProvider;
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/widgets/shared/viewing_hub.dart';

class _User extends User {
  @override
  AccountModel? build() => null;

  void signIn(String id, {String token = ''}) {
    state = AccountModel(
      id: id,
      name: 'Test',
      avatar: '',
      lastUsed: DateTime.utc(2026),
      credentials: CredentialsModel(serverId: 'server', token: token),
      incognitoMode: false,
    );
  }
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _Episodes implements JellyService {
  final requests = <String>[];
  final paused = <String, Completer<void>>{};
  final failures = <String>{};
  final partial = <String>{};
  int? count = 2;
  dto.LocationType? location = dto.LocationType.filesystem;
  bool placeholder = false;
  DateTime? premiere;
  final duplicate = <String>{};
  int active = 0;
  int peak = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #showsSeriesIdEpisodesGet ||
        invocation.namedArguments[#allowOfflineFallback] != false ||
        invocation.namedArguments[#enableImages] != false) {
      throw StateError('Expected an online episode lookup without images');
    }
    return _episodes(invocation.namedArguments[#seriesId] as String);
  }

  Future<Response<dto.BaseItemDtoQueryResult>> _episodes(String series) async {
    requests.add(series);
    active++;
    if (active > peak) peak = active;
    try {
      await paused[series]?.future;
      if (failures.contains(series)) throw StateError('Failed episode request');
      return Response(
        http.Response('', 200),
        dto.BaseItemDtoQueryResult(
          totalRecordCount: partial.contains(series) ? 3 : count,
          items: [
            for (final n in [1, duplicate.contains(series) ? 1 : 3])
              dto.BaseItemDto(
                id: '$series-$n',
                seriesId: series,
                seriesName: 'Show $series',
                parentIndexNumber: 1,
                indexNumber: n,
                locationType: location,
                isPlaceHolder: placeholder,
                premiereDate: premiere,
              ),
          ],
        ),
      );
    } finally {
      active--;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late _Episodes service;
  late ProviderContainer container;
  late _User user;
  late SeriesTracker tracker;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    service = _Episodes();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        userProvider.overrideWith(_User.new),
        jellyApiProvider.overrideWith(() => _Api(service)),
        offlineStateProvider.overrideWithValue(false),
        viewingActivityProvider.overrideWithValue(ViewingActivity(prefs, 'viewing')),
      ],
    );
    addTearDown(container.dispose);
    user = container.read(userProvider.notifier) as _User;
    user.signIn('one');
    tracker = container.read(seriesTrackerProvider)!;
  });

  test('Home rotates four series, the hub fills gaps and fresh results expire per series', () async {
    var now = DateTime.utc(2026);
    final timed = SeriesTracker(tracker.ref, tracker.store, now: () => now);
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      await timed.store.toggle(id);
    }
    await timed.refresh();
    await timed.refresh();
    expect(service.requests, ['a', 'b', 'c', 'd']);
    now = now.add(const Duration(minutes: 2));
    await timed.refresh(all: true);
    await timed.refresh(all: true);
    expect(service.requests, ['a', 'b', 'c', 'd', 'e']);
    now = now.add(const Duration(minutes: 8));
    service.requests.clear();
    await timed.refresh(all: true);
    expect(service.requests, ['a', 'b', 'c', 'd']);
    service.requests.clear();
    await timed.refresh(all: true, force: true);
    expect(service.requests, ['a', 'b', 'c', 'd', 'e']);
  });

  test('overlapping refreshes share three slots and failures retry independently', () async {
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      await tracker.store.toggle(id);
    }
    service.paused['a'] = Completer<void>();
    service.failures.add('b');
    final home = tracker.refresh();
    final hub = tracker.refresh(all: true);
    expect(service.requests, ['a', 'b', 'c']);
    await Future<void>.delayed(Duration.zero);
    expect(service.requests, ['a', 'b', 'c', 'd', 'e']);
    expect(service.peak, 3);
    expect(tracker.calendars.keys, unorderedEquals(['c', 'd', 'e']));
    expect(tracker.failures, {'b'});
    service.paused['a']!.complete();
    await Future.wait([home, hub]);
    service.failures.clear();
    service.requests.clear();
    await tracker.refresh(all: true);
    expect(service.requests, ['b']);
    expect(tracker.failures, isEmpty);
    expect(tracker.calendars, hasLength(5));
  });

  test('a gap confirmation bypasses fresh data and rejects an incomplete response', () async {
    await tracker.store.toggle('a');
    await tracker.refresh(all: true);
    final calendar = tracker.calendars['a']!;
    expect(calendar.gaps(DateTime.now()), hasLength(1));
    service.partial.add('a');
    await tracker.refreshSeries('a');
    expect(service.requests, ['a', 'a']);
    expect(tracker.failures, {'a'});
    expect(tracker.calendars['a'], same(calendar));
    service.partial.clear();
    await tracker.refreshSeries('a');
    expect(tracker.failures, isEmpty);
    expect(service.requests, ['a', 'a', 'a']);
  });

  test('a smaller declared count is a partial response but an omitted count remains supported', () async {
    await tracker.store.toggle('a');
    await tracker.refresh(all: true);
    final previous = tracker.calendars['a'];
    service.count = 1;
    await tracker.refreshSeries('a');
    expect(tracker.failures, {'a'});
    expect(tracker.calendars['a'], same(previous));
    service.count = null;
    await tracker.refreshSeries('a');
    expect(tracker.failures, isEmpty);
    expect(tracker.calendars['a'], isNot(same(previous)));
  });

  for (final type in [null, dto.LocationType.swaggerGeneratedUnknown]) {
    test('uncertain location $type cannot create a playable episode, report or alert', () async {
      await tracker.store.toggle('a');
      service.premiere = DateTime.utc(2026, 12, 28);
      service.location = dto.LocationType.virtual;
      await tracker.refreshSeries('a');
      service.location = type;
      expect(await tracker.refresh(all: true, force: true), 0);
      expect(tracker.store.arrivals('a'), isEmpty);
      final data = tracker.calendars['a']!;
      expect(data.entries, hasLength(2));
      expect(data.entries.first.available, isFalse);
      expect(data.entries.first.stateAt(DateTime(2026, 12, 27)), EpisodeState.upcoming);
      expect(data.entries.first.stateAt(DateTime(2026, 12, 29)), isNot(EpisodeState.unavailable));
      expect(data.gaps(DateTime(2026, 12, 29)), isEmpty);
      service.location = dto.LocationType.filesystem;
      expect(await tracker.refresh(all: true, force: true), 2);
      service.location = type;
      await tracker.refreshSeries('a');
      expect(tracker.store.arrivals('a'), {'a-1', 'a-3'});
    });
  }

  test('a local placeholder is not a playable file', () async {
    await tracker.store.toggle('a');
    service.premiere = DateTime.utc(2026, 12, 28);
    service.placeholder = true;
    await tracker.refreshSeries('a');
    expect(tracker.calendars['a']!.entries.first.available, isFalse);
    expect(tracker.calendars['a']!.entries.first.stateAt(DateTime(2026, 12, 27)), EpisodeState.upcoming);
  });

  test('a new login for the same account discards the in-flight snapshot but preserves follows', () async {
    await tracker.store.toggle('a');
    service.paused['a'] = Completer<void>();
    final first = tracker.refresh(all: true);
    user.signIn('one', token: 'second');
    final other = container.read(seriesTrackerProvider)!;
    service.paused['a']!.complete();
    await first;
    expect(other, isNot(same(tracker)));
    expect(other.store.ids, {'a'});
    expect(other.calendars, isEmpty);
    expect(tracker.calendars, isEmpty);
  });

  test('duplicate episode IDs cannot replace a complete snapshot or produce a missing report', () async {
    await tracker.store.toggle('a');
    await tracker.refresh(all: true);
    final previous = tracker.calendars['a'];
    service.duplicate.add('a');
    await tracker.refreshSeries('a');
    expect(tracker.failures, {'a'});
    expect(tracker.calendars['a'], same(previous));
  });

  test('a new account cannot consume old in-flight, queued or cached results', () async {
    for (final id in ['a', 'b', 'c', 'd']) {
      await tracker.store.toggle(id);
      service.paused[id] = Completer<void>();
    }
    final initial = tracker.refresh(all: true);
    user.signIn('two');
    final other = container.read(seriesTrackerProvider)!;
    expect(other.store.ids, isEmpty);
    for (final gate in service.paused.values) {
      gate.complete();
    }
    await initial;
    expect(service.requests, ['a', 'b', 'c']);
    expect(tracker.calendars, isEmpty);
    expect(other.calendars, isEmpty);
    await other.store.toggle('a');
    await other.refresh(all: true);
    expect(service.requests, ['a', 'b', 'c', 'a']);
    expect(other.calendars.keys, ['a']);
  });

  testWidgets('a long following list paints the visible rows and can reach the last one without refetch', (
    tester,
  ) async {
    final ids = List.generate(80, (i) => 'test-$i');
    await prefs.setStringList(tracker.store.key, ids);
    await tracker.refresh(all: true);
    expect(service.requests, hasLength(ids.length));
    service.requests.clear();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ViewingHub())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show test-0'), findsOneWidget);
    expect(find.text('Show test-79'), findsNothing);
    expect(find.byTooltip('Unfollow series').evaluate().length, lessThan(15));
    await tester.scrollUntilVisible(find.text('Show test-79'), 420, maxScrolls: 50);
    await tester.pumpAndSettle();
    expect(find.text('Show test-79'), findsOneWidget);
    expect(service.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets('the hub shows fast series while loading, reuses them on reopen and allows manual refresh', (
    tester,
  ) async {
    await tracker.store.toggle('fast');
    await tracker.store.toggle('slow');
    service.paused['slow'] = Completer<void>();
    Widget hub() => UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ViewingHub())),
    );
    await tester.pumpWidget(hub());
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Show fast'), findsOneWidget);
    expect(find.text('Show slow'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    service.paused['slow']!.complete();
    await tester.pumpAndSettle();
    // The completed result is in the model immediately. Its row lives in a
    // lazy viewport, so reach it through the same scroll gesture as a user.
    expect(tracker.calendars.keys, unorderedEquals(['fast', 'slow']));
    await tester.scrollUntilVisible(find.text('Show slow'), 100, maxScrolls: 5);
    await tester.pumpAndSettle();
    expect(find.text('Show slow'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(hub());
    await tester.pumpAndSettle();
    expect(service.requests, ['fast', 'slow']);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(service.requests, ['fast', 'slow', 'fast', 'slow']);
  });
}
