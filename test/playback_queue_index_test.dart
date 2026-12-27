import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';

void main() {
  ItemBaseModel song(int i) => AudioModel.fromBaseDto(BaseItemDto(id: 's$i', name: 'Song $i'), null);
  final songs = List.generate(60, song);

  test('removal and reordering use the visible rows after the current song and across wrap', () {
    const main = AudioQueueSection.existing;
    final state = PlaybackQueueState.fromQueue(
      songs.take(6).toList(),
      initialItemId: 's3',
      repeatMode: AudioRepeatMode.all,
    );
    List<String> display(PlaybackQueueState queue) =>
        queue.queueForDisplay('s3', wrapAround: true).map((i) => i.id).toList();
    expect(display(state), ['s3', 's4', 's5', 's0', 's1', 's2']);
    expect(display(state.removeSectionItem(main, 0)), ['s3', 's5', 's0', 's1', 's2']);
    expect(display(state.removeSectionItem(main, 2)), ['s3', 's4', 's5', 's1', 's2']);
    final moved = state.reorderSection(main, 0, 3);
    expect(display(moved), ['s3', 's5', 's0', 's1', 's4', 's2']);
    expect(moved.queue[3], same(songs[3]));
    expect(display(moved.reorderSection(main, 3, 0)), display(state));
    expect(display(moved.withShuffleEnabled(true, currentId: 's3').withShuffleEnabled(false)), display(moved));
    final off = state.withRepeatMode(AudioRepeatMode.off);
    expect(off.removeSectionItem(main, 2), same(off));
    expect(state.removeSectionItem(main, 5), same(state));
    expect(state.reorderSection(main, -1, 1), same(state));
    expect(state.reorderSection(main, 0, 6), same(state));
  });

  test('playing temporary items keep their place when remaining rows are moved, cleared or removed', () {
    const extra = AudioQueueSection.nextUp;
    final state = PlaybackQueueState.fromQueue(
      songs.take(6).toList(),
      initialItemId: 's3',
    ).addToNextUp([song(70), song(71), song(72)]).nextTransition('s3')!.state;
    List<String> visible(PlaybackQueueState queue) =>
        queue.queueForDisplay('s70', wrapAround: false).map((i) => i.id).toList();
    expect(visible(state.reorderSection(extra, 0, 1)), ['s70', 's72', 's71', 's4', 's5']);
    expect(visible(state.removeSectionItem(extra, 0)), ['s70', 's72', 's4', 's5']);
    expect(visible(state.removeSectionItem(AudioQueueSection.existing, 0)), ['s70', 's71', 's72', 's5']);
    expect(visible(state.clearNextUp()), ['s70', 's4', 's5']);
    expect(state.clearNextUp().nextItem('s70'), same(songs[4]));
    expect(state.reorderSection(extra, -1, 0), same(state));
    expect(state.removeSectionItem(extra, 2), same(state));
  });

  test('deleting one repeated song preserves its siblings, temporary copy and shuffle restoration', () {
    final first = song(7), second = song(7);
    final source = PlaybackQueueState.fromQueue([
      songs[0],
      first,
      songs[1],
      second,
    ], initialItemId: 's0').addToNextUp([song(7)]);
    final removed = source.removeSectionItem(AudioQueueSection.existing, 2);
    expect(removed.queue.length, 3);
    expect(removed.queue[1], same(first));
    expect(removed.queue.last, same(songs[1]));
    expect(removed.originalQueue.length, 3);
    expect(removed.nextUpQueue, same(source.nextUpQueue));
    final shuffled = source.withShuffleEnabled(true, currentId: 's0', random: Random(21));
    final index = shuffled.queue.indexWhere((s) => identical(s, second)) - 1;
    final restored = shuffled.removeSectionItem(AudioQueueSection.existing, index).withShuffleEnabled(false);
    expect(restored.queue.length, 3);
    expect(restored.queue[1], same(first));
    expect(restored.queue.last, same(songs[1]));
    expect(source.queue.length, 4);
  });

  test('all visible edits agree with a simple section model before and after the repeat boundary', () {
    const main = AudioQueueSection.existing;
    for (var n = 2; n < 10; n++) {
      for (var cursor = 0; cursor < n; cursor++) {
        final id = songs[cursor].id;
        for (final wrap in [true, false]) {
          final state = PlaybackQueueState.fromQueue(
            songs.take(n).toList(),
            initialItemId: id,
            repeatMode: wrap ? AudioRepeatMode.all : AudioRepeatMode.off,
          );
          List<String> upcoming(PlaybackQueueState q) =>
              q.queueForDisplay(id, wrapAround: wrap).skip(1).map((e) => e.id).toList();
          final source = upcoming(state);
          for (var i = 0; i < source.length; i++) {
            expect(upcoming(state.removeSectionItem(main, i)), List.of(source)..removeAt(i));
            for (var target = 0; target < source.length; target++) {
              final expected = List.of(source);
              expected.insert(target, expected.removeAt(i));
              expect(upcoming(state.reorderSection(main, i, target)), expected);
            }
          }
          expect(upcoming(state), source);
        }
      }
    }
  });

  test('position lookup keeps the first duplicate after shuffle, restore, append and removal', () {
    final input = [...songs, songs[2]];
    final state = PlaybackQueueState.fromQueue(input);
    input.clear();
    // Move across enough items to trigger the large-queue index.
    for (var i = 30; i < 59; i++) {
      expect(state.nextItem('s$i'), same(songs[i + 1]));
    }
    expect(state.previousItem('s2'), same(songs[1]));
    final shuffled = state.withShuffleEnabled(true, currentId: 's5', random: Random(42));
    expect(shuffled.queue.first, same(songs[5]));
    final restored = shuffled.withShuffleEnabled(false);
    expect(restored.nextItem('s2'), same(songs[3]));
    final updated = restored.removeItemById('s2').appendToQueue([song(61)]);
    expect(updated.nextItem('s2')?.id, 's61');
    expect(updated.previousItem('s2')?.id, 's59');
    expect(state.nextItem('s2'), same(songs[3]));
  });

  test('caller-owned lists can change without invalidating previous display snapshots', () {
    final source = [...songs];
    final extras = [song(80)];
    final state = PlaybackQueueState(queue: source, nextUpQueue: extras);
    final display = state.queueForDisplay('s2', wrapAround: true);
    expect(state.previousItem('s2')?.id, 's1');
    source.removeAt(1);
    extras.clear();
    expect(state.previousItem('s2')?.id, 's0');
    expect(display[1].id, 's80');
    expect(display.last.id, 's1');
  });

  test('temporary queue, wrapped tail and prefetch follow the anchor across transitions', () {
    final state = PlaybackQueueState.fromQueue(songs, initialItemId: 's58').addToNextUp([song(70), song(71)]);
    final playing = state.nextTransition('s58')!.state;
    final pending = playing.nextTransition('s70')!.state;
    expect([state.prefetchCount, playing.prefetchCount, pending.prefetchCount], [3, 2, 1]);
    for (final queue in [state, playing, pending, pending.clearNextUp(), state.copyWith(mainQueueCurrentId: 'x')]) {
      expect(queue.prefetchCount, queue.queueAheadForPrefetch().length);
    }
    final full = state.queueForDisplay('s58', wrapAround: true);
    final (temporary, existing) = queueSections(full, state.nextUpCountInDisplay('s58')!);
    expect(full.first.id, 's58');
    expect(temporary.map((item) => item.id), ['s70', 's71']);
    expect(existing, [songs[59], ...songs.take(58)]);
    expect(playing.queueForDisplay('s70', wrapAround: true).map((item) => item.id), ['s70', 's71', 's59']);
    expect(state.queueForDisplay(null, wrapAround: false), [...state.nextUpQueue, ...songs]);
    expect(state.queueForDisplay('missing', wrapAround: false), [...state.nextUpQueue, songs.last]);
    expect(queueSections([], 0).$1, isEmpty);
    expect(queueSections(songs, 100).$2, isEmpty);
  });
}
