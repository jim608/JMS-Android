import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/services/playback/android_media_session.dart';
import 'package:jms/wrappers/players/player_states.dart';

void main() {
  final origin = DateTime.utc(2026);
  late AndroidMediaSessionClock clock;
  final previous = PlaybackState(
    processingState: AudioProcessingState.ready,
    updateTime: origin,
    playing: true,
    updatePosition: const Duration(seconds: 10),
    bufferedPosition: const Duration(seconds: 20),
  );

  bool publish({
    PlaybackState? state,
    int elapsed = 100,
    int position = 10100,
    int buffer = 20100,
    bool playing = true,
    bool buffering = false,
    bool completed = false,
    double speed = 1,
  }) => clock.shouldPublish(
    state ?? previous,
    PlayerState(
      position: Duration(milliseconds: position),
      buffer: Duration(milliseconds: buffer),
      playing: playing,
      buffering: buffering,
      rate: speed,
      completed: completed,
    ),
    foreground: playing || buffering,
    completedEdge: completed,
    now: origin.add(Duration(milliseconds: elapsed)),
  );

  setUp(() {
    clock = AndroidMediaSessionClock();
    expect(publish(), isTrue);
  });

  test('steady updates are extrapolated until the refresh limit', () {
    for (var ms = 0; ms < 5000; ms += 50) {
      expect(publish(elapsed: ms, position: 10000 + ms, buffer: 20000 + ms), isFalse);
    }
    expect(publish(elapsed: 5000, position: 15000), isTrue);
    expect(publish(buffer: 25000), isTrue);
    expect(publish(buffer: 14000), isTrue);
  });

  test('corrects clock drift, discontinuities, completion, pause and buffering without waiting', () {
    expect(publish(elapsed: -1), isTrue);
    expect(publish(position: 9999), isTrue);
    expect(publish(position: 11100), isTrue);
    expect(publish(elapsed: 1500, position: 10100), isTrue);
    expect(publish(completed: true), isTrue);
    expect(publish(playing: false), isTrue);
    expect(publish(buffering: true), isTrue);
    clock.resync();
    expect(publish(position: 10125), isTrue);
    expect(publish(position: 10125), isFalse);
  });

  test('lockscreen follows speed changes rather than extrapolating at 1x', () {
    expect(publish(speed: 2), isTrue);
    final fast = PlaybackState(
      processingState: AudioProcessingState.ready,
      updateTime: origin,
      playing: true,
      speed: 2,
      updatePosition: const Duration(seconds: 10),
      bufferedPosition: const Duration(seconds: 20),
    );
    expect(publish(state: fast, elapsed: 1500, position: 13000, speed: 2), isFalse);
    expect(publish(state: fast, elapsed: 1500, position: 11500, speed: 2), isTrue);
    expect(publish(state: fast, speed: 1), isTrue);
    for (final rate in [0.0, -1.0, double.nan, double.infinity]) {
      expect(AndroidMediaSessionClock.speed(rate), 1);
    }
  });

  test('paused playback suppresses duplicates and retains manual seeks and cache progress', () {
    final paused = PlaybackState(
      processingState: AudioProcessingState.ready,
      updateTime: origin,
      updatePosition: const Duration(seconds: 10),
      bufferedPosition: const Duration(seconds: 20),
    );
    expect(publish(state: paused, playing: false, position: 10000, elapsed: 120000), isFalse);
    expect(publish(state: paused, playing: false, position: 10100), isTrue);
    expect(publish(state: paused, playing: false, position: 10000, buffer: 21000), isTrue);
    expect(publish(state: paused), isTrue);
  });
}
