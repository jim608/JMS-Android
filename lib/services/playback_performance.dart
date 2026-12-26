import 'package:jms/services/playback_health.dart';

/// Temporary adjustments for this item only. The user's ambient settings stay intact.
enum AmbientWork {
  normal,
  reduced,
  suspended;

  // Sample on presentation frames and blend between samples at the display rate.
  Duration get sampleInterval => this == reduced ? const Duration(milliseconds: 100) : const Duration(milliseconds: 67);

  double get captureDimension => this == reduced ? 96 : 192;
}

enum PlaybackHint { waiting, stable, buffering, network, transcode, decode, rendering }

/// Driven by cumulative renderer counters every three seconds. Pauses, seeks,
/// unavailable counters and renderer changes cannot count as smooth playback.
class PlaybackPressure {
  AmbientWork work = AmbientWork.normal;
  FrameCounters? _baseline;
  int _bad = 0;
  int _clear = 0;
  int? drops;
  bool decoderDropped = false;

  void interrupt() {
    _baseline = null;
    _bad = _clear = 0;
    drops = null;
    decoderDropped = false;
  }

  static int? _delta(int? old, int? next) => old != null && next != null && old >= 0 && next >= old ? next - old : null;

  void sample(FrameCounters? current) {
    final last = _baseline;
    final decoded = _delta(last?.decoderDrops, current?.decoderDrops);
    final output = _delta(last?.outputDrops, current?.outputDrops);
    // A counter appearing, disappearing or rolling back starts a fresh pair.
    if (current == null ||
        last == null ||
        current.decoder != last.decoder ||
        (decoded == null && (current.decoderDrops != null || last.decoderDrops != null)) ||
        (output == null && (current.outputDrops != null || last.outputDrops != null)) ||
        (decoded == null && output == null)) {
      interrupt();
      _baseline = current;
      return;
    }
    _baseline = current;
    drops = (decoded ?? 0) + (output ?? 0);
    decoderDropped = (decoded ?? 0) > 0;
    _bad = drops! >= 3 ? _bad + 1 : 0;
    _clear = drops == 0 ? _clear + 1 : 0;
    if (_bad >= 2) {
      work = work == AmbientWork.normal ? AmbientWork.reduced : AmbientWork.suspended;
      _bad = 0;
    } else if (_clear >= 4) {
      work = work == AmbientWork.suspended ? AmbientWork.reduced : AmbientWork.normal;
      _clear = 0;
    }
  }

  PlaybackHint hint({required bool buffering, required bool online, required bool transcode, required int? aheadMs}) {
    if (buffering) {
      if (!online || aheadMs == null || aheadMs >= 1500) return PlaybackHint.buffering;
      return transcode ? PlaybackHint.transcode : PlaybackHint.network;
    }
    if (drops == null) return PlaybackHint.waiting;
    if (drops! < 3) return PlaybackHint.stable;
    return decoderDropped ? PlaybackHint.decode : PlaybackHint.rendering;
  }
}
