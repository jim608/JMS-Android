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
    if (nextUpQueue.isEmpty) return this;
    return copyWith(nextUpQueue: const []);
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
    final nextUpIdx = nextUpQueue.indexWhere((e) => e.id == itemId);
    if (nextUpIdx >= 0) {
      return copyWith(nextUpQueue: _Queue(List.of(nextUpQueue)..removeAt(nextUpIdx)));
    }
    final queueIdx = _index(itemId);
    if (queueIdx < 0) return this;
    final newQueue = List<ItemBaseModel>.from(queue)..removeAt(queueIdx);
    final newOriginal = List<ItemBaseModel>.from(originalQueue)..removeWhere((e) => e.id == itemId);
    if (newQueue.isEmpty) {
      return copyWith(queue: const [], originalQueue: const []);
    }
    return copyWith(queue: _Queue(newQueue), originalQueue: _Queue(newOriginal));
  }

  PlaybackQueueState reorderSection(AudioQueueSection section, int oldIndex, int newIndex) {
    if (section != AudioQueueSection.nextUp || nextUpQueue.length <= 1) return this;
    final updated = List<ItemBaseModel>.from(nextUpQueue)..moveInPlace(oldIndex, newIndex);
    return copyWith(nextUpQueue: _Queue(updated));
  }

  PlaybackQueueState removeSectionItem(AudioQueueSection section, int sectionIndex) {
    if (section == AudioQueueSection.nextUp) {
      if (sectionIndex < 0 || sectionIndex >= nextUpQueue.length) return this;
      return copyWith(nextUpQueue: _Queue(List.of(nextUpQueue)..removeAt(sectionIndex)));
    }
    if (sectionIndex < 0 || sectionIndex >= queue.length) return this;
    return removeItemById(queue[sectionIndex].id);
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
