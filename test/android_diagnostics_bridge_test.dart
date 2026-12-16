import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/diagnostics_provider.dart';
import 'package:jms/providers/android_diagnostics_bridge.dart';
import 'package:jms/util/diagnostic_event.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sample = <String, Object>{
    'generation': 3,
    'issue': 'droppedFrames',
    'method': 'direct',
    'decoder': 'hardware',
    'subtitle': 'ass',
    'action': 'subtitle',
    'bufferMs': 8300,
    'droppedFrames': 13,
  };

  test(
    'Android maps the fixed playback vocabulary without native metadata',
    () {
      final event = androidPlaybackEvent(sample, 3)!;
      expect(event.category, 'dropped_frames');
      expect(event.page, DiagnosticPage.player);
      expect(event.action, DiagnosticAction.subtitle);
      expect(event.metrics, {
        'method': 'direct',
        'decoder': 'hardware',
        'subtitle': 'ass',
        'bufferMs': 8300,
        'droppedFrames': 13,
      });
      final buffering = {
        ...sample,
        'issue': 'buffering',
        'method': 'transcode',
        'subtitle': 'off',
      }..remove('droppedFrames');
      expect(androidPlaybackEvent(buffering, 3)!.category, 'buffering');
      expect(
        androidPlaybackEvent({
          ...buffering,
          'issue': 'playbackError',
          'subtitle': 'srt',
        }, 3)!.category,
        'playback_error',
      );
    },
  );

  test('Android rejects stale, malformed, unexpected or out-of-range data', () {
    for (final invalid in <Object?>[
      null,
      'private',
      {...sample, 'generation': 2},
      {...sample, 'generation': 3.0},
      {...sample, 'title': 'private'},
      {...sample, 'method': 'file:///private'},
      {...sample, 'decoder': 'private'},
      {...sample, 'issue': 'private'},
      {...sample, 'action': 'login'},
      {...sample, 'subtitle': 'private'},
      {...sample, 'bufferMs': -1},
      {...sample, 'bufferMs': 600001},
      {...sample, 'droppedFrames': 0},
      {...sample, 'droppedFrames': 100001},
      {...sample, 'issue': 'buffering'},
      {...sample}..remove('droppedFrames'),
    ]) {
      expect(androidPlaybackEvent(invalid, 3), isNull);
    }
  });

  test(
    'Android channel follows extended consent and discards stale account events',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel(
        'com.jim608.jms/android_playback_diagnostics',
      );
      const endpoint = 'https://receiver.example.org/api/jms/diagnostics/v1';
      final calls = <MethodCall>[];
      final reports = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      final settings = DiagnosticsSettings(
        preferences: await SharedPreferences.getInstance(),
        version: '0.12.1-jms.77',
        platform: 'android',
        device: DiagnosticDevice.tv,
        buildId: 'JMS-0.12.1-jms.77-123456abcdef',
        clientFactory: () => MockClient((request) async {
          expect(request.url.toString(), endpoint);
          reports.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response('', 202);
        }),
      );
      final container = ProviderContainer(
        overrides: [diagnosticsProvider.overrideWith((ref) => settings)],
      );
      addTearDown(container.dispose);
      container.listen(androidDiagnosticsBridgeProvider, (_, _) {});
      Future<void> frame(int epoch, {bool buffering = false}) async {
        final payload = {...sample, 'generation': epoch};
        if (buffering) {
          payload['issue'] = 'buffering';
          payload.remove('droppedFrames');
        }
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeSuccessEnvelope(payload),
          (_) {},
        );
        await Future<void>.delayed(Duration.zero);
      }

      await settings.activateServer('test-a', endpoint);
      await settings.setEnabled(true);
      await container.pump();
      expect(calls, isEmpty);
      expect(await settings.setEnabled(true, extended: true), isTrue);
      await container.pump();
      final previous = settings.generation;
      expect(calls.single.method, 'listen');
      expect(calls.single.arguments, previous);
      await frame(previous);
      expect(reports.single['device'], 'tv');
      expect(reports.single['schemaVersion'], 2);
      expect(reports.single['category'], 'dropped_frames');
      expect(reports.single.containsKey('generation'), isFalse);
      await settings.activateServer('test-b', endpoint);
      await container.pump();
      expect(calls.last.method, 'cancel');
      expect(settings.extendedEnabled, isFalse);
      await settings.setEnabled(true, extended: true);
      await container.pump();
      expect(calls.last.method, 'listen');
      // The receiver's cooldown survives the account change. Use a fresh
      // category to prove that a stale generation cannot consume its slot.
      await frame(settings.generation);
      expect(reports, hasLength(1));
      await frame(previous, buffering: true);
      expect(reports, hasLength(1));
      await frame(settings.generation, buffering: true);
      expect(reports, hasLength(2));
      expect(reports.last['category'], 'buffering');
      await settings.setEnabled(false);
      await container.pump();
      expect(calls.last.method, 'cancel');
    },
  );
}
