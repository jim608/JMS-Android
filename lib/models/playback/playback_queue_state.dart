import 'dart:collection';
import 'dart:math' show Random;

import 'package:collection/collection.dart' show CombinedListView, ListExtensions;

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/util/list_extensions.dart';

enum AudioQueueSection {
  nextUp,
  existing,
}

// Only owned snapshots can cache positions. A caller can pass a mutable
// list to the public constructor, which must continue to see later edits.
class _Queue extends UnmodifiableListView<ItemBaseModel> {
  _Queue(this._items) : super(_items);
  final List<ItemBaseModel> _items;

  // Most queries repeat the current track. Building a full index costs
  // several scans, so defer it until the player has done that much work.
  String? _lastId;
  int _lastIndex = -1;
  int _scanned = 0;

  int indexOfId(String id) {
    if (id == _lastId) return _lastIndex;
    if (length >= 32 && _scanned >= 8 * length) return _positions[id] ?? -1;
    _lastId = id;
    _lastIndex = _items.indexWhere((item) => item.id == id);
    _scanned += _lastIndex < 0 ? length : _lastIndex + 1;
    return _lastIndex;
  }

  // In a playlist with duplicates, indexWhere returns the first occurrence.
  late final _positions = {for (var i = length - 1; i >= 0; i--) _items[i].id: i};
}

// The current item always precedes the temporary queue in the display.
(List<ItemBaseModel>, List<ItemBaseModel>) queueSections(List<ItemBaseModel> items, int count) {
  if (items.isEmpty) return (const [], const []);
  final end = (1 + count).clamp(1, items.length);
  return (items.slice(1, end), items.slice(end));
}

class PlaybackQueueState {
  final List<ItemBaseModel> queue;
  final List<ItemBaseModel> originalQueue;
  final List<ItemBaseModel> nextUpQueue;
  final bool shuffleEnabled;
  final AudioRepeatMode repeatMode;
  final String? mainQueueCurrentId;
  final bool playingFromNextUp;

  /// Set only when a rewatch starts with the series' ordered episode list.
  /// Library selections, playlists and ordinary queues never own its cursor.
  final String? rewatchSeriesId;

  const PlaybackQueueState({
    this.queue = const [],
    this.originalQueue = const [],
    this.nextUpQueue = const [],
    this.shuffleEnabled = false,
    this.repeatMode = AudioRepeatMode.off,
    this.mainQueueCurrentId,
    this.playingFromNextUp = false,
    this.rewatchSeriesId,
  });

  factory PlaybackQueueState.fromQueue(
    List<ItemBaseModel> queue, {
    String? initialItemId,
    String? rewatchSeriesId,
    bool shuffleEnabled = false,
    AudioRepeatMode repeatMode = AudioRepeatMode.off,
    Random? random,
  }) {
    if (queue.isEmpty) {
      return PlaybackQueueState(shuffleEnabled: shuffleEnabled, repeatMode: repeatMode);
    }
    final original = _Queue(List.of(queue, growable: false));
    final effective = shuffleEnabled ? _shuffled(queue, initialItemId, random ?? Random()) : original;
    return PlaybackQueueState(
      queue: effective,
      originalQueue: original,
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
      mainQueueCurrentId: initialItemId,
      rewatchSeriesId: rewatchSeriesId,
    );
  }

  static List<ItemBaseModel> _shuffled(
    List<ItemBaseModel> items,
    String? anchorId,
    Random random,
  ) {
    final anchorIdx = anchorId != null ? items.indexWhere((e) => e.id == anchorId) : -1;
    final anchor = anchorIdx >= 0 ? items[anchorIdx] : items.first;
    final rest = List<ItemBaseModel>.from(items)..remove(anchor);
    rest.shuffle(random);
    return _Queue([anchor, ...rest]);
  }

  bool get ownsQueue => queue is _Queue;

  int _index(String id) {
    final items = queue;
    if (items is _Queue) return items.indexOfId(id);
    return items.indexWhere((item) => item.id == id);
  }

  ItemBaseModel? _nextInQueue(String currentPlayingId) {
    if (queue.isEmpty) return null;
    final anchorId = mainQueueCurrentId ?? currentPlayingId;
    final idx = _index(anchorId);
    if (idx < 0) return repeatMode == AudioRepeatMode.all ? queue.first : null;
    if (idx + 1 < queue.length) return queue[idx + 1];
    if (repeatMode == AudioRepeatMode.all) return queue.first;
    return null;
  }

  ItemBaseModel? nextItem(String currentPlayingId) {
    if (playingFromNextUp) {
      final nextUpIdx = nextUpQueue.indexWhere((e) => e.id == currentPlayingId);
      if (nextUpIdx >= 0 && nextUpIdx + 1 < nextUpQueue.length) {
        return nextUpQueue[nextUpIdx + 1];
      }
      return _nextInQueue(currentPlayingId);
    }
    if (nextUpQueue.isNotEmpty) return nextUpQueue.first;
    return _nextInQueue(currentPlayingId);
  }

  ItemBaseModel? previousItem(String currentPlayingId) {
    if (queue.isEmpty || playingFromNextUp) return null;
    final idx = _index(currentPlayingId);
    if (idx > 0) return queue[idx - 1];
    if (repeatMode == AudioRepeatMode.all) return queue.last;
    return null;
  }

  List<ItemBaseModel> _remainingNextUpQueue() {
    if (!playingFromNextUp || nextUpQueue.isEmpty) return nextUpQueue;
    return _Queue(nextUpQueue.sublist(1));
  }

  int get _afterAnchor {
    final id = mainQueueCurrentId;
    final idx = id == null ? -1 : _index(id);
    return idx < 0 ? queue.length : idx + 1;
  }

  int get _remainingCount => nextUpQueue.length - (playingFromNextUp && nextUpQueue.isNotEmpty ? 1 : 0);

  int get prefetchCount => _remainingCount + queue.length - _afterAnchor;

  ({ItemBaseModel item, PlaybackQueueState state})? nextTransition(String currentPlayingId) {
    final item = nextItem(currentPlayingId);
    if (item == null) return null;
    return (
      item: item,
      state: advanceTo(
        fromId: currentPlayingId,
        toId: item.id,
        fromNextUp: playingFromNextUp,
      ),
    );
  }

  ({ItemBaseModel item, PlaybackQueueState state})? previousTransition(String currentPlayingId) {
    final item = previousItem(currentPlayingId);
    if (item == null) return null;
    return (
      item: item,
      state: advanceTo(fromId: null, toId: item.id),
    );
  }

  PlaybackQueueState advanceFromCurrentTo(String currentPlayingId, String toId) {
    return advanceTo(
      fromId: currentPlayingId,
      toId: toId,
      fromNextUp: playingFromNextUp,
    );
  }

  PlaybackQueueState advanceTo({required String? fromId, required String toId, bool fromNextUp = false}) {
    var state = this;
    String? newMainQueueCurrentId = state.mainQueueCurrentId;

    if (fromId != null) {
      if (fromNextUp) {
        final fromNextUpIdx = state.nextUpQueue.indexWhere((e) => e.id == fromId);
        if (fromNextUpIdx >= 0) {
          state = state.copyWith(
            nextUpQueue: _Queue(List.of(state.nextUpQueue)..removeAt(fromNextUpIdx)),
          );
        }
      } else if (state._index(fromId) >= 0) {
        newMainQueueCurrentId = fromId;
      }
    }

    final goingToNextUp = state.nextUpQueue.isNotEmpty && state.nextUpQueue.first.id == toId;
    if (!goingToNextUp && state._index(toId) >= 0) {
      newMainQueueCurrentId = toId;
    }

    return state.copyWith(
      mainQueueCurrentId: newMainQueueCurrentId,
      playingFromNextUp: goingToNextUp,
    );
  }

  PlaybackQueueState addToNextUp(List<ItemBaseModel> items) {
    if (items.isEmpty) return this;
    return copyWith(nextUpQueue: _Queue([...nextUpQueue, ...items]));
  }

  PlaybackQueueState appendToQueue(List<ItemBaseModel> items, {Random? random}) {
    if (items.isEmpty) return this;

    final existingIds = {
      ...queue.map((item) => item.id),
      ...nextUpQueue.map((item) => item.id),
    };
    final uniqueItems = items.where((item) => !existingIds.contains(item.id)).toList();
    if (uniqueItems.isEmpty) return this;

    final original = _Queue([...originalQueue, ...uniqueItems]);
    if (shuffleEnabled) uniqueItems.shuffle(random);
    return copyWith(
      queue: !shuffleEnabled && identical(queue, originalQueue) ? original : _Queue([...queue, ...uniqueItems]),
      originalQueue: original,
    );
  }

  PlaybackQueueState clearNextUp() {
    if (_remainingCount == 0) return this;
    return copyWith(nextUpQueue: playingFromNextUp ? _Queue([nextUpQueue.first]) : const []);
  }

  PlaybackQueueState jumpToItem(String itemId) {
    final nextUpIdx = nextUpQueue.indexWhere((e) => e.id == itemId);
    if (nextUpIdx >= 0) {
      return copyWith(
        nextUpQueue: _Queue(nextUpQueue.sublist(nextUpIdx)),
        playingFromNextUp: true,
      );
    }

    return copyWith(
      nextUpQueue: _remainingNextUpQueue(),
      mainQueueCurrentId: itemId,
      playingFromNextUp: false,
    );
  }

  List<ItemBaseModel> queueAheadForPrefetch() {
    return [
      ..._remainingNextUpQueue(),
      ...queue.skip(_afterAnchor),
    ];
  }

  PlaybackQueueState withRepeatMode(AudioRepeatMode mode) => copyWith(repeatMode: mode);

  PlaybackQueueState withShuffleEnabled(bool enabled, {String? currentId, Random? random}) {
    if (shuffleEnabled == enabled) return this;
    if (!enabled) {
      return copyWith(shuffleEnabled: false, queue: originalQueue);
    }
    final base = originalQueue.isNotEmpty ? originalQueue : queue;
    return copyWith(
      shuffleEnabled: true,
      queue: _shuffled(base, currentId, random ?? Random()),
      originalQueue: base is _Queue ? base : _Queue(List.of(base)),
    );
  }

  PlaybackQueueState removeItemById(String itemId) {
    final main = _index(itemId);
    if (playingFromNextUp || mainQueueCurrentId != itemId) {
      final index = nextUpQueue.indexWhere((item) => item.id == itemId);
      if (index >= 0) return copyWith(nextUpQueue: _Queue(List.of(nextUpQueue)..removeAt(index)));
    }
    return main < 0 ? this : _removeMain(main);
  }

  PlaybackQueueState _removeMain(int index) {
    final remaining = _Queue(List.of(queue)..removeAt(index));
    if (!shuffleEnabled) return copyWith(queue: remaining, originalQueue: remaining);

    // The two orders share item instances. Never erase another playlist entry
    // just because Jellyfin uses the same media ID for both occurrences.
    final target = queue[index];
    var original = originalQueue.indexWhere((item) => identical(item, target));
    if (original < 0) {
      original = originalQueue.indexWhere((item) => item.id == target.id && item.playlistId == target.playlistId);
    }
    return copyWith(
      queue: remaining,
      originalQueue: original < 0 ? originalQueue : _Queue(List.of(originalQueue)..removeAt(original)),
    );
  }

  // Only rows *after* the playing item belong to an editable section. The
  // existing section can continue at index zero when repeat-all is active.
  (int, int) _sectionRange(AudioQueueSection section, String? currentId, bool? wrapAround) {
    if (section == AudioQueueSection.nextUp) return (nextUpQueue.length - _remainingCount, _remainingCount);
    final playing = currentId ?? mainQueueCurrentId;
    if (playing == null) return (0, queue.length);
    final position = playingFromNextUp ? -1 : _index(playing);
    final start = position < 0 ? _afterAnchor : position + 1;
    final wrap = wrapAround ?? repeatMode == AudioRepeatMode.all;
    return (start, wrap && position >= 0 ? queue.length - 1 : queue.length - start);
  }

  PlaybackQueueState reorderSection(
    AudioQueueSection section,
    int oldIndex,
    int newIndex, {
    String? currentId,
    bool? wrapAround,
  }) {
    final (start, count) = _sectionRange(section, currentId, wrapAround);
    if (oldIndex == newIndex || oldIndex < 0 || newIndex < 0 || oldIndex >= count || newIndex >= count) return this;
    if (section == AudioQueueSection.nextUp) {
      return copyWith(nextUpQueue: _Queue(List.of(nextUpQueue)..moveInPlace(start + oldIndex, start + newIndex)));
    }
    final updated = List.of(queue);
    int slot(int index) => (start + index) % queue.length;
    final step = oldIndex < newIndex ? 1 : -1;
    for (var i = oldIndex; i != newIndex; i += step) {
      updated[slot(i)] = queue[slot(i + step)];
    }
    updated[slot(newIndex)] = queue[slot(oldIndex)];
    final result = _Queue(updated);
    return copyWith(queue: result, originalQueue: shuffleEnabled ? originalQueue : result);
  }

  PlaybackQueueState removeSectionItem(
    AudioQueueSection section,
    int sectionIndex, {
    String? currentId,
    bool? wrapAround,
  }) {
    final (start, count) = _sectionRange(section, currentId, wrapAround);
    if (sectionIndex < 0 || sectionIndex >= count) return this;
    final index = start + sectionIndex;
    if (section == AudioQueueSection.nextUp) {
      return copyWith(nextUpQueue: _Queue(List.of(nextUpQueue)..removeAt(index)));
    }
    return _removeMain(index % queue.length);
  }

  int? nextUpCountInDisplay(String? currentPlayingId) {
    final remainingNextUpCount = _remainingCount;
    return remainingNextUpCount == 0 ? null : remainingNextUpCount;
  }

  List<ItemBaseModel> queueForDisplay(String? currentPlayingId, {required bool wrapAround}) {
    if (queue.isEmpty && nextUpQueue.isEmpty) return const [];

    final fromNext = currentPlayingId != null && playingFromNextUp && nextUpQueue.isNotEmpty;
    final idx = currentPlayingId == null || fromNext ? -1 : _index(currentPlayingId);
    final start = currentPlayingId == null ? 0 : (idx >= 0 ? idx + 1 : _afterAnchor);
    // The dialog, full-screen and video queues need just the visible rows.
    // Only borrow our own immutable snapshots, never caller-owned lists.
    final main = queue is _Queue ? queue : List.of(queue);
    return CombinedListView([
      if (idx >= 0) [main[idx]],
      if (nextUpQueue.isNotEmpty) nextUpQueue is _Queue ? nextUpQueue : List.of(nextUpQueue),
      if (start < main.length) main.slice(start),
      if (wrapAround && idx > 0) main.slice(0, idx),
    ]);
  }

  PlaybackQueueState copyWith({
    List<ItemBaseModel>? queue,
    List<ItemBaseModel>? originalQueue,
    List<ItemBaseModel>? nextUpQueue,
    bool? shuffleEnabled,
    AudioRepeatMode? repeatMode,
    String? mainQueueCurrentId,
    bool? playingFromNextUp,
  }) {
    return PlaybackQueueState(
      queue: queue ?? this.queue,
      originalQueue: originalQueue ?? this.originalQueue,
      nextUpQueue: nextUpQueue ?? this.nextUpQueue,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      mainQueueCurrentId: mainQueueCurrentId ?? this.mainQueueCurrentId,
      playingFromNextUp: playingFromNextUp ?? this.playingFromNextUp,
      rewatchSeriesId: rewatchSeriesId,
    );
  }
}
