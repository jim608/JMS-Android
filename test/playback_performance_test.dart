import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/settings/performance_priority_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/services/playback_health.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/util/diagnostic_event.dart';

FrameCounters frames(int count, {int? output}) =>
    (decoder: DiagnosticDecoder.hardware, decoderDrops: count, outputDrops: output);

void main() {
  test('isolated bursts leave ambient settings unchanged', () {
    final probe = PlaybackPressure();
    for (final count in [0, 30, 30, 35, 36, 41]) {
      probe.sample(frames(count));
      expect(probe.work, AmbientWork.normal);
    }
    expect(probe.drops, 5);
  });

  test('repeated drops reduce work, then suspend and gradually restore', () {
    final probe = PlaybackPressure();
    for (final count in [0, 3, 6]) {
      probe.sample(frames(count));
    }
    expect(probe.work, AmbientWork.reduced);
    expect(probe.work.interval(const Duration(milliseconds: 2)), const Duration(milliseconds: 100));
    expect(probe.work.interval(const Duration(seconds: 40)), const Duration(seconds: 40));
    expect(probe.work.captureDimension, 96);
    expect(probe.work.interval(const Duration(seconds: 4), automatic: true), const Duration(milliseconds: 100));
    expect(AmbientWork.normal.interval(const Duration(seconds: 4), automatic: true), const Duration(milliseconds: 67));
    probe.sample(frames(9));
    probe.sample(frames(12));
    expect(probe.work, AmbientWork.suspended);
    for (var i = 0; i < 8; i++) {
      probe.sample(frames(12));
      expect(
        probe.work,
        i < 3
            ? AmbientWork.suspended
            : i < 7
            ? AmbientWork.reduced
            : AmbientWork.normal,
      );
    }
    expect(probe.work.interval(const Duration(milliseconds: 2)), const Duration(milliseconds: 2));
  });

  test('missing counters, reset and seek do not join bursts or prove recovery', () {
    final probe = PlaybackPressure();
    for (final count in [10, 18, 0, 4]) {
      probe.sample(frames(count));
    }
    probe.interrupt();
    probe.sample(frames(20));
    probe.sample(frames(24));
    probe.sample(null);
    probe.sample(frames(40));
    probe.sample(frames(43));
    expect(probe.work, AmbientWork.normal);
    probe.sample(frames(46));
    for (var i = 0; i < 10; i++) {
      probe.sample(null);
    }
    expect(probe.work, AmbientWork.reduced);
    expect(probe.drops, isNull);
  });

  test('low buffer distinguishes online playback, transcode and local media', () {
    final probe = PlaybackPressure();
    PlaybackHint classify({bool online = true, bool transcode = false, int? ahead = 0}) =>
        probe.hint(buffering: true, online: online, transcode: transcode, aheadMs: ahead);
    expect(classify(), PlaybackHint.network);
    expect(classify(transcode: true), PlaybackHint.transcode);
    expect(classify(online: false), PlaybackHint.buffering);
    expect(classify(ahead: null), PlaybackHint.buffering);
    expect(classify(ahead: 3000), PlaybackHint.buffering);
  });

  test('output drops alone cannot specifically identify the decoder', () {
    final probe = PlaybackPressure();
    PlaybackHint classify() => probe.hint(buffering: false, online: true, transcode: false, aheadMs: 10000);
    probe.sample(frames(0, output: 0));
    expect(classify(), PlaybackHint.waiting);
    probe.sample(frames(0, output: 4));
    expect(classify(), PlaybackHint.rendering);
    probe.sample(frames(3, output: 4));
    expect(classify(), PlaybackHint.decode);
    probe.sample(frames(3, output: 4));
    expect(classify(), PlaybackHint.stable);
  });

  test('device priority persists independently of video and subtitle settings', () async {
    SharedPreferences.setMockInitialValues({'videoPlayerSettings': 'sentinel'});
    final prefs = await SharedPreferences.getInstance();
    ProviderContainer open() => ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
    final first = open();
    expect(first.read(performancePriorityProvider), isFalse);
    await first.read(performancePriorityProvider.notifier).setEnabled(true);
    first.dispose();
    final second = open();
    addTearDown(second.dispose);
    expect(second.read(performancePriorityProvider), isTrue);
    await second.read(performancePriorityProvider.notifier).setEnabled(false);
    expect(second.read(performancePriorityProvider), isFalse);
    expect(prefs.getString('videoPlayerSettings'), 'sentinel');
  });
}
