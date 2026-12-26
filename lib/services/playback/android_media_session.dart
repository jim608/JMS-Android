import 'package:audio_service/audio_service.dart';

import 'package:jms/wrappers/players/player_states.dart';

/// Android's media session extrapolates the playhead from the timestamp and
/// speed. Leave the renderer event stream intact; only coalesce system updates.
class AndroidMediaSessionClock {
  bool _pending = true;

  /// The next event after a seek or item change must publish a fresh position,
  /// even if the jump was shorter than the usual drift tolerance.
  void resync() => _pending = true;

  bool shouldPublish(
    PlaybackState previous,
    PlayerState next, {
    required bool foreground,
    required bool completedEdge,
    required DateTime now,
  }) {
    final force = _pending;
    _pending = false;
    if (force ||
        completedEdge ||
        previous.playing != foreground ||
        previous.speed != speed(next.rate) ||
        previous.processingState != (next.buffering ? AudioProcessingState.buffering : AudioProcessingState.ready)) {
      return true;
    }

    final bufferDelta = (next.buffer - previous.bufferedPosition).abs();
    if (!foreground || next.buffering) {
      return previous.updatePosition != next.position || bufferDelta >= const Duration(seconds: 1);
    }

    final elapsed = now.difference(previous.updateTime);
    if (elapsed.isNegative || elapsed >= const Duration(seconds: 5)) return true;
    final projected = previous.updatePosition + elapsed * previous.speed;
    return next.position < previous.updatePosition ||
        (projected - next.position).abs() >= const Duration(seconds: 1) ||
        bufferDelta >= const Duration(seconds: 5);
  }

  static double speed(double rate) => rate.isFinite && rate > 0 ? rate : 1;
}
