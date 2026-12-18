import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/audio_player_queue_dialog.dart';

class _ObservedQueue extends PlaybackQueueState {
  _ObservedQueue({required super.queue});
  int reads = 0;

  @override
  List<ItemBaseModel> queueForDisplay(String? currentPlayingId, {required bool wrapAround}) {
    reads++;
    return super.queueForDisplay(currentPlayingId, wrapAround: wrapAround);
  }
}

AudioModel _track(int index) => AudioModel.fromBaseDto(BaseItemDto(id: 'track-$index', name: 'Track $index'), null);

void main() {
  testWidgets('position and buffer ticks leave the queue alone, but repeat, track and queue changes update it', (
    tester,
  ) async {
    final tracks = List.generate(1000, _track);
    final queue = _ObservedQueue(queue: tracks);
    PlaybackModel playback(int index, PlaybackQueueState state) =>
        PlaybackModel(item: tracks[index], playbackQueue: state, media: null, playbackInfo: null);
    final container = ProviderContainer.test(
      overrides: [
        videoPlayerProvider.overrideWith(VideoPlayerNotifier.new),
        playBackModel.overrideWith((ref) => playback(998, queue)),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          home: Scaffold(
            body: AudioQueueDialog(onSectionReorder: (_, _, _) async {}, playSelected: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Track 998'), findsOneWidget);
    expect(find.text('Track 999'), findsOneWidget);
    expect(find.text('Track 0'), findsNothing);
    final reads = queue.reads;
    expect(reads, greaterThan(0));
    final media = container.read(mediaPlaybackProvider.notifier);
    for (var tick = 1; tick <= 5; tick++) {
      media.update(
        (s) => s.copyWith(
          position: Duration(seconds: tick),
          buffer: Duration(seconds: tick + 10),
        ),
      );
      await tester.pump();
    }
    expect(queue.reads, reads);

    media.update((s) => s.copyWith(repeatMode: AudioRepeatMode.all));
    await tester.pump();
    expect(find.text('Track 0'), findsOneWidget);
    expect(tester.widget<SliverList>(find.byType(SliverList)).delegate, isA<SliverChildBuilderDelegate>());
    expect(find.byType(ListTile).evaluate().length, lessThan(30));

    final model = container.read(playBackModel.notifier);
    model.state = playback(999, queue);
    await tester.pump();
    expect(find.text('Track 998'), findsNothing);
    model.state = playback(999, queue.copyWith(nextUpQueue: [_track(1001), _track(1002)]));
    await tester.pump();
    expect(find.text('Track 1001'), findsOneWidget);
    expect(find.byType(ReorderableDragStartListener), findsNWidgets(2));
    model.state = playback(999, queue);
    await tester.pump();
    expect(find.text('Track 1001'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
