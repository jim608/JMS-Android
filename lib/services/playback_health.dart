import 'dart:async';

import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/tv_playback_model.dart';
import 'package:jms/models/video_stream_model.dart' show PlaybackType;
import 'package:jms/util/diagnostic_event.dart';
import 'package:jms/util/mpv_native_diagnostics.dart';
import 'package:jms/wrappers/players/player_states.dart';

/// Capture the consent scope *before* starting a load, never after an await.
/// An operation from an old account cannot report to a replacement receiver.
class DiagnosticSession {
  DiagnosticSession._(this.sink) : generation = sink.generation;

  final DiagnosticSink sink;
  final int generation;

  static DiagnosticSession? start(DiagnosticSink? sink) =>
      sink != null && sink.extendedEnabled ? DiagnosticSession._(sink) : null;

  bool get active => generation == sink.generation && sink.extendedEnabled;

  void mark(DiagnosticAction action) {
    if (active) sink.markAction(action);
  }

  void record(DiagnosticEvent event) {
    if (active) sink.record(event);
  }
}

/// The actual selected model, not a media source's advertised capabilities.
/// The shared client opens direct streams with Static=true. It does not
/// currently negotiate a separate remux mode.
PlaybackMethod playbackMethod(PlaybackModel model) {
  if (model.isServerTranscoded ||
      model.playbackType == PlaybackType.transcode) {
    return PlaybackMethod.transcode;
  }
  if (model is DirectPlaybackModel ||
      model is OfflinePlaybackModel ||
      model is TvPlaybackModel ||
      model.playbackType == PlaybackType.directStream) {
    return PlaybackMethod.direct;
  }
  return PlaybackMethod.unknown;
}

DiagnosticSubtitle subtitleKind(String codec) =>
    switch (codec.trim().toLowerCase()) {
      'ass' || 'ssa' => DiagnosticSubtitle.ass,
      'srt' || 'subrip' => DiagnosticSubtitle.srt,
      '' || 'unknown' => DiagnosticSubtitle.unknown,
      _ => DiagnosticSubtitle.other,
    };

DiagnosticDecoder activeDecoder(String hwdec) => switch (safeMpvHwdec(hwdec)) {
  'no' => DiagnosticDecoder.software,
  'unknown' || 'auto' || 'auto-copy' => DiagnosticDecoder.unknown,
  _ => DiagnosticDecoder.hardware,
};

/// Counters stay separate: one can be unsupported or reset mid-session.
typedef FrameCounters = ({
  int? decoderDrops,
  int? outputDrops,
  DiagnosticDecoder decoder,
});

/// Observes existing state notifications; no timer, frame capture or media URL.
/// One instance belongs to one successful video open.
class PlaybackHealth {
  PlaybackHealth({
    required this.session,
    required this.method,
    required this.isCurrent,
    required this.subtitle,
    this.counters,
    Duration Function()? elapsed,
  }) : elapsed = elapsed ?? _clock;

  static final _watch = Stopwatch()..start();
  static Duration _clock() => _watch.elapsed;

  final DiagnosticSession session;
  final PlaybackMethod method;
  final bool Function() isCurrent;
  final DiagnosticSubtitle Function() subtitle;
  final Future<FrameCounters?> Function()? counters;
  final Duration Function() elapsed;
  bool _playing = false;
  bool _reading = false;
  FrameCounters? _previous;
  Duration? _lastProbe;
  DiagnosticAction _action = DiagnosticAction.play;
  Duration _until = Duration.zero;

  void mark(DiagnosticAction action) {
    if (!session.active) return;
    _action = action;
    _until = elapsed() + const Duration(seconds: 10);
    session.mark(action);
  }

  void observe(PlayerState state) {
    if (!session.active) return;
    final rebuffer = _playing && state.buffering && !state.completed;
    _playing = !state.buffering && state.playing && !state.completed;
    final read = counters;
    final now = elapsed();
    final due =
        read != null &&
        _playing &&
        !_reading &&
        (_lastProbe == null ||
            now - _lastProbe! >= const Duration(seconds: 10));
    if ((!rebuffer && !due) || !isCurrent()) return;

    // PlayerState is mutable; copy the bounded inputs before any async work.
    final ahead = (state.buffer - state.position).inMilliseconds;
    final action = now < _until ? _action : DiagnosticAction.play;
    final track = subtitle();
    if (rebuffer) {
      session.record(
        DiagnosticEvent.playback(
          PlaybackIssue.buffering,
          method: method,
          action: action,
          decoder: _previous?.decoder ?? DiagnosticDecoder.unknown,
          subtitle: track,
          bufferMs: ahead < 0 ? null : ahead,
        ),
      );
    }
    if (due) {
      _lastProbe = now;
      unawaited(_sample(read, action, track, ahead));
    }
  }

  static int _delta(int? now, int? old) =>
      now != null && old != null && old >= 0 && now > old ? now - old : 0;

  Future<void> _sample(
    Future<FrameCounters?> Function() read,
    DiagnosticAction action,
    DiagnosticSubtitle track,
    int ahead,
  ) async {
    _reading = true;
    try {
      final sample = await read();
      if (!session.active || !isCurrent()) return;
      final last = _previous;
      _previous = sample;
      if (sample == null || last == null) return;
      final drops =
          _delta(sample.decoderDrops, last.decoderDrops) +
          _delta(sample.outputDrops, last.outputDrops);
      if (drops <= 0) return;
      session.record(
        DiagnosticEvent.playback(
          PlaybackIssue.droppedFrames,
          method: method,
          action: action,
          decoder: sample.decoder,
          subtitle: track,
          droppedFrames: drops,
          bufferMs: ahead < 0 ? null : ahead,
        ),
      );
    } catch (_) {
      // An unavailable/disposed backend is not a playback failure.
      _previous = null;
    } finally {
      _reading = false;
    }
  }
}
