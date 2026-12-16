import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:jms/services/playback_health.dart';
import 'package:jms/services/syncplay/syncplay_health.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:jms/util/diagnostic_event.dart';
import 'package:jms/wrappers/players/player_states.dart';

import 'syncplay_controller_test.dart' as fixture;

class _Sink implements DiagnosticSink {
  @override
  bool extendedEnabled = true;
  @override
  int generation = 0;
  final events = <DiagnosticEvent>[];
  final marks = <DiagnosticAction>[];

  @override
  void record(DiagnosticEvent event) => events.add(event);
  @override
  void markAction(DiagnosticAction action) => marks.add(action);
}

void main() {
  late _Sink sink;
  late DiagnosticSession session;
  late Duration now;
  late bool current;
  late PlayerState player;

  setUp(() {
    sink = _Sink();
    session = DiagnosticSession.start(sink)!;
    now = Duration.zero;
    current = true;
    player = PlayerState(
      position: const Duration(seconds: 500),
      buffer: const Duration(milliseconds: 502100),
      playing: true,
      buffering: false,
    );
  });

  PlaybackHealth monitor([Future<FrameCounters?> Function()? read]) =>
      PlaybackHealth(
        session: session,
        method: PlaybackMethod.direct,
        isCurrent: () => current,
        subtitle: () => subtitleKind('ASS'),
        elapsed: () => now,
        counters: read,
      );

  FrameCounters counters(int decoder, int? output) => (
    decoderDrops: decoder,
    outputDrops: output,
    decoder: DiagnosticDecoder.hardware,
  );

  test('no consent, revoked consent and a replaced receiver never probe', () {
    expect(DiagnosticSession.start(null), isNull);
    sink.extendedEnabled = false;
    expect(DiagnosticSession.start(sink), isNull);
    final health = monitor(() async => fail('read with no consent'));
    health.observe(player);
    sink.generation++;
    sink.extendedEnabled = true;
    health.mark(DiagnosticAction.seek);
    health.observe(player);
    health.observe(player.update(buffering: true));
    expect(sink.events, isEmpty);
    expect(sink.marks, isEmpty);
  });

  test(
    'actual decoder, unknown platform and subtitle classifications are closed',
    () {
      expect(activeDecoder('vaapi-copy'), DiagnosticDecoder.hardware);
      expect(activeDecoder('no'), DiagnosticDecoder.software);
      expect(activeDecoder('auto'), DiagnosticDecoder.unknown);
      expect(activeDecoder('personal-name'), DiagnosticDecoder.unknown);
      expect(subtitleKind('subrip'), DiagnosticSubtitle.srt);
      expect(subtitleKind('SSA'), DiagnosticSubtitle.ass);
      expect(subtitleKind(''), DiagnosticSubtitle.unknown);
      expect(
        subtitleKind('https://example.invalid/private'),
        DiagnosticSubtitle.other,
      );
    },
  );

  test(
    'no startup or paused reports; only an active rebuffer reports ahead time',
    () {
      final health = monitor();
      health.observe(PlayerState());
      health.observe(PlayerState(buffering: false));
      health.observe(PlayerState());
      expect(sink.events, isEmpty);
      health.observe(player);
      health.mark(DiagnosticAction.subtitle);
      health.observe(player.update(buffering: true, playing: false));
      health.observe(player);
      final rebuffer = sink.events.single;
      expect(rebuffer.category, 'buffering');
      expect(rebuffer.action, DiagnosticAction.subtitle);
      expect(rebuffer.metrics, {
        'method': 'direct',
        'decoder': 'unknown',
        'subtitle': 'ass',
        'bufferMs': 2100,
      });
      now = const Duration(seconds: 13);
      health.observe(player.update(playing: true, buffering: false));
      health.observe(player.update(buffering: true, buffer: Duration.zero));
      expect(sink.events.last.action, DiagnosticAction.play);
      expect(sink.events.last.metrics.containsKey('bufferMs'), isFalse);
    },
  );

  test(
    'bounded sample rate, counter resets and source deltas, no raw data',
    () async {
      final samples = [counters(99, null), counters(1, 5), counters(3, 6)];
      final health = monitor(() async => samples.removeAt(0));
      health.observe(player);
      await fixture.settle();
      for (int i = 0; i < 80; i++) {
        now += const Duration(milliseconds: 100);
        health.observe(player);
      }
      expect(samples, hasLength(2));
      for (int i = 0; i < 2; i++) {
        now += const Duration(seconds: 10);
        health.observe(player);
        player.update(buffer: const Duration(seconds: 506));
        await fixture.settle();
      }
      expect(sink.events.single.category, 'dropped_frames');
      expect(sink.events.single.metrics, {
        'decoder': 'hardware',
        'method': 'direct',
        'subtitle': 'ass',
        'bufferMs': 6000,
        'droppedFrames': 3,
      });
    },
  );

  test(
    'a pending counter read does not overlap or outlive playback or consent',
    () async {
      for (final revoked in [true, false]) {
        final pending = Completer<FrameCounters?>();
        var reads = 0;
        final health = monitor(
          () async => ++reads == 1 ? counters(0, 0) : pending.future,
        );
        health.observe(player);
        await fixture.settle();
        now += const Duration(seconds: 12);
        health.observe(player);
        now += const Duration(seconds: 11);
        health.observe(player);
        expect(reads, 2);
        if (revoked) {
          sink.generation++;
        } else {
          current = false;
        }
        pending.complete(counters(11, 7));
        await fixture.settle();
        expect(sink.events, isEmpty);
        session = DiagnosticSession.start(sink)!;
      }
    },
  );

  test('unsupported or throwing counters never fail playback', () async {
    final health = monitor(() async => throw StateError('sensitive'));
    health.observe(player);
    await fixture.settle();
    health.observe(player.update(buffering: true));
    expect(sink.events.single.metrics['decoder'], 'unknown');
    expect(sink.events.single.metrics.containsKey('droppedFrames'), isFalse);
  });

  test(
    'only a real completed room correction reports its measured offset once',
    () async {
      final health = SyncPlayHealth(session);
      final world = fixture.World();
      final server = fixture.Server(world);
      final api = server.client('synthetic-local');
      final peer = fixture.Player(world);
      final controller = fixture.makeController(world, api, peer);
      final sub = controller.states.listen(health.observe);
      addTearDown(() async {
        await sub.cancel();
        await controller.dispose();
        await api.events.close();
      });
      await controller.createRoom('001234');
      await controller.setQueue([
        fixture.id(71),
      ], position: const Duration(seconds: 120));
      await fixture.settle();
      await controller.requestUnpause();
      await world.advance(const Duration(milliseconds: 500));
      peer.position -= const Duration(milliseconds: 500);
      await world.advance(const Duration(seconds: 3));
      expect(sink.events, isEmpty);
      peer.position -= const Duration(seconds: 60);
      await world.advance(const Duration(seconds: 3));
      health.observe(controller.state);
      expect(sink.events.single.category, 'sync_drift');
      expect(sink.events.single.metrics, {'offsetMs': 60500});
    },
  );

  test(
    'recovery retries, membership confirmation, exhaustion, cancellation and duplicate failures',
    () {
      final health = SyncPlayHealth(session);
      void begin() =>
          health.recovery(active: true, exhausted: false, joined: false);
      begin();
      begin();
      health.recovery(active: false, exhausted: false, joined: true);
      begin();
      health.recovery(active: false, exhausted: true, joined: false);
      begin();
      health.recovery(active: false, exhausted: false, joined: false);
      expect(sink.events.map((e) => e.metrics['result']), [
        'attempt',
        'success',
        'attempt',
        'failure',
        'attempt',
      ]);
      const room = SyncPlayControllerState(
        failure: SyncPlayFailure(SyncPlayFailureCode.denied),
      );
      health.mark(DiagnosticAction.join);
      health.observe(room);
      health.observe(room);
      expect(sink.events.last.category, 'sync_error');
      expect(sink.events.last.action, DiagnosticAction.join);
      sink.generation++;
      health.error();
      begin();
      expect(sink.events, hasLength(6));
    },
  );
}
