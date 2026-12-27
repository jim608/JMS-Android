import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';

void main() {
  ItemBaseModel song(int i) => AudioModel.fromBaseDto(BaseItemDto(id: 's$i', name: 'Song $i'), null);
  final songs = List.generate(60, song);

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
