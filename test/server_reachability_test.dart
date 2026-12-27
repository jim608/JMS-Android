import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
// The test backend implements the locked plugin's platform interface.
// ignore: depend_on_referenced_packages
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart'
    show ConnectivityPlatform;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/user_provider.dart';

import 'linux_connectivity_http_fallback_test.dart'
    show ProbeBackend, fixtureAccount, fixtureUrl, healthy, pumpEvents, waitForProbe;

class _Session extends User {
  _Session(this.token);
  final String token;

  @override
  AccountModel build() {
    final user = fixtureAccount();
    return user.copyWith(credentials: user.credentials.copyWith(token: token));
  }

  void switchAccount() => state = build().copyWith(id: 'second-user');
  void signOut() => state = null;
}

http.Response _views() => http.Response(
  '{"Items":[],"TotalRecordCount":0}',
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<void> _exercise(
  Future<void> Function(ProviderContainer, ProbeBackend, JellyfinOpenApi) check, {
  FutureOr<http.Response> Function()? serve,
  FutureOr<http.Response> Function()? probe,
  String token = 'synthetic-session',
  String url = fixtureUrl,
  ConnectivityResult network = ConnectivityResult.wifi,
}) {
  final backend = ProbeBackend(results: [network]);
  return http.runWithClient(
    () async {
      final original = ConnectivityPlatform.instance;
      final platform = debugDefaultTargetPlatformOverride;
      ConnectivityPlatform.instance = backend;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final container = ProviderContainer(
        overrides: [userProvider.overrideWith(() => _Session(token)), serverUrlProvider.overrideWith((ref) => url)],
      );
      final client = Provider((ref) {
        final api = JellyfinOpenApi.create(
          interceptors: JellyRequest.forSession(ref),
          httpClient: MockClient((request) async {
            expect(request.url.path, endsWith('/UserViews'));
            expect(request.headers['authorization'], contains('Token="$token"'));
            return serve == null ? _views() : await serve();
          }),
        );
        ref.onDispose(api.client.dispose);
        return api;
      });
      try {
        container.read(connectivityStatusProvider);
        await pumpEvents();
        await check(container, backend, container.read(client));
      } finally {
        container.dispose();
        await backend.events.close();
        ConnectivityPlatform.instance = original;
        debugDefaultTargetPlatformOverride = platform;
      }
    },
    () => MockClient((request) async {
      expect(request.url.path, endsWith('/System/Info/Public'));
      return probe == null ? http.Response('', 503) : await probe();
    }),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (transport, expected) in [
    (ConnectivityResult.wifi, ConnectionState.wifi),
    (ConnectivityResult.mobile, ConnectionState.mobile),
    (ConnectivityResult.vpn, ConnectionState.vpn),
    (ConnectivityResult.ethernet, ConnectionState.ethernet),
  ]) {
    test('a signed library response recovers $transport without a second public probe', () async {
      var calls = 0;
      await _exercise(
        (container, backend, api) async {
          await waitForProbe(container);
          expect(container.read(offlineStateProvider), isTrue);
          final result = await api.userViewsGet();
          expect(result.body?.totalRecordCount, 0);
          expect(container.read(offlineStateProvider), isFalse);
          expect(container.read(connectivityStatusProvider), expected);
          await api.userViewsGet();
          await pumpEvents();
          expect(calls, 1);
        },
        network: transport,
        probe: () {
          calls++;
          return http.Response('', 503);
        },
      );
    });
  }

  test('duplicate Wi-Fi checks share an in-flight public probe', () async {
    var calls = 0;
    final reply = Completer<http.Response>();
    await _exercise(
      (container, backend, api) async {
        final notifier = container.read(connectivityStatusProvider.notifier);
        try {
          backend.events.add([ConnectivityResult.wifi]);
          await pumpEvents();
          for (var i = 0; i < 4; i++) {
            await notifier.checkConnectivity(immediate: true);
          }
          expect(calls, 1);
        } finally {
          reply.complete(healthy());
          await waitForProbe(container);
        }
        expect(container.read(connectivityStatusProvider), ConnectionState.wifi);
      },
      probe: () {
        calls++;
        return reply.future;
      },
    );
  });

  test('an immediate retry promotes a debounced check for a new transport', () async {
    var calls = 0;
    await _exercise(
      (container, backend, api) async {
        await waitForProbe(container);
        backend.results = [ConnectivityResult.mobile];
        backend.events.add([ConnectivityResult.mobile]);
        await pumpEvents();
        final notifier = container.read(connectivityStatusProvider.notifier);
        await notifier.checkConnectivity(immediate: true);
        await pumpEvents();
        expect(calls, 2);
        await waitForProbe(container);
        expect(container.read(connectivityStatusProvider), ConnectionState.mobile);
      },
      probe: () {
        calls++;
        return healthy();
      },
    );
  });

  test('a duplicate start event reuses fresh success but an explicit retry still runs', () async {
    var calls = 0;
    await _exercise((container, backend, api) async {
      await waitForProbe(container);
      backend.events.add([ConnectivityResult.wifi]);
      await waitForProbe(container);
      expect(calls, 1);
      await container.read(connectivityStatusProvider.notifier).checkConnectivity(immediate: true);
      await waitForProbe(container);
      expect(calls, 2);
      expect(container.read(offlineStateProvider), isTrue);
    }, probe: () => ++calls == 1 ? healthy() : http.Response('', 503));
  });

  test('a new disconnect and reconnect bypass recent success', () async {
    var calls = 0;
    await _exercise(
      (container, backend, api) async {
        await waitForProbe(container);
        backend.events.add([ConnectivityResult.none]);
        await pumpEvents();
        expect(container.read(offlineStateProvider), isTrue);
        backend.events.add([ConnectivityResult.wifi]);
        await waitForProbe(container);
        expect(calls, 2);
        expect(container.read(offlineStateProvider), isFalse);
      },
      probe: () {
        calls++;
        return healthy();
      },
    );
  });

  for (final reason in [
    'no token',
    'different server',
    'HTTP error',
    'redirect',
    'no content',
    'invalid library',
    'wrong type',
  ]) {
    test('$reason does not restore library connectivity', () async {
      await _exercise(
        (container, backend, api) async {
          await waitForProbe(container);
          await api.userViewsGet();
          expect(container.read(offlineStateProvider), isTrue);
        },
        token: reason == 'no token' ? '' : 'synthetic-session',
        url: reason == 'different server' ? 'https://second.example.invalid' : fixtureUrl,
        serve: () => switch (reason) {
          'HTTP error' => http.Response('Unauthorized', 401),
          'redirect' => http.Response('', 302),
          'no content' => http.Response('', 204),
          'invalid library' => http.Response('{}', 200, headers: {'content-type': 'application/json'}),
          'wrong type' => http.Response(
            '{"Items":[],"TotalRecordCount":0}',
            200,
            headers: {'content-type': 'application/jsonp'},
          ),
          _ => _views(),
        },
      );
    });
  }

  for (final reason in ['disconnect', 'switch account', 'sign out', 'switch network']) {
    test('a late library response after $reason cannot revive the old session', () async {
      final pending = Completer<http.Response>();
      final entered = Completer<void>();
      await _exercise(
        (container, backend, api) async {
          await waitForProbe(container);
          final request = api.userViewsGet();
          await entered.future.timeout(const Duration(seconds: 3));
          final user = container.read(userProvider.notifier) as _Session;
          switch (reason) {
            case 'disconnect':
              backend.events.add([ConnectivityResult.none]);
            case 'switch account':
              user.switchAccount();
            case 'sign out':
              user.signOut();
            case 'switch network':
              backend.results = [ConnectivityResult.mobile];
              await container.read(connectivityStatusProvider.notifier).checkConnectivity(immediate: true);
          }
          await waitForProbe(container);
          pending.complete(_views());
          if (reason == 'switch account' || reason == 'sign out') {
            await expectLater(request, throwsStateError);
          } else {
            await request;
          }
          await pumpEvents();
          expect(container.read(connectivityStatusProvider), ConnectionState.offline);
        },
        serve: () {
          entered.complete();
          return pending.future;
        },
      );
    });
  }
}
