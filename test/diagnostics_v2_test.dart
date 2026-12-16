import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/diagnostics_provider.dart';
import 'package:jms/util/app_diagnostics.dart';
import 'package:jms/util/diagnostic_event.dart';
import 'package:jms/util/diagnostic_navigation.dart';

class _InterruptedStore implements SharedPreferences {
  _InterruptedStore(this.store);
  final SharedPreferences store;
  bool failEnable = false;
  bool failRemoval = false;
  @override
  String? getString(String key) => store.getString(key);
  @override
  bool? getBool(String key) => store.getBool(key);
  @override
  bool containsKey(String key) => store.containsKey(key);
  @override
  Future<bool> setString(String key, String value) =>
      store.setString(key, value);
  @override
  Future<bool> setBool(String key, bool value) async {
    final ok = await store.setBool(key, value);
    return !(failEnable && value && key.endsWith('.consent')) && ok;
  }

  @override
  Future<bool> remove(String key) =>
      failRemoval ? Future.value(false) : store.remove(key);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sensitive {
  @override
  String toString() => throw StateError('Never inspect error contents');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const url = 'https://diagnostics.example.org/api/jms/diagnostics/v1';
  const version = '0.12.1-jms.76';
  const build = 'JMS-$version-123456abcdef';
  late SharedPreferences prefs;
  late List<Map<String, dynamic>> sent;
  late List<DiagnosticsSettings> instances;
  http.Client client() => MockClient((request) async {
    sent.add(jsonDecode(request.body) as Map<String, dynamic>);
    return http.Response('', 202);
  });
  Future<void> settle() => Future<void>.delayed(Duration.zero);
  DiagnosticsSettings settings({String platform = 'android'}) {
    final state = DiagnosticsSettings(
      preferences: prefs,
      version: version,
      buildId: build,
      platform: platform,
      device: DiagnosticDevice.phone,
      clientFactory: client,
      configuredEndpoint: platform == 'web' ? url : null,
    );
    instances.add(state);
    return state;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    sent = [];
    instances = [];
  });
  tearDown(() {
    for (final state in instances.reversed) {
      state.dispose();
    }
  });

  test('legacy consent never enables extended fields or probes', () async {
    final state = settings();
    await state.activateServer('a', url);
    expect(await state.setEnabled(true), isTrue);
    state.record(DiagnosticEvent.drift(1));
    await settle();
    expect(sent, isEmpty);
    expect(state.extendedEnabled, isFalse);
    expect(state.enabled, isTrue);
    final generation = state.generation;
    expect(await state.setEnabled(true, extended: true), isTrue);
    expect(state.generation, greaterThan(generation));
    state.record(DiagnosticEvent.drift(-730000));
    await settle();
    expect(sent.single['schemaVersion'], 2);
    expect(sent.single['metrics'], {'offsetMs': -600000});
    expect(sent.single['page'], 'syncplay');
    expect(sent.single['device'], 'phone');
    expect(sent.single['action'], 'correct');
    expect(await state.setEnabled(true), isTrue);
    state.record(DiagnosticEvent.reconnect(DiagnosticResult.attempt));
    await settle();
    expect(sent, hasLength(1));
    expect(state.enabled, isTrue);
    expect(state.extendedEnabled, isFalse);
  });

  test(
    'relaunch requires same account, receiver and extended consent',
    () async {
      for (final platform in ['android', 'web']) {
        // Platforms have independent device-local preferences. A manual URL
        // saved on Android must not shadow Web's provided receiver in this test.
        SharedPreferences.setMockInitialValues({});
        prefs = await SharedPreferences.getInstance();
        final state = settings(platform: platform);
        await state.activateServer('one', url);
        await state.setEnabled(true, extended: true);
        state.dispose();
        instances.remove(state);
        final next = settings(platform: platform);
        await next.activateServer('one', url);
        expect(next.extendedEnabled, isTrue);
        final change = next.activateServer('two', url);
        expect(next.extendedEnabled, isFalse);
        await change;
        expect(next.enabled, isFalse);
        await next.activateServer('one', url);
        expect(next.enabled, isFalse);
        await next.setEnabled(true, extended: true);
        await next.activateServer(
          'one',
          url.replaceFirst('diagnostics.', 'other.'),
        );
        expect(next.extendedEnabled, isFalse);
        expect(next.enabled, isFalse);
        await next.setEnabled(true, extended: true);
        await next.setEndpoint(url);
        expect(next.extendedEnabled, isFalse);
        await next.setEnabled(true);
        expect(next.extendedEnabled, isFalse);
        next.dispose();
        instances.remove(next);
      }
    },
  );

  test(
    'switching a provided URL does not retarget a manual receiver',
    () async {
      final state = settings();
      await state.activateServer('a', url);
      await state.setEndpoint(url);
      await state.setEnabled(true, extended: true);
      await state.activateServer(
        'a',
        url.replaceFirst('diagnostics.', 'other.'),
      );
      expect(state.endpoint.toString(), url);
      expect(state.extendedEnabled, isTrue);
      await state.setEndpoint('');
      expect(state.extendedEnabled, isFalse);
    },
  );

  test(
    'a failed grant or interrupted revocation cannot restore extended consent',
    () async {
      final store = _InterruptedStore(prefs);
      prefs = store;
      final state = settings();
      await state.activateServer('one', url);
      await state.setEnabled(true);
      store.failEnable = true;
      expect(await state.setEnabled(true, extended: true), isFalse);
      final second = settings();
      await second.activateServer('one', url);
      expect(second.enabled, isFalse);
      expect(second.extendedEnabled, isFalse);
      store.failEnable = false;
      await second.setEnabled(true, extended: true);
      expect(second.extendedEnabled, isTrue);
      store.failRemoval = true;
      expect(await second.setEnabled(false), isFalse);
      expect(second.enabled, isFalse);
      final third = settings();
      await third.activateServer('one', url);
      expect(third.extendedEnabled, isFalse);
      expect(third.enabled, isFalse);
    },
  );

  test(
    'recreating reporters does not reset receiver cooldown or session cap',
    () async {
      final state = settings();
      for (var index = 0; index < 23; index++) {
        await state.activateServer(
          'user-$index',
          index == 1
              ? url
              : url.replaceFirst(
                  'diagnostics.',
                  index == 0 ? 'diagnostics.' : 'host$index.',
                ),
        );
        await state.setEnabled(true, extended: true);
        state.record(DiagnosticEvent.drift(300));
        await settle();
        if (index == 1) expect(sent, hasLength(1));
      }
      expect(sent, hasLength(20));
    },
  );

  testWidgets('a root player returns to the nested detail context', (
    tester,
  ) async {
    final state = settings();
    await state.activateServer('a', url);
    await state.setEnabled(true, extended: true);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xff000000),
        navigatorKey: key,
        navigatorObservers: [DiagnosticNavigationObserver(state)],
        onGenerateRoute: (settings) => PageRouteBuilder<void>(
          settings: RouteSettings(
            name: settings.name == '/' ? 'HomeRoute' : settings.name,
          ),
          pageBuilder: (_, _, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    state.enterPage(DiagnosticPage.details, DiagnosticAction.navigate);
    unawaited(key.currentState!.pushNamed<void>('JmsPlayback'));
    await tester.pumpAndSettle();
    expect(state.activePage, DiagnosticPage.player);
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(state.activePage, DiagnosticPage.details);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    instances.remove(state);
  });

  testWidgets('a real route reports one transition without its arguments', (
    tester,
  ) async {
    final state = settings();
    await state.activateServer('a', url);
    await state.setEnabled(true, extended: true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xff000000),
        navigatorKey: key,
        navigatorObservers: [DiagnosticNavigationObserver(state)],
        onGenerateRoute: (settings) => PageRouteBuilder<void>(
          settings: settings,
          pageBuilder: (_, _, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      key.currentState!.pushNamed<void>(
        'DetailsRoute',
        arguments: 'private film',
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump();
    expect(state.pageRevision, greaterThanOrEqualTo(2));
    expect(sent, hasLength(1));
    expect(sent.single['category'], 'transition');
    expect(sent.single['page'], 'details');
    expect(sent.single['action'], 'navigate');
    expect(jsonEncode(sent), isNot(contains('private film')));
    unawaited(key.currentState!.pushNamed<void>('LibraryRoute'));
    await tester.pump();
    await state.activateServer('b', url);
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    instances.remove(state);
  });

  test(
    'fixed codes exclude raw errors, routes, arguments, and expired actions',
    () async {
      expect(classifyDiagnosticError(_Sensitive()), DiagnosticError.other);
      expect(
        classifyDiagnosticError(TimeoutException('secret')),
        DiagnosticError.timeout,
      );
      expect(
        classifyDiagnosticError(PlatformException(code: 'secret')),
        DiagnosticError.platform,
      );
      expect(
        classifyDiagnosticError(http.ClientException('secret')),
        DiagnosticError.network,
      );
      expect(
        classifyDiagnosticError(RangeError('secret')),
        DiagnosticError.range,
      );
      expect(
        diagnosticPageForRoute('/details?token=secret'),
        DiagnosticPage.other,
      );
      expect(diagnosticPageForRoute('JmsPlayback'), DiagnosticPage.player);
      var now = DateTime.utc(2026);
      final app =
          AppDiagnostics(
              endpoint: Uri.parse(url),
              platform: 'android',
              version: version,
              buildId: build,
              clientFactory: client,
              now: () => now,
            )
            ..device = DiagnosticDevice.tv
            ..enabled = true
            ..extended = true
            ..page = DiagnosticPage.details
            ..markAction(DiagnosticAction.seek);
      addTearDown(app.dispose);
      expect(
        await app.runtimeError(
          DiagnosticCategory.unhandledAsync,
          error: classifyDiagnosticError(const FormatException('secret')),
        ),
        isTrue,
      );
      expect(sent.single['errorCode'], 'format');
      expect(sent.single['page'], 'details');
      expect(sent.single['action'], 'seek');
      expect(jsonEncode(sent), isNot(contains('secret')));
      now = now.add(const Duration(seconds: 9));
      await app.runtimeError(DiagnosticCategory.flutterFramework);
      expect(sent.last['action'], 'none');
      expect(
        await app.runtimeError(DiagnosticCategory.unhandledAsync),
        isFalse,
      );
    },
  );

  test(
    'playback measurements are bounded and reconnect results survive rate limits',
    () async {
      final state = settings();
      await state.activateServer('a', url);
      await state.setEnabled(true, extended: true);
      state.record(
        DiagnosticEvent.playback(PlaybackIssue.droppedFrames, droppedFrames: 0),
      );
      await settle();
      expect(sent, isEmpty);
      state.record(
        DiagnosticEvent.playback(
          PlaybackIssue.droppedFrames,
          method: PlaybackMethod.direct,
          decoder: DiagnosticDecoder.hardware,
          subtitle: DiagnosticSubtitle.ass,
          bufferMs: 999999,
          droppedFrames: 9999999,
          action: DiagnosticAction.subtitle,
        ),
      );
      await settle();
      expect(sent.single['metrics'], {
        'method': 'direct',
        'decoder': 'hardware',
        'subtitle': 'ass',
        'bufferMs': 600000,
        'droppedFrames': 1000000,
      });
      for (final result in [
        ...DiagnosticResult.values,
        DiagnosticResult.success,
      ]) {
        state.record(DiagnosticEvent.reconnect(result));
        await settle();
      }
      expect(sent.skip(1).map((m) => m['metrics']['result']), [
        'attempt',
        'success',
        'failure',
      ]);
      await state.setEnabled(false);
      state.record(DiagnosticEvent.syncError());
      await settle();
      expect(sent, hasLength(4));
    },
  );

  test(
    'active cadence skips idle gaps, separates pages and respects pause',
    () async {
      final app =
          AppDiagnostics(
              endpoint: Uri.parse(url),
              platform: 'android',
              version: version,
              buildId: build,
              clientFactory: client,
            )
            ..enabled = true
            ..extended = true;
      final hooks = DiagnosticsHooks(app)..start();
      addTearDown(() {
        hooks.stop();
        app.dispose();
      });
      hooks.didChangeAppLifecycleState(AppLifecycleState.resumed);
      FrameTiming timing(int start, int cost) => FrameTiming(
        vsyncStart: start,
        buildStart: start,
        buildFinish: start + 1,
        rasterStart: start + 2,
        rasterFinish: start + cost,
        rasterFinishWallTime: start + cost,
      );
      hooks.changePage(DiagnosticPage.home);
      hooks.recordTimings([
        for (var i = 0; i < 60; i++)
          timing(i * 16667 + (i < 30 ? 0 : 8000000), 5000),
      ]);
      hooks.changePage(DiagnosticPage.library);
      await settle();
      expect(sent.single['metrics']['fps'], 60);
      expect(sent.single['metrics']['slowFrameCount'], 0);
      expect(sent.single['page'], 'home');
      expect(sent.single['category'], 'frame_sample');
      hooks.recordTimings([timing(1, 400000)]);
      hooks.changePage(DiagnosticPage.settings);
      await settle();
      expect(sent.last['category'], 'slow_frames');
      expect(sent.last['page'], 'library');
      expect(sent.last['metrics']['frameCount'], 1);
      hooks.didChangeAppLifecycleState(AppLifecycleState.paused);
      hooks.recordTimings(List.filled(600, timing(1, 500000)));
      await settle();
      expect(sent, hasLength(2));
    },
  );
}
