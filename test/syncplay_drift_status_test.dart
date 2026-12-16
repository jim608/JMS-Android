import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/screens/video_player/components/syncplay_dialog.dart';
import 'package:jms/screens/video_player/components/syncplay_drift_status.dart';
import 'package:jms/services/syncplay/syncplay_controller.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:material_ui/material_ui.dart';

import 'syncplay_controller_test.dart' as fixture;

const _sample = Duration(seconds: 3);

Future<(fixture.World, fixture.Player, SyncPlayController)> _playing() async {
  final world = fixture.World();
  final api = fixture.Server(world).client('local');
  final player = fixture.Player(world);
  final controller = fixture.makeController(world, api, player);
  addTearDown(() async {
    await controller.dispose();
    await api.events.close();
  });
  await controller.createRoom('001234');
  await controller.setQueue([
    fixture.id(71),
  ], position: const Duration(seconds: 30));
  await fixture.settle();
  await controller.requestUnpause();
  await world.advance(const Duration(milliseconds: 500));
  expect(player.isPlaying, isTrue);
  return (world, player, controller);
}

void main() {
  test(
    'a corrected sample stays historical until the next live measurement',
    () async {
      final (world, player, controller) = await _playing();
      player.position -= const Duration(milliseconds: 750);
      await world.advance(_sample);
      final correction = controller.state.diagnostics;
      expect(correction.playbackDrift, const Duration(milliseconds: 750));
      expect(correction.driftBeforeCorrection, isTrue);
      expect(correction.correctionCount, 1);
      await world.advance(_sample);
      final updated = controller.state.diagnostics;
      expect(updated.playbackDrift, Duration.zero);
      expect(updated.driftBeforeCorrection, isFalse);
      expect(updated.correctionCount, 1);
      player.position += const Duration(milliseconds: 400);
      await world.advance(_sample);
      expect(
        controller.state.diagnostics.playbackDrift,
        const Duration(milliseconds: -400),
      );
      expect(controller.state.diagnostics.driftBeforeCorrection, isFalse);
      expect(controller.state.diagnostics.correctionCount, 1);
    },
  );

  test(
    'a frozen media clock does not trigger repeated seeks, fresh movement recovers',
    () async {
      final (world, player, controller) = await _playing();
      await world.advance(_sample);
      final frozen = player.position;
      final count = player.actions.length;
      for (var i = 0; i < 3; i++) {
        player.position = frozen - _sample;
        await world.advance(_sample);
        expect(controller.state.diagnostics.playbackDrift, isNull);
        expect(player.actions.length, count);
      }
      await world.advance(_sample);
      expect(controller.state.diagnostics.correctionCount, 1);
      expect(controller.state.diagnostics.lastCorrection, _sample * 3);
    },
  );

  test(
    'a noisy server clock cannot turn borderline drift into a seek',
    () async {
      final (world, player, controller) = await _playing();
      controller.clock.reset();
      final sent = world.now.subtract(const Duration(milliseconds: 800));
      final halfway = world.now.subtract(const Duration(milliseconds: 400));
      expect(
        controller.clock.recordSample(
          sentAt: sent,
          receivedAt: world.now,
          serverTime: SyncPlayServerTime(
            requestReceptionTime: halfway,
            responseTransmissionTime: halfway,
          ),
        ),
        isTrue,
      );
      player.position -= const Duration(milliseconds: 700);
      await world.advance(_sample);
      expect(
        controller.state.diagnostics.playbackDrift,
        const Duration(milliseconds: 700),
      );
      expect(controller.state.diagnostics.correctionCount, 0);
      await controller.synchronizeClock();
      await world.advance(_sample);
      expect(controller.state.diagnostics.correctionCount, 1);
    },
  );

  test(
    'pause, media reload and buffering cannot revive a previous sample',
    () async {
      final (world, player, controller) = await _playing();
      final snapshots = <SyncPlayControllerState>[];
      final sub = controller.states.listen(snapshots.add);
      addTearDown(sub.cancel);
      await world.advance(_sample);
      expect(snapshots.last.diagnostics.playbackDrift, Duration.zero);
      player.isPlaying = false;
      await world.advance(_sample);
      expect(snapshots.last.diagnostics.playbackDrift, isNull);
      player.isPlaying = true;
      expect(controller.state.diagnostics.playbackDrift, isNull);
      await world.advance(_sample);
      controller.notifyMediaReloaded();
      expect(snapshots.last.diagnostics.playbackDrift, isNull);
      await world.advance(_sample);
      await controller.reportBuffering(true);
      await controller.reportBuffering(false);
      expect(controller.state.diagnostics.playbackDrift, isNull);
    },
  );

  test(
    'the initial play intent alone cannot trigger a seek when the decoder is frozen',
    () async {
      final (world, player, controller) = await _playing();
      final count = player.actions.length;
      player.position -= _sample;
      await world.advance(_sample);
      expect(controller.state.diagnostics.playbackDrift, isNull);
      expect(player.actions.length, count);
    },
  );

  for (final fail in [false, true]) {
    test(
      'reloading media retires a delayed correction acknowledgement (failure $fail)',
      () async {
        final (world, player, controller) = await _playing();
        final held = Completer<void>();
        player.onApply = (_) => held.future;
        player.position -= const Duration(seconds: 1);
        await world.advance(_sample);
        expect(controller.isApplyingRemote, isTrue);
        controller.notifyMediaReloaded();
        if (fail) {
          held.completeError(StateError('retired player'));
        } else {
          held.complete();
        }
        await fixture.settle();
        expect(controller.isApplyingRemote, isFalse);
        expect(controller.state.failure, isNull);
        expect(controller.state.diagnostics.playbackDrift, isNull);
        expect(controller.state.diagnostics.correctionCount, 0);
      },
    );
  }

  testWidgets(
    'drift appears in the joined panel without opening technical diagnostics',
    (tester) async {
      final group = SyncPlayGroup(
        groupId: fixture.id(2),
        groupName: 'JMS-001234',
        lastUpdatedAt: DateTime.utc(2026),
        participants: const [],
      );
      final room = SyncPlayControllerState(
        status: SyncPlayStatus.joined,
        group: group,
        clockSynchronized: true,
        diagnostics: const SyncPlayDiagnostics(
          playbackDrift: Duration(milliseconds: -310),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SyncPlayRoomPanel(
              state: SyncPlayViewState(room: room),
              supported: true,
              canJoin: true,
              canCreate: true,
              createRoom: () async {},
              joinRoom: (_) async {},
              leaveRoom: () async {},
              reconnect: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('About 310 ms ahead of room'), findsOneWidget);
      expect(find.textContaining('Local playback drift'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'compact displays distinguish ahead, behind, unavailable and pre-correction values',
    (tester) async {
      final group = SyncPlayGroup(
        groupId: fixture.id(2),
        groupName: 'JMS-001234',
        lastUpdatedAt: DateTime.utc(2026),
        participants: const [],
      );
      Future<void> show(
        int? ms, {
        bool corrected = false,
        bool synced = true,
        bool zh = false,
      }) async {
        final room = SyncPlayControllerState(
          status: SyncPlayStatus.joined,
          group: group,
          clockSynchronized: synced,
          diagnostics: SyncPlayDiagnostics(
            playbackDrift: ms == null ? null : Duration(milliseconds: ms),
            driftBeforeCorrection: corrected,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(zh ? 'zh' : 'en'),
            supportedLocales: const [Locale('en'), Locale('zh')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
                child: SizedBox(
                  width: 195,
                  child: SyncPlayDriftStatus(room: room),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await show(250);
      expect(find.text('About 250 ms behind room'), findsOneWidget);
      await show(-140);
      expect(find.text('About 140 ms ahead of room'), findsOneWidget);
      await show(0);
      expect(find.text('In sync with room'), findsOneWidget);
      await show(640, zh: true, corrected: true);
      expect(find.text('校正前比房間慢約 640 毫秒，正在複測'), findsOneWidget);
      await show(-182, zh: true);
      expect(find.text('比房間快約 182 毫秒'), findsOneWidget);
      await show(null);
      expect(find.byKey(const ValueKey('syncplay-drift-status')), findsNothing);
      await show(700, synced: false);
      expect(find.byKey(const ValueKey('syncplay-drift-status')), findsNothing);
    },
  );
}
