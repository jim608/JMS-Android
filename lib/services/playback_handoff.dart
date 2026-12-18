import 'dart:async';

import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/services/remote_control/remote_receiver.dart';

/// Check the occurrence as well as the item. Replaying an episode can give
/// two unrelated sessions with exactly the same server item and source.
class PlaybackHandoff {
  static Duration position(int ticks) => Duration(microseconds: ticks ~/ 10);
  static bool near(int? ticks, int start) =>
      ticks != null &&
      start >= 0 &&
      ticks >= 0 &&
      (ticks - start).abs() <= 100000000;

  /// A second receiver report with a later playback clock rules out an
  /// unpaused preload or a renderer that never got past its initial buffer.
  static bool advanced(RemoteTarget first, RemoteTarget next) {
    final before = first.positionTicks, after = next.positionTicks;
    final check = first.lastPlaybackCheckIn, latest = next.lastPlaybackCheckIn;
    return first.samePlayback(next) &&
        next.canControl &&
        next.paused == false &&
        before != null &&
        after != null &&
        after > before &&
        near(after, before) &&
        check != null &&
        latest != null &&
        latest.isAfter(check);
  }

  static Future<bool> finishPush(
    RemotePlaybackPort port,
    RemotePlaybackSnapshot start,
    RemoteTarget remote,
  ) async {
    final now = port.snapshot;
    if (port.blockedBySyncPlay ||
        now == null ||
        now.binding != start.binding ||
        remote.paused != false ||
        !remote.canControl ||
        remote.binding?.itemId != start.binding.itemId ||
        !near(remote.positionTicks, start.positionTicks) ||
        !near(now.positionTicks, remote.positionTicks!)) {
      return false;
    }
    if (now.paused) return true;
    await port.pause(start.binding);
    for (var i = 0; i < 20; i++) {
      final latest = port.snapshot;
      if (latest == null ||
          latest.binding != start.binding ||
          port.blockedBySyncPlay) {
        return false;
      }
      if (latest.paused) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  static Future<bool> pull({
    required RemoteTarget origin,
    required RemoteTarget? Function() selected,
    required RemotePlaybackPort local,
    required bool Function() available,
    required bool Function() canStartLocal,
    required Future<void> Function(
      String,
      Duration,
      bool Function(),
      bool Function(),
    )
    open,
    required Future<void> Function() refresh,
    required Future<void> Function() pause,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final watch = Stopwatch()..start();
    bool valid() =>
        watch.elapsed < timeout &&
        available() &&
        !local.blockedBySyncPlay &&
        selected()?.samePlayback(origin) == true;
    if (!origin.canControl || !valid()) return false;
    final previous = local.snapshot;
    bool replaceable() {
      if (!valid() || !canStartLocal()) return false;
      final current = local.snapshot;
      if (previous == null) return current == null;
      return previous.binding.itemId == origin.binding!.itemId &&
          previous.paused &&
          previous.canSeek &&
          current?.binding == previous.binding &&
          current!.paused;
    }

    if (!replaceable()) return false;
    try {
      await refresh().timeout(timeout);
    } on TimeoutException {
      return false;
    }
    if (!replaceable()) return false;
    final start = selected()!.positionTicks;
    if (start == null || start < 0) return false;
    final id = origin.binding!.itemId;
    Duration remaining() => timeout - watch.elapsed;
    RemotePlaybackBinding? started = previous?.binding;
    bool done = false;
    try {
      if (previous == null) {
        await open(
          id,
          position(start),
          valid,
          replaceable,
        ).timeout(remaining());
      } else {
        await local
            .seek(position(start), previous.binding)
            .timeout(remaining());
        if (!replaceable()) return false;
        await local.play(previous.binding).timeout(remaining());
      }
      int? first;
      while (valid()) {
        final snapshot = local.snapshot;
        if (snapshot != null) {
          started ??= snapshot.binding;
          if (started != snapshot.binding || snapshot.binding.itemId != id) {
            return false;
          }
          if (!snapshot.paused && near(snapshot.positionTicks, start)) {
            first ??= snapshot.positionTicks;
            // Loading a media item may publish "playing" before the renderer
            // has delivered any frames. Wait for actual forward progress.
            if (snapshot.positionTicks > first) {
              await refresh().timeout(remaining());
              if (!valid()) return false;
              final live = local.snapshot;
              final source = selected()!;
              if (live == null ||
                  live.paused ||
                  live.binding != started ||
                  !near(source.positionTicks, live.positionTicks)) {
                return false;
              }
              if (source.paused == null) return false;
              // The controller waits for the receiver's confirmed pause. Guard
              // the result again in case the account or occurrence changed.
              if (source.paused != true) await pause().timeout(remaining());
              done =
                  valid() &&
                  selected()?.paused == true &&
                  local.snapshot?.binding == started &&
                  local.snapshot?.paused == false;
              return done;
            }
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      return false;
    } on TimeoutException {
      return false;
    } finally {
      // Only roll back the occurrence we actually observed taking over.
      // Leave changed sessions, user seeks and unrelated media untouched.
      final active = local.snapshot;
      if (!done &&
          started != null &&
          active != null &&
          active.binding == started &&
          active.binding.itemId == id &&
          !active.paused &&
          near(active.positionTicks, start) &&
          !local.blockedBySyncPlay &&
          available() &&
          selected()?.samePlayback(origin) == true &&
          selected()?.paused == false) {
        try {
          await local.pause(started).timeout(const Duration(seconds: 2));
        } catch (_) {
          // Keep the handoff unconfirmed. Never send an unbound pause.
        }
      }
    }
  }
}
