import 'dart:collection';
import 'dart:math' show Random;

import 'package:collection/collection.dart' show CombinedListView, ListExtensions;

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/util/list_extensions.dart';

enum AudioQueueSection { nextUp, existing }

// PlaylistItemId distinguishes multiple occurrences of one Jellyfin media ID.
bool _matchesEntry(ItemBaseModel item, String id, String? playlistId) =>
    item.id == id && (playlistId == null || playlistId.isEmpty || item.playlistId == playlistId);

// Use the local row instance to tell anonymous repeats apart. The Jellyfin
// identifiers and metadata stay intact, even for the same track added twice.
List<ItemBaseModel> _rows(List<ItemBaseModel> items, [Iterable<ItemBaseModel> occupied = const []]) {
  if (items.isEmpty || items.first is! AudioModel) return List.of(items, growable: false);
  final seen = Set<ItemBaseModel>.identity()..addAll(occupied);
  return [
    for (final item in items)
      if (item is AudioModel && !seen.add(item)) item.copyWith(id: item.id) else item,
  ];
}

// Only owned snapshots can cache positions. A caller can pass a mutable
// list to the public constructor, which must continue to see later edits.
class _Queue extends UnmodifiableListView<ItemBaseModel> {
  _Queue(this._items) : super(_items);
  final List<ItemBaseModel> _items;

  // Most queries repeat the current track. Building a full index costs
  // several scans, so defer it until the player has done that much work.
  String? _lastId, _lastEntry;
  int _lastIndex = -1;
  int _scanned = 0;

  int indexOfId(String id, String? entry) {
    if (id == _lastId && _lastEntry == entry) return _lastIndex;
    if (length >= 32 && _scanned >= 8 * length) {
      if (entry != null && entry.isNotEmpty) return _entries[(id, entry)] ?? -1;
      return _positions[id] ?? -1;
    }
    _lastId = id;
    _lastEntry = entry;
    _lastIndex = _items.indexWhere((item) => _matchesEntry(item, id, entry));
    _scanned += _lastIndex < 0 ? length : _lastIndex + 1;
    return _lastIndex;
  }

  // Allocated only if a lookup by media and playlist IDs matched a sibling.
  late final _rowsByIdentity = Map<ItemBaseModel, int>.identity()
    ..addEntries(_items.asMap().entries.map((entry) => MapEntry(entry.value, entry.key)));

  // In a playlist with duplicates, indexWhere returns the first occurrence.
  late final _positions = {for (var i = length - 1; i >= 0; i--) _items[i].id: i};
  late final _entries = {
    for (var i = length - 1; i >= 0; i--)
      if (_items[i].playlistId != null) (_items[i].id, _items[i].playlistId): i,
  };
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
  final String? mainQueueCurrentId, mainQueueEntryId;
  final ItemBaseModel? mainQueueOccurrence;
  ItemBaseModel? get currentOccurrence => playingFromNextUp ? nextUpQueue.firstOrNull : mainQueueOccurrence;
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
    this.mainQueueEntryId,
    this.mainQueueOccurrence,
    this.playingFromNextUp = false,
    this.rewatchSeriesId,
  });

  factory PlaybackQueueState.fromQueue(
    List<ItemBaseModel> queue, {
    String? initialItemId,
    String? initialPlaylistId,
    int? initialIndex,
    String? rewatchSeriesId,
    bool shuffleEnabled = false,
    AudioRepeatMode repeatMode = AudioRepeatMode.off,
    Random? random,
  }) {
    if (queue.isEmpty) {
      return PlaybackQueueState(shuffleEnabled: shuffleEnabled, repeatMode: repeatMode);
    }
    final original = _Queue(_rows(queue));
    final index =
        initialIndex ??
        (initialItemId == null || original.first is! AudioModel
            ? -1
            : original.indexOfId(initialItemId, initialPlaylistId));
    final occurrence = index < 0 ? null : original.elementAtOrNull(index);
    final effective = shuffleEnabled
        ? _shuffled(original, initialItemId, initialPlaylistId, occurrence, random ?? Random())
        : original;
    return PlaybackQueueState(
      queue: effective,
      originalQueue: original,
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
      mainQueueCurrentId: initialItemId,
      mainQueueEntryId: initialPlaylistId,
      mainQueueOccurrence: occurrence,
      rewatchSeriesId: rewatchSeriesId,
    );
  }

  static List<ItemBaseModel> _shuffled(
    List<ItemBaseModel> items,
    String? anchorId,
    String? entryId,
    ItemBaseModel? occurrence,
    Random random,
  ) {
    final anchorIdx = occurrence != null
        ? items.indexWhere((item) => identical(item, occurrence))
        : anchorId != null
        ? items.indexWhere((e) => _matchesEntry(e, anchorId, entryId))
        : -1;
    final rest = List<ItemBaseModel>.from(items);
    final anchor = rest.removeAt(anchorIdx < 0 ? 0 : anchorIdx);
    rest.shuffle(random);
    return _Queue([anchor, ...rest]);
  }

  bool get ownsQueue => queue is _Queue;

  int _index(String id, {String? playlistId}) {
    final items = queue;
    final entry = playlistId ?? (id == mainQueueCurrentId ? mainQueueEntryId : null);
    final index = items is _Queue
        ? items.indexOfId(id, entry)
        : items.indexWhere((item) => _matchesEntry(item, id, entry));
    final occurrence = mainQueueOccurrence;
    if (occurrence == null ||
        index < 0 ||
        identical(items[index], occurrence) ||
        !_matchesEntry(occurrence, id, entry)) {
      return index;
    }
    if (items is _Queue) return items._rowsByIdentity[occurrence] ?? index;
    final exact = items.indexWhere((item) => identical(item, occurrence));
    return exact < 0 ? index : exact;
  }

  int currentIndex(String id) => _index(id);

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
        playlistId: item.playlistId,
        occurrence: item,
        fromNextUp: playingFromNextUp,
      ),
    );
  }

  ({ItemBaseModel item, PlaybackQueueState state})? previousTransition(String currentPlayingId) {
    final item = previousItem(currentPlayingId);
    if (item == null) return null;
    return (item: item, state: advanceTo(fromId: null, toId: item.id, playlistId: item.playlistId, occurrence: item));
  }

  PlaybackQueueState advanceFromCurrentTo(
    String currentPlayingId,
    String toId, {
    String? playlistId,
    ItemBaseModel? occurrence,
  }) {
    return advanceTo(
      fromId: currentPlayingId,
      toId: toId,
      playlistId: playlistId,
      occurrence: occurrence,
      fromNextUp: playingFromNextUp,
    );
  }

  PlaybackQueueState advanceTo({
    required String? fromId,
    required String toId,
    String? playlistId,
    ItemBaseModel? occurrence,
    bool fromNextUp = false,
  }) {
    var state = this;
    var newMainQueueCurrentId = state.mainQueueCurrentId;
    var entry = state.mainQueueEntryId;
    var anchor = state.mainQueueOccurrence;

    if (fromId != null) {
      if (fromNextUp) {
        final fromNextUpIdx = state.nextUpQueue.indexWhere((e) => e.id == fromId);
        if (fromNextUpIdx >= 0) {
          state = state.copyWith(nextUpQueue: _Queue(List.of(state.nextUpQueue)..removeAt(fromNextUpIdx)));
        }
      } else if (state._index(fromId) >= 0 && newMainQueueCurrentId != fromId) {
        newMainQueueCurrentId = fromId;
        entry = null;
        anchor = null;
      }
    }

    final goingToNextUp =
        state.nextUpQueue.isNotEmpty &&
        (occurrence == null
            ? _matchesEntry(state.nextUpQueue.first, toId, playlistId)
            : identical(state.nextUpQueue.first, occurrence));
    if (!goingToNextUp && state._index(toId, playlistId: playlistId) >= 0) {
      newMainQueueCurrentId = toId;
      entry = playlistId;
      anchor = occurrence;
    }

    return state.copyWith(
      mainQueueCurrentId: newMainQueueCurrentId,
      mainQueueEntryId: entry,
      mainQueueOccurrence: anchor,
      playingFromNextUp: goingToNextUp,
    );
  }

  PlaybackQueueState addToNextUp(List<ItemBaseModel> items) {
    if (items.isEmpty) return this;
    final rows = _rows(items, queue.followedBy(nextUpQueue));
    return copyWith(nextUpQueue: _Queue([...nextUpQueue, ...rows]));
  }

  PlaybackQueueState appendToQueue(List<ItemBaseModel> items, {Random? random, bool playlist = false}) {
    if (items.isEmpty) return this;

    final existingIds = <String>{};
    final entries = <(String, String)>{};
    for (final source in [queue, nextUpQueue]) {
      for (final item in source) {
        existingIds.add(item.id);
        if (item.playlistId case final entry?) entries.add((item.id, entry));
      }
    }
    // A catalogue refill may overlap earlier pages. Repeated rows within a
    // page, and anonymous rows in an explicit playlist, are intentional.
    final fresh = items.where((item) {
      final entry = item.playlistId;
      return entry == null || entry.isEmpty
          ? playlist || !existingIds.contains(item.id)
          : entries.add((item.id, entry));
    }).toList();
    if (fresh.isEmpty) return this;
    final uniqueItems = _rows(fresh, playlist ? queue.followedBy(nextUpQueue) : const []);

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

  PlaybackQueueState jumpToItem(String itemId, {String? playlistId, ItemBaseModel? occurrence}) {
    final nextUpIdx = nextUpQueue.indexWhere(
      (e) => occurrence == null ? _matchesEntry(e, itemId, playlistId) : identical(e, occurrence),
    );
    if (nextUpIdx >= 0) {
      return copyWith(nextUpQueue: _Queue(nextUpQueue.sublist(nextUpIdx)), playingFromNextUp: true);
    }

    return copyWith(
      nextUpQueue: _remainingNextUpQueue(),
      mainQueueCurrentId: itemId,
      mainQueueEntryId: playlistId,
      mainQueueOccurrence: occurrence,
      playingFromNextUp: false,
    );
  }

  List<ItemBaseModel> queueAheadForPrefetch() {
    return [..._remainingNextUpQueue(), ...queue.skip(_afterAnchor)];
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
      queue: _shuffled(
        base,
        currentId,
        currentId == mainQueueCurrentId ? mainQueueEntryId : null,
        currentId == mainQueueCurrentId ? mainQueueOccurrence : null,
        random ?? Random(),
      ),
      originalQueue: base is _Queue ? base : _Queue(List.of(base)),
    );
  }

  PlaybackQueueState removeItemById(String itemId, {String? playlistId, ItemBaseModel? occurrence}) {
    if (occurrence != null) {
      final temporary = nextUpQueue.indexWhere((item) => identical(item, occurrence));
      if (temporary >= 0) return copyWith(nextUpQueue: _Queue(List.of(nextUpQueue)..removeAt(temporary)));
      final index = queue.indexWhere((item) => identical(item, occurrence));
      if (index >= 0) return _removeMain(index);
    }
    final main = _index(itemId, playlistId: playlistId);
    if (playingFromNextUp || mainQueueCurrentId != itemId || (playlistId != null && playlistId != mainQueueEntryId)) {
      final index = nextUpQueue.indexWhere((item) => _matchesEntry(item, itemId, playlistId));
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
    String? mainQueueEntryId,
    ItemBaseModel? mainQueueOccurrence,
    bool? playingFromNextUp,
  }) {
    return PlaybackQueueState(
      queue: queue ?? this.queue,
      originalQueue: originalQueue ?? this.originalQueue,
      nextUpQueue: nextUpQueue ?? this.nextUpQueue,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      mainQueueCurrentId: mainQueueCurrentId ?? this.mainQueueCurrentId,
      mainQueueEntryId: mainQueueCurrentId == null ? this.mainQueueEntryId : mainQueueEntryId,
      mainQueueOccurrence: mainQueueCurrentId == null ? this.mainQueueOccurrence : mainQueueOccurrence,
      playingFromNextUp: playingFromNextUp ?? this.playingFromNextUp,
      rewatchSeriesId: rewatchSeriesId,
    );
  }
}
