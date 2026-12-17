import 'package:audio_service/audio_service.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';

/// A separate OS media session delegate. It never mutates the local player's
/// streams, or falls through to a different device on a stale notification.
class RemoteMediaSession extends BaseAudioHandler {
  RemoteMediaSession(this.target, this.current, this.send, this.detach) {
    update(target);
  }
  RemoteTarget target;
  final bool Function(RemoteTarget) current;
  final Future<void> Function(RemoteAction) send;
  final void Function() detach;
  bool _active = true;
  bool _sending = false;
  void close() => _active = false;

  void update(RemoteTarget t) {
    if (!_active || !target.samePlayback(t)) return;
    target = t;
    final seek = t.canSeek && t.durationTicks != null && t.positionTicks != null;
    mediaItem.add(
      MediaItem(
        id: 'jms-remote',
        title: 'JMS',
        artist: t.name,
        duration: t.durationTicks == null ? null : Duration(microseconds: t.durationTicks! ~/ 10),
      ),
    );
    playbackState.add(
      PlaybackState(
        controls: [
          if (seek) MediaControl.rewind,
          t.paused == false ? MediaControl.pause : MediaControl.play,
          if (seek) MediaControl.fastForward,
        ],
        systemActions: {if (seek) MediaAction.seek},
        processingState: AudioProcessingState.ready,
        playing: t.paused == false,
        updatePosition: Duration(microseconds: (t.positionTicks ?? 0) ~/ 10),
      ),
    );
  }

  Future<void> _run(RemoteAction action) async {
    if (!_active || _sending || !current(target)) return;
    _sending = true;
    try {
      await send(action);
    } finally {
      _sending = false;
    }
  }

  @override
  Future<void> play() => _run(const RemoteAction.play());
  @override
  Future<void> pause() => _run(const RemoteAction.pause());
  @override
  Future<void> seek(Duration position) async {
    final end = target.durationTicks;
    if (!target.canSeek || end == null || end <= 0) return;
    await _run(RemoteAction.seek(Duration(microseconds: position.inMicroseconds.clamp(0, end ~/ 10))));
  }

  @override
  Future<void> rewind() => seek(playbackState.value.position - const Duration(seconds: 10));
  @override
  Future<void> fastForward() => seek(playbackState.value.position + const Duration(seconds: 15));
  @override
  Future<void> stop() async {
    if (_active) detach();
  }

  @override
  Future<void> onNotificationDeleted() => stop();
}
