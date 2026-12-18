import 'package:flutter_test/flutter_test.dart';

import 'package:jms/services/playback_handoff.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/services/remote_control/remote_receiver.dart';

RemotePlaybackBinding binding(String run) => RemotePlaybackBinding(
  itemId: 'episode',
  mediaSourceId: 'file',
  playbackId: 'jms-remote-$run',
);
RemotePlaybackSnapshot local([String run = 'local', int ticks = 450000000]) =>
    RemotePlaybackSnapshot(
      binding: binding(run),
      positionTicks: ticks,
      durationTicks: 600000000,
      paused: false,
      canSeek: true,
    );
RemoteTarget remote({
  String run = 'remote',
  bool paused = false,
  int ticks = 450000000,
}) => RemoteTarget(
  id: 'session',
  deviceId: 'tv',
  name: 'TV',
  userId: 'user',
  binding: binding(run),
  paused: paused,
  positionTicks: ticks,
  lastPlaybackCheckIn: DateTime.fromMillisecondsSinceEpoch(ticks),
);

class _Port extends Fake implements RemotePlaybackPort {
  @override
  bool blockedBySyncPlay = false;
  @override
  RemotePlaybackSnapshot? snapshot;
  int pauses = 0;
  @override
  Future<void> seek(Duration position, RemotePlaybackBinding binding) async {
    snapshot = RemotePlaybackSnapshot(
      binding: binding,
      positionTicks: position.inMicroseconds * 10,
      durationTicks: 600000000,
      paused: true,
      canSeek: true,
    );
  }

  @override
  Future<void> play(RemotePlaybackBinding binding) async {
    final ticks = snapshot!.positionTicks;
    snapshot = local('local', ticks);
    Future<void>.delayed(const Duration(milliseconds: 10), () {
      snapshot = local('local', ticks + 2500000);
    });
  }

  @override
  Future<void> pause(RemotePlaybackBinding binding) async {
    expect(binding, snapshot?.binding);
    pauses++;
    snapshot = RemotePlaybackSnapshot(
      binding: binding,
      positionTicks: snapshot!.positionTicks,
      durationTicks: 600000000,
      paused: true,
      canSeek: true,
    );
  }
}

void main() {
  test('hung receiver refresh times out without starting or pausing either device', () async {
    final port = _Port();
    final ok = await PlaybackHandoff.pull(
      origin: remote(),
      selected: () => remote(),
      local: port,
      available: () => true,
      canStartLocal: () => true,
      open: (_, _, _, _) async => fail('must not open'),
      refresh: () => Future<void>.delayed(const Duration(milliseconds: 100)),
      pause: () async => fail('must not pause'),
      timeout: const Duration(milliseconds: 10),
    );
    expect(ok, isFalse);
    expect(port.pauses, 0);
  });

  test(
    'a second fresh progress report must advance the same playing occurrence',
    () {
      final first = remote();
      expect(PlaybackHandoff.advanced(first, remote()), isFalse);
      expect(
        PlaybackHandoff.advanced(
          first,
          remote(run: 'replacement', ticks: 470000000),
        ),
        isFalse,
      );
      expect(
        PlaybackHandoff.advanced(first, remote(paused: true, ticks: 470000000)),
        isFalse,
      );
      expect(PlaybackHandoff.advanced(first, remote(ticks: 470000000)), isTrue);
    },
  );
  test(
    'push never pauses another occurrence, a mismatched position or a SyncPlay member',
    () async {
      final port = _Port()..snapshot = local('new');
      final start = local();
      expect(await PlaybackHandoff.finishPush(port, start, remote()), isFalse);
      port.snapshot = start;
      expect(
        await PlaybackHandoff.finishPush(port, start, remote(paused: true)),
        isFalse,
      );
      expect(
        await PlaybackHandoff.finishPush(port, start, remote(ticks: 0)),
        isFalse,
      );
      port.blockedBySyncPlay = true;
      expect(await PlaybackHandoff.finishPush(port, start, remote()), isFalse);
      expect(port.pauses, 0);
      port.blockedBySyncPlay = false;
      expect(await PlaybackHandoff.finishPush(port, start, remote()), isTrue);
      expect(port.pauses, 1);
    },
  );
  test(
    'pull waits for real playback and uses the refreshed position',
    () async {
      final port = _Port();
      var pauses = 0, refreshes = 0;
      RemoteTarget current = remote(ticks: 10000000);
      final ok = await PlaybackHandoff.pull(
        origin: current,
        selected: () => current,
        local: port,
        available: () => true,
        canStartLocal: () => true,
        refresh: () async {
          refreshes++;
          current = remote();
        },
        open: (id, pos, valid, replace) async {
          expect(replace(), isTrue);
          expect(id, 'episode');
          expect(pos, const Duration(seconds: 45));
          port.snapshot = local();
          Future<void>.delayed(const Duration(milliseconds: 10), () {
            expect(pauses, 0);
            port.snapshot = local('local', 452500000);
          });
        },
        pause: () async {
          pauses++;
          current = remote(paused: true);
        },
      );
      expect(ok, isTrue);
      expect(pauses, 1);
      expect(refreshes, 2);
    },
  );
  test(
    'an audio session that starts during initial refresh cannot be replaced',
    () async {
      var free = true;
      expect(
        await PlaybackHandoff.pull(
          origin: remote(),
          selected: () => remote(),
          local: _Port(),
          available: () => true,
          canStartLocal: () => free,
          refresh: () async {
            free = false;
          },
          open: (_, _, _, _) async {
            fail('occupied');
          },
          pause: () async {
            fail('occupied');
          },
        ),
        isFalse,
      );
    },
  );
  test(
    'pull resumes the parked local item after a push and never replaces it',
    () async {
      final port = _Port()..snapshot = local('local', 100000000);
      await port.pause(port.snapshot!.binding);
      var paused = false;
      final ok = await PlaybackHandoff.pull(
        origin: remote(),
        selected: () => remote(paused: paused),
        local: port,
        available: () => true,
        canStartLocal: () => true,
        refresh: () async {},
        open: (_, _, _, _) async {
          fail('should resume');
        },
        pause: () async {
          paused = true;
        },
      );
      expect(ok, isTrue);
      expect(paused, isTrue);
      expect(port.snapshot!.positionTicks, 452500000);
    },
  );
  test(
    'stale session and a stalled renderer leave the source untouched',
    () async {
      final port = _Port();
      for (final stale in [true, false]) {
        port.snapshot = null;
        var current = remote();
        final ok = await PlaybackHandoff.pull(
          origin: current,
          selected: () => current,
          local: port,
          available: () => true,
          canStartLocal: () => true,
          refresh: () async {},
          timeout: const Duration(milliseconds: 100),
          open: (id, pos, valid, replace) async {
            port.snapshot = local();
            if (stale) current = remote(run: 'replacement');
          },
          pause: () async {
            fail('must not pause');
          },
        );
        expect(ok, isFalse);
      }
    },
  );

  for (final change in ['ignored', 'replaced', 'room']) {
    test(
      'pull handles a pause that is $change without muting another occurrence',
      () async {
        final port = _Port();
        final result = await PlaybackHandoff.pull(
          origin: remote(),
          selected: () => remote(),
          available: () => true,
          canStartLocal: () => true,
          local: port,
          refresh: () async {},
          open: (_, _, _, _) async {
            port.snapshot = local();
            Future<void>.delayed(const Duration(milliseconds: 10), () {
              port.snapshot = local('local', 452500000);
            });
          },
          pause: () async {
            if (change == 'replaced') port.snapshot = local('new');
            if (change == 'room') port.blockedBySyncPlay = true;
          },
        );
        expect(result, isFalse);
        expect(port.pauses, change == 'ignored' ? 1 : 0);
      },
    );
  }
}
