import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/audio_player_queue_dialog.dart';

AudioModel _song(String id, String entry) =>
    AudioModel.fromBaseDto(BaseItemDto(id: id, name: id, playlistItemId: entry), null);

enum _Edit { remove, reorder, removeFocused, drag, duplicate, unkeyed, sameEntry }

void main() {
  for (final section in AudioQueueSection.values) {
    for (final edit in _Edit.values) {
      if (edit == _Edit.drag && section != AudioQueueSection.nextUp) continue;
      testWidgets('Enter follows the focused playlist occurrence after ${edit.name} in ${section.name}', (
        tester,
      ) async {
        final tracks = [_song('now', 'p1'), _song('repeat', 'p2'), _song('repeat', 'p3'), _song('repeat', 'p4')];
        if (edit == _Edit.duplicate) tracks.add(tracks.last);
        if (edit == _Edit.sameEntry) tracks[2] = tracks[1];
        if (edit == _Edit.unkeyed) {
          for (var i = 1; i < tracks.length; i++) {
            tracks[i] = _song('repeat', '');
          }
        }
        final temporary = section == AudioQueueSection.nextUp;
        final queue = PlaybackQueueState.fromQueue(
          temporary ? [tracks.first] : tracks,
          initialItemId: 'now',
          initialPlaylistId: 'p1',
        );
        final initial = temporary ? queue.addToNextUp(tracks.skip(1).toList()) : queue;
        final target = temporary ? initial.nextUpQueue[1] : initial.queue[2];
        final model = DirectPlaybackModel(item: tracks.first, playbackQueue: initial, media: null);
        final scope = ProviderContainer.test(
          overrides: [
            videoPlayerProvider.overrideWith(VideoPlayerNotifier.new),
            playBackModel.overrideWith((ref) => model),
          ],
        );
        final controls = scope.read(videoPlayerProvider.notifier);
        Object? selected;
        (int, int)? moved;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: scope,
            child: MaterialApp(
              localizationsDelegates: JmsLocalizations.localizationsDelegates,
              home: Scaffold(
                body: AudioQueueDialog(
                  onSectionReorder: (section, from, to) {
                    moved = (from, to);
                    return controls.reorderAudioQueueSection(section, from, to);
                  },
                  playSelected: (item) => selected = item,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final rows = find.text('repeat');
        expect(rows, findsNWidgets(tracks.length - 1));
        final focus = Focus.of(tester.element(rows.at(1)));
        focus.requestFocus();
        await tester.pumpAndSettle();
        switch (edit) {
          case _Edit.remove:
          case _Edit.unkeyed:
          case _Edit.sameEntry:
          case _Edit.duplicate:
            await controls.removeAudioQueueSectionItem(section, 0);
          case _Edit.removeFocused:
            await controls.removeAudioQueueSectionItem(section, 1);
            await tester.pumpAndSettle();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expect(selected, isNull);
            return;
          case _Edit.reorder:
            await controls.reorderAudioQueueSection(section, 1, 2);
          case _Edit.drag:
            final handle = find.byType(ReorderableDragStartListener).at(1);
            await tester.ensureVisible(handle);
            final gesture = await tester.startGesture(tester.getCenter(handle));
            await gesture.moveBy(const Offset(0, 28));
            await tester.pump(const Duration(milliseconds: 300));
            await gesture.moveBy(const Offset(0, 94));
            await tester.pump(const Duration(milliseconds: 300));
            await gesture.up();
        }
        await tester.pumpAndSettle();
        if (edit == _Edit.drag) expect(moved, (1, 2));
        final state = scope.read(playBackModel)!.playbackQueue;
        final order = temporary ? state.nextUpQueue : state.queue.skip(1);
        expect(order.elementAt(edit == _Edit.reorder || edit == _Edit.drag ? 2 : 0), same(target));
        expect(focus.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(selected, same(target));
      });
    }
  }
}
