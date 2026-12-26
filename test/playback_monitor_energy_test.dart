import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/playback_performance_provider.dart';
import 'package:jms/providers/playback_tuning_provider.dart';
import 'package:jms/providers/settings/performance_priority_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/playback_health.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';

class _Settings extends PlaybackTuning {
  @override
  TuningSettings build() => (learning: false, mobileSaver: false, revision: 0);

  @override
  Future<void> setLearning(bool value) async => state = (learning: value, mobileSaver: false, revision: 0);
}

class _Priority extends PerformancePriority {
  @override
  bool build() => false;

  @override
  Future<void> setEnabled(bool value) async => state = value;
}

class _Item extends Fake implements PlaybackModel {
  @override
  String get currentPlaylistItemId => 'test';
  @override
  Null get mediaStreams => null;
  @override
  Null get playbackType => null;
  @override
  bool get isServerTranscoded => false;
}

class _Player extends MediaControlsWrapper {
  _Player(Ref ref) : super(ref: ref);
  int reads = 0;

  @override
  Future<FrameCounters?> readLocalFrameCounters() async {
    reads++;
    return null;
  }

  @override
  Future<void> dispose() async {}
}

class _Video extends VideoPlayerNotifier {
  _Video(super.ref) {
    state = _Player(ref);
  }
}

ProviderContainer _player({bool ambient = false}) {
  final c = ProviderContainer(
    overrides: [
      playbackTuningProvider.overrideWith(_Settings.new),
      performancePriorityProvider.overrideWith(_Priority.new),
      videoPlayerSettingsProvider.overrideWith(
        (ref) =>
            VideoPlayerSettingsProviderNotifier(ref)
              ..applyRestoredSettings(VideoPlayerSettingsModel(ambientBlur: ambient)),
      ),
      playBackModel.overrideWith((ref) => _Item()),
      mediaPlaybackProvider.overrideWith(
        (ref) => MediaPlaybackModel(state: VideoPlayerState.fullScreen, playing: true),
      ),
      videoPlayerProvider.overrideWith(_Video.new),
    ],
  );
  c.listen(ambientWorkProvider, (_, _) {});
  return c;
}

void main() {
  test('default playback performs no optional frame reads, diagnostics and learning still opt in', () {
    fakeAsync((clock) {
      final c = _player();
      try {
        final player = c.read(videoPlayerProvider) as _Player;
        clock.elapse(const Duration(minutes: 1));
        expect(player.reads, 0);
        expect(clock.periodicTimerCount, 0);
        final sheet = c.listen(playbackPerformanceProvider, (_, _) {});
        clock.elapse(const Duration(seconds: 6));
        expect(player.reads, 2);
        sheet.close();
        clock.elapse(const Duration(seconds: 6));
        expect(player.reads, 2);
        c.read(playbackTuningProvider.notifier).setLearning(true);
        clock.elapse(const Duration(seconds: 7));
        expect(player.reads, 4);
        c.read(playbackTuningProvider.notifier).setLearning(false);
        clock.elapse(const Duration(seconds: 7));
        expect(player.reads, 4);
      } finally {
        c.dispose();
      }
      expect(clock.periodicTimerCount, 0);
    });
  });

  test('adaptive ambient suspends and resumes its single sampler with the player and comparison', () {
    fakeAsync((clock) {
      final c = _player(ambient: true);
      try {
        final player = c.read(videoPlayerProvider) as _Player;
        final playback = c.read(mediaPlaybackProvider.notifier);
        playback.update((s) => s.copyWith(buffering: true));
        expect(clock.periodicTimerCount, 0);
        playback.update((s) => s.copyWith(buffering: false));
        clock.elapse(const Duration(seconds: 3));
        expect(player.reads, 1);
        playback.update((s) => s.copyWith(playing: false));
        expect(clock.periodicTimerCount, 0);
        clock.elapse(const Duration(minutes: 30));
        expect(player.reads, 1);
        playback.update((s) => s.copyWith(playing: true));
        final comparison = c.read(comparisonWorkProvider.notifier);
        comparison.state = AmbientWork.reduced;
        expect(c.read(ambientWorkProvider), AmbientWork.reduced);
        expect(clock.periodicTimerCount, 0);
        comparison.state = null;
        clock.elapse(const Duration(seconds: 3));
        expect(player.reads, 2);
        c.read(performancePriorityProvider.notifier).setEnabled(true);
        clock.elapse(const Duration(seconds: 6));
        expect(c.read(ambientWorkProvider), AmbientWork.suspended);
        expect(clock.periodicTimerCount, 0);
        c.read(performancePriorityProvider.notifier).setEnabled(false);
        clock.elapse(const Duration(seconds: 3));
        expect(player.reads, 3);
        playback.update((s) => s.copyWith(completed: true));
        expect(clock.periodicTimerCount, 0);
        playback.update((s) => s.copyWith(completed: false));
        expect(clock.periodicTimerCount, 1);
        c.read(playBackModel.notifier).state = null;
        expect(clock.periodicTimerCount, 0);
      } finally {
        c.dispose();
      }
      expect(clock.periodicTimerCount, 0);
    });
  });
}
