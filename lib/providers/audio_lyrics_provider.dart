import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';

final audioLyricsProvider = StateNotifierProvider<AudioLyricsNotifier, AudioLyricsState>((ref) {
  ref.watch(
    userProvider.select(
      (user) => (user?.id, user?.credentials, user?.policy?.isDisabled, user?.policy?.enableMediaPlayback),
    ),
  );
  ref.watch(serverUrlProvider);
  ref.onAccountReset(ref.invalidateSelf);
  return AudioLyricsNotifier(ref);
});

/// Only a visible lyrics surface needs more than whole-second progress. The
/// renderer already emits precise positions, including seeks while paused.
final audioLyricsClockProvider = Provider.autoDispose<void>((ref) {
  final id = ref.watch(audioLyricsProvider.select((s) => s.hasLyrics ? s.itemId : null));
  if (id == null || ref.watch(playBackModel.select((m) => m?.item.id)) != id) return;
  final player = ref.watch(videoPlayerProvider);
  final lyrics = ref.read(audioLyricsProvider.notifier);
  StreamSubscription<Duration>? positions;
  void attach() {
    positions ??= player.stateStream.map((s) => s.position).distinct().listen((position) {
      if (ref.mounted) lyrics.updatePosition(position);
    });
  }

  void detach() {
    positions?.cancel();
    positions = null;
  }

  ref.onCancel(detach);
  ref.onResume(attach);
  ref.onDispose(detach);
  attach();
});

class AudioLyricsState {
  final String? itemId;
  final List<SyncedLyricLine> rawLines;
  final List<SyncedLyricLine> lines;
  final Duration? trackDuration;
  final int activeLineIndex;
  final bool loading;
  final bool autoFollow;

  AudioLyricsState({
    this.itemId,
    List<SyncedLyricLine> rawLines = const [],
    this.trackDuration,
    this.activeLineIndex = -1,
    this.loading = false,
    this.autoFollow = true,
  })  : rawLines = List.unmodifiable(rawLines),
        lines = List.unmodifiable(AudioLyricsTimelineBuilder.injectInstrumentalGaps(rawLines, trackDuration: trackDuration));

  // The timeline belongs to the track, not the playback clock. Highlighting
  // a new line or scrolling manually should not sort the whole song again.
  AudioLyricsState._withProgress(AudioLyricsState previous, this.itemId, this.activeLineIndex, this.loading, this.autoFollow)
      : rawLines = previous.rawLines,
        trackDuration = previous.trackDuration,
        lines = previous.lines;

  bool get hasLyrics => rawLines.isNotEmpty;

  AudioLyricsState copyWith({
    String? itemId,
    List<SyncedLyricLine>? rawLines,
    Duration? trackDuration,
    int? activeLineIndex,
    bool? loading,
    bool? autoFollow,
  }) {
    if (rawLines == null && trackDuration == null) {
      return AudioLyricsState._withProgress(this, itemId ?? this.itemId, activeLineIndex ?? this.activeLineIndex,
          loading ?? this.loading, autoFollow ?? this.autoFollow);
    }
    return AudioLyricsState(
      itemId: itemId ?? this.itemId,
      rawLines: rawLines ?? this.rawLines,
      trackDuration: trackDuration ?? this.trackDuration,
      activeLineIndex: activeLineIndex ?? this.activeLineIndex,
      loading: loading ?? this.loading,
      autoFollow: autoFollow ?? this.autoFollow,
    );
  }

  @override
  String toString() {
    return 'AudioLyricsState(itemId: $itemId, lines: ${lines.length}, activeLineIndex: $activeLineIndex, loading: $loading, autoFollow: $autoFollow)';
  }
}

class SyncedLyricLine {
  final String text;
  final Duration start;
  final bool isInstrumentalGap;

  const SyncedLyricLine({
    required this.text,
    required this.start,
    this.isInstrumentalGap = false,
  });
}

class AudioLyricsTimelineBuilder {
  static const Duration instrumentalGapThreshold = Duration(seconds: 10);

  static bool isSyncedLyricPayload(LyricDto? body) {
    if (body == null) {
      return false;
    }

    if (body.metadata?.isSynced == true) {
      return true;
    }

    final rawLines = body.lyrics ?? const <LyricLine>[];
    return rawLines.any((line) => (line.start ?? 0) > 0 && (line.text ?? '').trim().isNotEmpty);
  }

  static List<SyncedLyricLine> parseSyncedLines(LyricDto? body) {
    if (!isSyncedLyricPayload(body)) {
      return const <SyncedLyricLine>[];
    }

    return _parseLines(
      body?.lyrics ?? const <LyricLine>[],
      offsetMs: body?.metadata?.offset ?? 0,
    );
  }

  static List<SyncedLyricLine> _parseLines(
    List<LyricLine> lines, {
    required int offsetMs,
  }) {
    final parsed = lines
        .map(
          (line) => SyncedLyricLine(
            text: (line.text ?? '').trim(),
            start: _parseLyricStart(line.start, offsetMs),
          ),
        )
        .where((line) => line.text.isNotEmpty)
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    return parsed;
  }

  static Duration _parseLyricStart(int? value, int offsetMs) {
    if (value == null || value <= 0) {
      return Duration.zero;
    }

    final base = value > 10000000 ? Duration(microseconds: value ~/ 10) : Duration(milliseconds: value);
    final adjusted = base + Duration(milliseconds: offsetMs);
    return adjusted.isNegative ? Duration.zero : adjusted;
  }

  static List<SyncedLyricLine> injectInstrumentalGaps(
    List<SyncedLyricLine> lyrics, {
    Duration? trackDuration,
  }) {
    if (lyrics.isEmpty) {
      return const <SyncedLyricLine>[];
    }

    final sourceLyrics = lyrics.where((line) => !line.isInstrumentalGap).toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    if (sourceLyrics.isEmpty) {
      return const <SyncedLyricLine>[];
    }

    final timeline = <SyncedLyricLine>[];
    final first = sourceLyrics.first;

    if (first.start > instrumentalGapThreshold) {
      _addGapMarkers(
        timeline,
        from: Duration.zero,
        to: first.start,
        includeStart: true,
      );
    }

    for (var i = 0; i < sourceLyrics.length; i++) {
      final current = sourceLyrics[i];
      timeline.add(current);

      if (i + 1 >= sourceLyrics.length) {
        break;
      }

      final next = sourceLyrics[i + 1];
      _addGapMarkers(
        timeline,
        from: current.start,
        to: next.start,
      );
    }

    final lastLyric = sourceLyrics.last;
    if (trackDuration != null) {
      _addGapMarkers(
        timeline,
        from: lastLyric.start,
        to: trackDuration,
      );
    }

    timeline.sort((a, b) => a.start.compareTo(b.start));
    return timeline;
  }

  static void _addGapMarkers(
    List<SyncedLyricLine> timeline, {
    required Duration from,
    required Duration to,
    bool includeStart = false,
  }) {
    final gap = to - from;
    if (gap <= instrumentalGapThreshold) {
      return;
    }

    if (includeStart) {
      timeline.add(
        const SyncedLyricLine(
          text: '',
          start: Duration.zero,
          isInstrumentalGap: true,
        ),
      );
      return;
    }

    timeline.add(
      SyncedLyricLine(
        text: '',
        start: from + instrumentalGapThreshold,
        isInstrumentalGap: true,
      ),
    );
  }
}

class AudioLyricsNotifier extends StateNotifier<AudioLyricsState> {
  AudioLyricsNotifier(this.ref) : super(AudioLyricsState());

  final Ref ref;

  // Playback and the preview share raw lines. Keep duration and cursor per track.
  int _generation = 0;
  final _cache = <String, Future<List<SyncedLyricLine>?>>{};

  Future<List<SyncedLyricLine>?> _readLines(String id) async {
    try {
      final response = await ref.read(jellyApiProvider).audioItemIdLyricsGet(itemId: id);
      if (!mounted || !ref.mounted) return null;
      // Missing downloads and tracks with no lyrics use the same empty view.
      if (response.statusCode == 404) return const [];
      if (!response.isSuccessful) return null;
      return AudioLyricsTimelineBuilder.parseSyncedLines(response.body);
    } catch (_) {
      // This optional request must not interrupt playback or expose server errors.
      return null;
    }
  }

  Future<AudioLyricsState?> preview(String id, Duration? duration) async {
    if (!mounted || !ref.mounted || id.isEmpty) return null;
    if (state.itemId == id && state.hasLyrics) return state;
    final request = _cache.remove(id) ?? _readLines(id);
    if (_cache.length >= 16) _cache.remove(_cache.keys.first);
    _cache[id] = request;
    final lines = await request;
    if (!mounted || !ref.mounted) return null;
    if ((lines == null || lines.isEmpty || lines.length > 4096) && identical(request, _cache[id])) _cache.remove(id);
    return lines == null ? null : AudioLyricsState(itemId: id, rawLines: lines, trackDuration: duration);
  }

  Future<void> loadForTrack(String? itemId) async {
    if (itemId == null || itemId.isEmpty) return clear();
    if (state.itemId == itemId && (state.loading || state.hasLyrics)) return;
    final duration = ref.read(playBackModel)?.item.overview.runTime;
    final generation = ++_generation;
    state = AudioLyricsState(itemId: itemId, trackDuration: duration, loading: true);
    final track = await preview(itemId, duration);
    if (!mounted || !ref.mounted || generation != _generation) return;
    state = track == null
        ? state.copyWith(loading: false)
        : track.copyWith(
            autoFollow: state.autoFollow,
            activeLineIndex: _findActiveIndex(ref.read(mediaPlaybackProvider).position, track.lines),
          );
  }

  void updatePosition(Duration position) {
    if (!state.hasLyrics) {
      return;
    }

    final nextActive = _findActiveIndex(position, state.lines);
    if (nextActive == state.activeLineIndex) {
      return;
    }

    state = state.copyWith(activeLineIndex: nextActive);
  }

  void detachSync() {
    if (!state.autoFollow) {
      return;
    }

    state = state.copyWith(autoFollow: false);
  }

  void returnToSync() {
    if (state.autoFollow) {
      return;
    }

    state = state.copyWith(autoFollow: true);
  }

  void clear() {
    _generation++;
    state = AudioLyricsState();
  }

  Future<void> seekToLine(SyncedLyricLine line) async {
    final timeline = state.lines;
    await ref.read(videoPlayerProvider).seek(line.start);
    if (mounted && identical(timeline, state.lines)) updatePosition(line.start);
  }

  int _findActiveIndex(Duration position, List<SyncedLyricLine> lines) {
    // Upper bound preserves the last matching entry at identical timestamps.
    var low = 0;
    var high = lines.length;
    while (low < high) {
      final mid = low + ((high - low) >> 1);
      if (lines[mid].start <= position) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }
}
