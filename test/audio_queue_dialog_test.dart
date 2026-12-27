import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/audio_player_queue_dialog.dart';
import 'package:jms/screens/video_player/components/video_player_queue.dart'
    show VideoPlayerQueue, showFullScreenItemQueue;

class _NoDownloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  Stream<SyncedItem?> watchItem(String id) => Stream.value(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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
  test('queued edits are scoped to the track and snapshot that supplied the visible rows', () async {
    final tracks = List.generate(9, _track);
    PlaybackModel model(int index) => DirectPlaybackModel(item: tracks[index], queue: tracks, media: null);
    final scope = ProviderContainer.test(overrides: [playBackModel.overrideWith((ref) => model(2))]);
    final player = scope.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final result = player.removeAudioQueueSectionItem(AudioQueueSection.existing, 0);
    final newer = model(5);
    scope.read(playBackModel.notifier).state = newer;
    await result;
    expect(scope.read(playBackModel), same(newer));
    await player.removeAudioQueueSectionItem(AudioQueueSection.existing, 0);
    expect(scope.read(playBackModel)!.queue.map((e) => e.id), tracks.where((e) => e.id != 'track-6').map((e) => e.id));
  });

  testWidgets('a long video queue stays lazy, ignores time updates and follows the active entry', (tester) async {
    final tracks = List.generate(175, _track);
    final queue = _ObservedQueue(queue: tracks);
    PlaybackModel selected(int index) =>
        PlaybackModel(item: tracks[index], playbackQueue: queue, media: null, playbackInfo: null);
    final scope = ProviderContainer.test(
      overrides: [
        videoPlayerProvider.overrideWith(VideoPlayerNotifier.new),
        playBackModel.overrideWith((ref) => selected(10)),
        syncProvider.overrideWith((_) => _NoDownloads()),
      ],
    );
    final actions = <(AudioQueueSection, int, int)>[];
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          home: Scaffold(
            body: VideoPlayerQueue(
              items: tracks,
              currentItem: tracks[10],
              onSectionReorder: (section, a, b) async => actions.add((section, a, b)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Track 10'), findsOneWidget);
    expect(find.byType(ListTile).evaluate().length, lessThan(30));
    final reads = queue.reads;
    for (var tick = 1; tick <= 6; tick++) {
      scope.read(mediaPlaybackProvider.notifier).update((v) => v.copyWith(position: Duration(seconds: tick)));
      await tester.pump();
    }
    expect(queue.reads, reads);
    scope.read(playBackModel.notifier).state = selected(15);
    await tester.pumpAndSettle();
    expect(find.text('Track 10'), findsNothing);
    expect(find.text('Track 15'), findsOneWidget);
    final drag = tester.widget<SliverReorderableList>(find.byType(SliverReorderableList));
    drag.onReorderItem!(0, 2);
    expect(actions, [(AudioQueueSection.existing, 0, 2)]);
    final row = find.text('Track 16');
    final labels = WidgetsLocalizations.of(tester.element(row));
    await tester.longPress(row);
    await tester.pumpAndSettle();
    expect(find.text(labels.reorderItemDown), findsOneWidget);
    await tester.tap(find.text(labels.reorderItemDown));
    await tester.pumpAndSettle();
    expect(actions.last, (AudioQueueSection.existing, 0, 1));
    await tester.scrollUntilVisible(find.text('Track 174'), 760, scrollable: find.byType(Scrollable).first);
    expect(find.text('Track 174').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact dialogs at double text keep the current row and last choice reachable', (tester) async {
    final tracks = List.generate(12, _track);
    final scope = ProviderContainer.test(
      overrides: [
        videoPlayerProvider.overrideWith(VideoPlayerNotifier.new),
        playBackModel.overrideWith(
          (ref) => PlaybackModel(item: tracks.first, queue: tracks, media: null, playbackInfo: null),
        ),
      ],
    );
    for (final size in [const Size(320, 568), const Size(568, 320)]) {
      await tester.binding.setSurfaceSize(size);
      for (final video in [false, true]) {
        var played = '';
        void play(ItemBaseModel item) {
          played = item.id;
        }

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: scope,
            child: MaterialApp(
              localizationsDelegates: JmsLocalizations.localizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => video
                        ? showFullScreenItemQueue(context, items: tracks, playSelected: play)
                        : showAudioQueueDialog(context, onSectionReorder: (_, _, _) async {}, playSelected: play),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Track 0'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Track 11'), 140, scrollable: find.byType(Scrollable).first);
        await tester.tap(find.text('Track 11'));
        await tester.pumpAndSettle();
        expect(played, 'track-11');
        expect(find.byType(Dialog), findsNothing);
        expect(tester.takeException(), isNull);
      }
    }
    await tester.binding.setSurfaceSize(null);
  });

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
