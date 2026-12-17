import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/providers/settings/performance_priority_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/playback_health.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/util/diagnostic_event.dart';

typedef PerformanceSample = ({AmbientWork work, PlaybackHint hint, int? drops, bool ass});

const _initial = (work: AmbientWork.normal, hint: PlaybackHint.waiting, drops: null, ass: false);

final playbackPerformanceProvider = NotifierProvider.autoDispose<PlaybackPerformance, PerformanceSample>(
  PlaybackPerformance.new,
);

final ambientWorkProvider = Provider.autoDispose<AmbientWork>((ref) {
  final work = ref.watch(playbackPerformanceProvider.select((value) => value.work));
  if (!ref.watch(videoPlayerSettingsProvider.select((value) => value.ambientBlur))) return AmbientWork.normal;
  if (ref.watch(performancePriorityProvider)) return AmbientWork.suspended;
  return work;
});

/// Only the active player surface owns this probe. It never touches the
/// diagnostics sink or starts a reporting session.
class PlaybackPerformance extends Notifier<PerformanceSample> {
  final _clock = Stopwatch();
  PlaybackPressure _pressure = PlaybackPressure();
  Object? _source;
  Duration? _position;
  Duration? _lastTick;
  Duration? _lastIssue;
  int _generation = 0;
  bool _reading = false;
  bool _started = false;

  @override
  PerformanceSample build() {
    _clock.start();
    final timer = Timer.periodic(const Duration(seconds: 3), (_) => _sample());
    ref.onDispose(timer.cancel);
    ref.listen(mediaPlaybackProvider.select((s) => (s.playing, s.buffering, s.completed)), (_, next) {
      if (!next.$1 || next.$2 || next.$3) _interrupt();
    });
    ref.listen(playBackModel.select((m) => m?.currentPlaylistItemId), (_, _) => _reset());
    return _initial;
  }

  void _interrupt() {
    _generation++;
    _pressure.interrupt();
    _position = null;
    _lastTick = null;
  }

  void _reset() {
    _interrupt();
    _pressure = PlaybackPressure();
    _started = false;
    _lastIssue = null;
    state = _initial;
  }

  Future<void> _sample() async {
    if (_reading) return;
    final playback = ref.read(mediaPlaybackProvider);
    final model = ref.read(playBackModel);
    if (model == null || playback.state == VideoPlayerState.disposed || playback.completed) return;
    final controller = ref.read(videoPlayerProvider);
    final source = controller.ambientFrameSource;
    if (!identical(source, _source)) {
      _source = source;
      _reset();
    }
    // Ignore initial loading and pauses. A seek or a long scheduler gap
    // invalidates any pending comparison, including an asynchronous read.
    if (playback.buffering ? !_started : !playback.playing) return;
    final now = _clock.elapsed;
    final position = playback.position;
    if (_lastTick != null &&
        (now - _lastTick! > const Duration(seconds: 6) ||
            position <= _position! ||
            position - _position! > const Duration(seconds: 12))) {
      _interrupt();
    }
    _lastTick = now;
    _position = position;
    final generation = _generation;
    _reading = true;
    try {
      if (!playback.buffering) {
        _started = true;
        final counters = await controller.readLocalFrameCounters();
        if (!ref.mounted || generation != _generation || !identical(source, controller.ambientFrameSource)) return;
        _pressure.sample(counters);
      }
      final ahead = (playback.buffer - position).inMilliseconds;
      final hint = _pressure.hint(
        buffering: playback.buffering,
        online: model is! OfflinePlaybackModel,
        transcode: playbackMethod(model) == PlaybackMethod.transcode,
        aheadMs: ahead >= 0 ? ahead : null,
      );
      if (hint != PlaybackHint.waiting && hint != PlaybackHint.stable) {
        _lastIssue = now;
      } else if (_lastIssue != null && now - _lastIssue! < const Duration(seconds: 12)) {
        state = (work: _pressure.work, hint: state.hint, drops: state.drops, ass: state.ass);
        return;
      }
      state = (
        work: _pressure.work,
        hint: hint,
        drops: _pressure.drops,
        ass: controller.activeSubtitleKind == DiagnosticSubtitle.ass,
      );
    } catch (_) {
      if (ref.mounted && generation == _generation) _pressure.interrupt();
    } finally {
      _reading = false;
    }
  }
}
