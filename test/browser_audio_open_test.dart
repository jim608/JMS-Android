@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/wrappers/players/lib_mpv.dart';

class _EmbeddedTrack extends Fake implements AudioStreamModel {
  @override
  int get index => 1;
}

class _Video extends Fake implements PlaybackModel {
  _Video(int? index)
    : mediaStreams = MediaStreamsModel(
        versionStreams: const [],
        defaultAudioStreamIndex: index,
      ),
      audioStreams = [AudioStreamModel.no(), if (index == 1) _EmbeddedTrack()];

  @override
  final MediaStreamsModel mediaStreams;

  @override
  final List<AudioStreamModel> audioStreams;
}

Future<void> _init(LibMPV player) async {
  await player
      .init(VideoPlayerSettingsModel())
      .timeout(const Duration(seconds: 4));
  // The browser controller attaches in a post-frame callback. Exercise a
  // real asynchronous player, including JS promises, outside the fake clock.
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  binding.handleBeginFrame(null);
  binding.handleDrawFrame();
  await Future<void>.delayed(Duration.zero);
}

void main() {
  void playerTest(String name, Future<void> Function(LibMPV player) body) {
    testWidgets(name, (tester) async {
      // Keep the renderer, its platform promises and its disposal on the same
      // clock. The test binding still drives each frame during initialization.
      await tester.pump();
      await tester.runAsync(() async {
        final player = LibMPV();
        try {
          await body(player);
        } finally {
          await player.dispose().timeout(const Duration(seconds: 4));
        }
      });
    }, timeout: const Timeout(Duration(seconds: 18)));
  }

  playerTest('a renderer reset keeps the active play prompt usable', (
    player,
  ) async {
    final prompt = player.needsPlayGesture;
    void listener() {}
    await _init(player);
    prompt.addListener(listener);
    await _init(player);
    expect(player.needsPlayGesture, same(prompt));
    prompt.removeListener(listener);
    await player.dispose().timeout(const Duration(seconds: 4));
    await _init(player);
    expect(player.needsPlayGesture, isNot(same(prompt)));
    expect(player.needsPlayGesture.value, isFalse);
  });

  for (final index in <int?>[null, -1, 1]) {
    playerTest(
      'opening Web video preserves the browser audio choice (index $index)',
      (player) async {
        await _init(player);
        // The browser won't report native audio tracks. Don't wait for them
        // and miss the opening chapter.
        final selected = await player
            .setAudioTrack(null, _Video(index))
            .timeout(const Duration(seconds: 1));
        expect(selected, index ?? -1);
      },
    );
  }
}
