import 'dart:async';

import 'package:jms/services/playback_health.dart';

enum ReplayPass { baseline, withoutAmbient, withoutSubtitles }

typedef ReplayMeasurement = ({ReplayPass pass, int? drops, Duration buffering});
typedef ReplayStatus = ({Duration position, bool buffering, bool playing});

int? replayDrops(FrameCounters? before, FrameCounters? after) {
  if (before == null || after == null || before.decoder != after.decoder) {
    return null;
  }
  int? delta(int? a, int? b) {
    if (a == null && b == null) return 0;
    if (a == null || b == null || a < 0 || b < a) return null;
    return b - a;
  }

  if (before.decoderDrops == null && before.outputDrops == null) return null;
  final decode = delta(before.decoderDrops, after.decoderDrops);
  final output = delta(before.outputDrops, after.outputDrops);
  return decode == null || output == null ? null : decode + output;
}

/// Replay the same media interval, excluding seek and track setup from timing.
/// Returns no partial result when cancelled, interrupted or unable to seek.
/// The caller owns transient visibility changes and restores them in finally.
Future<List<ReplayMeasurement>> comparePlayback({
  required bool ambient,
  required bool subtitles,
  required ReplayStatus Function() status,
  required Future<FrameCounters?> Function() counters,
  required Future<void> Function(Duration position) seek,
  required Future<void> Function(ReplayPass) prepare,
  required bool Function() current,
  required bool Function() cancelled,
  Future<void> Function(Duration) wait = Future.delayed,
  Duration Function()? clock,
}) async {
  final origin = status().position;
  const length = Duration(seconds: 6);
  const tolerance = Duration(milliseconds: 650);
  final start = origin - length;
  if (start.isNegative || !status().playing || (!ambient && !subtitles)) {
    return [];
  }
  final watch = Stopwatch()..start();
  Duration now() => clock?.call() ?? watch.elapsed;
  bool interrupted() =>
      !current() || cancelled() || (!status().playing && !status().buffering);
  final measurements = <ReplayMeasurement>[];
  var moved = false;
  try {
    for (final pass in [
      ReplayPass.baseline,
      if (ambient) ReplayPass.withoutAmbient,
      if (subtitles) ReplayPass.withoutSubtitles,
    ]) {
      if (interrupted()) return [];
      await prepare(pass);
      if (interrupted()) return [];
      moved = true;
      await seek(start);
      final requested = now();
      while ((status().position - start).abs() > tolerance ||
          status().buffering) {
        if (interrupted() || now() - requested > const Duration(seconds: 6)) {
          return [];
        }
        await wait(const Duration(milliseconds: 80));
      }
      if (interrupted()) return [];
      final before = await counters();
      if ((status().position - start).abs() > tolerance) return [];
      final began = now();
      var last = began;
      var buffering = Duration.zero;
      while (status().position < origin) {
        if (interrupted() || now() - began > const Duration(seconds: 25)) {
          return [];
        }
        final stalled = status().buffering;
        await wait(const Duration(milliseconds: 150));
        final tick = now();
        if (stalled) buffering += tick - last;
        last = tick;
      }
      if (interrupted() || status().position - origin > tolerance) return [];
      final after = await counters();
      if (interrupted()) return [];
      measurements.add((
        pass: pass,
        drops: replayDrops(before, after),
        buffering: buffering,
      ));
    }
    return measurements;
  } finally {
    // Never fight a seek, track change, sync session or replacement item.
    if (moved && current() && (status().position - origin).abs() > tolerance) {
      await seek(origin);
    }
  }
}
