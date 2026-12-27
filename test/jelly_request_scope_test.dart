import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/user_provider.dart';

import 'linux_connectivity_http_fallback_test.dart'
    show FixtureUser, ProbeBackend, healthy, pumpEvents, waitForProbe, withFixture;

http.Response _episodes() =>
    http.Response('{"Items":[],"TotalRecordCount":0}', 200, headers: {'content-type': 'application/json'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const second = 'https://second.example.invalid';
  const series = 'first-series';

  for (final change in ['account', 'server', 'route', 'token', 'sign out', 'A B A', 'profile']) {
    test('a pending episode lookup cannot follow a changed login ($change)', () async {
      final probe = Completer<http.Response>();
      final sent = <Uri>[];
      await withFixture(
        ProbeBackend(results: [ConnectivityResult.wifi]),
        (request) {
          if (request.url.path.endsWith('/System/Info/Public')) return probe.future;
          sent.add(request.url);
          return _episodes();
        },
        (container) async {
          await pumpEvents();
          final user = container.read(userProvider.notifier) as FixtureUser;
          final origin = container.read(userProvider)!;
          final api = container.read(jellyApiProvider).api;
          final request = api.showsSeriesIdEpisodesGet(seriesId: series, userId: origin.id);
          await pumpEvents();
          expect(sent, isEmpty);
          switch (change) {
            case 'account':
              user.signIn(origin.copyWith(id: 'another-user'));
            case 'server':
              user.replace(second);
            case 'route':
              container.read(serverUrlProvider.notifier).state = second;
            case 'token':
              user.signIn(origin.copyWith(credentials: origin.credentials.copyWith(token: 'new-session')));
            case 'sign out':
              user.signOut();
            case 'A B A':
              user.replace(second);
              user.signIn(origin);
            case 'profile':
              user.signIn(origin.copyWith(name: 'Updated profile'));
          }
          probe.complete(healthy());
          if (change == 'profile') {
            expect((await request).statusCode, 200);
            expect(sent.single.host, 'jellyfin.example.invalid');
            expect(sent.single.path, '/Shows/first-series/Episodes');
            expect(sent.single.queryParameters['userId'], 'fixture-user');
          } else {
            final error = await request.then<Object?>((_) => null, onError: (Object e) => e);
            expect(sent, isEmpty);
            expect(error, isA<StateError>());
          }
          await waitForProbe(container);
          if (change == 'server') {
            final fresh = await api.showsSeriesIdEpisodesGet(seriesId: 'second-series', userId: origin.id);
            expect(fresh.statusCode, 200);
            expect(sent.single.host, 'second.example.invalid');
            expect(sent.single.path, '/Shows/second-series/Episodes');
          }
        },
      );
    });
  }

  test('a login change in the same event cannot reroute an episode lookup', () async {
    final sent = <Uri>[];
    await withFixture(
      ProbeBackend(results: [ConnectivityResult.wifi]),
      (request) {
        if (request.url.path.endsWith('/System/Info/Public')) return healthy();
        sent.add(request.url);
        return _episodes();
      },
      (container) async {
        await waitForProbe(container);
        final user = container.read(userProvider.notifier) as FixtureUser;
        final api = container.read(jellyApiProvider).api;
        final request = api.showsSeriesIdEpisodesGet(seriesId: series, userId: 'fixture-user');
        user.replace(second);
        final error = await request.then<Object?>((_) => null, onError: (Object e) => e);
        expect(sent, isEmpty);
        expect(error, isA<StateError>());
        await waitForProbe(container);
      },
    );
  });

  test('a successful response from an earlier login cannot reach the new session', () async {
    final entered = Completer<void>();
    final pending = Completer<http.Response>();
    await withFixture(
      ProbeBackend(results: [ConnectivityResult.wifi]),
      (request) {
        if (request.url.path.endsWith('/System/Info/Public')) return healthy();
        entered.complete();
        return pending.future;
      },
      (container) async {
        await waitForProbe(container);
        final api = container.read(jellyApiProvider).api;
        final request = api.showsSeriesIdEpisodesGet(seriesId: series, userId: 'fixture-user');
        await entered.future.timeout(const Duration(seconds: 3));
        (container.read(userProvider.notifier) as FixtureUser).replace(second);
        pending.complete(_episodes());
        await expectLater(request, throwsStateError);
        await waitForProbe(container);
      },
    );
  });

  for (final switched in [true, false]) {
    test('retrying a timed-out request requires the same login (switched $switched)', () async {
      final entered = Completer<void>();
      final pending = Completer<http.Response>();
      var sends = 0;
      await withFixture(
        ProbeBackend(results: [ConnectivityResult.wifi]),
        (request) {
          if (request.url.path.endsWith('/System/Info/Public')) return healthy();
          if (++sends > 1) return _episodes();
          entered.complete();
          return pending.future;
        },
        (container) async {
          await waitForProbe(container);
          final api = container.read(jellyApiProvider).api;
          final request = api.showsSeriesIdEpisodesGet(seriesId: series, userId: 'fixture-user');
          await entered.future.timeout(const Duration(seconds: 3));
          if (switched) (container.read(userProvider.notifier) as FixtureUser).replace(second);
          pending.completeError(TimeoutException('transport timeout'));
          if (switched) {
            await expectLater(request, throwsStateError);
            expect(sends, 1);
          } else {
            expect((await request).statusCode, 200);
            expect(sends, 2);
          }
          await waitForProbe(container);
        },
      );
    });
  }
}
