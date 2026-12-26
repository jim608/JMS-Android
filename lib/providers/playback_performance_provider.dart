import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/providers/settings/performance_priority_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/playback_tuning_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/services/playback_tuning.dart';
import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/services/playback_health.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/util/diagnostic_event.dart';

typedef PerformanceSample = ({
  AmbientWork work,
  PlaybackHint hint,
  int? drops,
  bool ass,
});

const _initial = (
  work: AmbientWork.normal,
  hint: PlaybackHint.waiting,
  drops: null,
  ass: false,
);

final playbackPerformanceProvider =
    NotifierProvider.autoDispose<PlaybackPerformance, PerformanceSample>(
      PlaybackPerformance.new,
    );

final smoothAmbientProvider = NotifierProvider<SmoothAmbient, bool>(SmoothAmbient.new);

class SmoothAmbient extends Notifier<bool> {
  static const _key = 'jms.ambient.autoCadence';

  @override
  bool build() => ref.watch(sharedUtilityProvider).sharedPreferences.get(_key) == true;

  Future<void> setEnabled(bool enabled) async {
    final prefs = ref.read(sharedUtilityProvider).sharedPreferences;
    if (await prefs.setBool(_key, enabled) && ref.mounted) state = enabled;
  }
}

final comparisonWorkProvider = StateProvider.autoDispose<AmbientWork?>(
  (ref) => null,
);

final ambientWorkProvider = Provider.autoDispose<AmbientWork>((ref) {
  final enabled = ref.watch(
    videoPlayerSettingsProvider.select((value) => value.ambientBlur),
  );
  final suspended = enabled && ref.watch(performancePriorityProvider);
  if (!enabled || suspended) {
    // Learning is opt-in. The diagnostics sheet owns its own subscription.
    if (ref.watch(playbackTuningProvider.select((value) => value.learning))) {
      ref.watch(playbackPerformanceProvider.select((value) => value.work));
    }
    return suspended ? AmbientWork.suspended : AmbientWork.normal;
  }
  final work = ref.watch(
    playbackPerformanceProvider.select((value) => value.work),
  );
  return ref.watch(comparisonWorkProvider) ?? work;
});

/// Only the active player surface owns this probe. It never touches the
/// diagnostics sink or starts a reporting session.
class PlaybackPerformance extends Notifier<PerformanceSample> {
  final _clock = Stopwatch();
  PlaybackPressure _pressure = PlaybackPressure();
  final _smooth = SmoothPlayback();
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
    Timer? timer;
    var listening = true;
    void stop() {
      timer?.cancel();
      timer = null;
      _interrupt();
    }

    void refresh() {
      final playback = ref.read(mediaPlaybackProvider);
      if (!listening ||
          playback.state == VideoPlayerState.disposed ||
          playback.completed ||
          (playback.buffering ? !_started : !playback.playing) ||
          ref.read(playBackModel) == null ||
          ref.read(comparisonWorkProvider) != null) {
        stop();
        return;
      }
      timer ??= Timer.periodic(const Duration(seconds: 3), (_) => _sample());
    }

    ref.onDispose(stop);
    ref.onCancel(() {
      listening = false;
      // Riverpod can replace a selector in the same turn. Preserve the
      // pressure window in that case and avoid reads inside lifecycle hooks.
      scheduleMicrotask(() {
        if (ref.mounted && !listening) stop();
      });
    });
    ref.onResume(() {
      listening = true;
      scheduleMicrotask(() {
        if (ref.mounted && listening) refresh();
      });
    });
    ref.listen(comparisonWorkProvider, (_, _) => refresh());
    ref.listen(
      mediaPlaybackProvider.select(
        (s) => (s.playing, s.buffering, s.completed, s.state),
      ),
      (_, next) {
        if (next.$2) _interrupt();
        refresh();
      },
    );
    ref.listen(
      playBackModel.select((m) => (m != null, m?.currentPlaylistItemId)),
      (_, _) {
        _reset();
        refresh();
      },
    );
    refresh();
    return _initial;
  }

  void _interrupt() {
    _generation++;
    _pressure.interrupt();
    _smooth.reset();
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
    if (_reading || ref.read(comparisonWorkProvider) != null) return;
    final playback = ref.read(mediaPlaybackProvider);
    final model = ref.read(playBackModel);
    if (model == null ||
        playback.state == VideoPlayerState.disposed ||
        playback.completed) {
      return;
    }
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
        final learn =
            model is DirectPlaybackModel &&
            !controller.syncPlayActive &&
            ref.read(playbackTuningProvider).learning &&
            ref.read(userProvider)?.incognitoMode != true;
        final video = model.mediaStreams?.videoStreams.firstOrNull;
        if (learn && !_started) {
          final stable = ref
              .read(playbackTuningProvider.notifier)
              .lookup(video);
          // A previous constrained session starts with fewer pixels. Never
          // silently switch off ambient light or prevent normal recovery.
          if (stable != null && stable.ambient != AmbientWork.normal) {
            _pressure.work = AmbientWork.reduced;
          }
        }
        _started = true;
        final counters = await controller.readLocalFrameCounters();
        if (!ref.mounted ||
            generation != _generation ||
            !identical(source, controller.ambientFrameSource)) {
          return;
        }
        final measuredWork = _pressure.work;
        _pressure.sample(counters);
        if (learn && video != null && counters != null) {
          final ambient =
              ref.read(videoPlayerSettingsProvider).ambientBlur &&
              !ref.read(performancePriorityProvider);
          final profile = _smooth.sample((
            decoder: counters.decoder,
            subtitle: controller.activeSubtitleKind,
            ambient: ambient ? measuredWork : AmbientWork.normal,
          ), _pressure.drops);
          if (profile != null) {
            await ref
                .read(playbackTuningProvider.notifier)
                .remember(video, profile);
          }
          if (!ref.mounted || generation != _generation) return;
        } else {
          _smooth.reset();
        }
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
      } else if (_lastIssue != null &&
          now - _lastIssue! < const Duration(seconds: 12)) {
        state = (
          work: _pressure.work,
          hint: state.hint,
          drops: state.drops,
          ass: state.ass,
        );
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
