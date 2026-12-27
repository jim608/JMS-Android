import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/services/playback/opening_chapter.dart';

typedef _SegmentKey = (MediaSegmentType, Duration, Duration);

/// One decision for a server segment or a chapter prompt. Callers route its seek through
/// the normal player/SyncPlay seek path; this policy never seeks a player.
class SegmentSkipDecision {
  const SegmentSkipDecision({required this.segment, required this.autoSkip});

  final MediaSegment segment;
  final bool autoSkip;
}

/// Tracks skip attempts for one playback occurrence, independent of UI rebuilds.
///
/// Both legacy automatic modes are once-per-occurrence. A manual replay or a
/// setting changed while inside a segment offers a prompt instead of seeking
/// immediately. A fresh playback id resets these decisions.
class SegmentSkipPolicy {
  Object? _playbackId;
  List<MediaSegment> _segments = const [];
  Map<MediaSegmentType, SegmentSkip> _previousModes = const {};
  final Set<_SegmentKey> _attempted = {};
  final Set<_SegmentKey> _dismissed = {};
  final Set<_SegmentKey> _manualReplay = {};
  final List<(Duration, Duration)> _manualSeekRanges = [];

  void reset([Object? playbackId]) {
    _playbackId = playbackId;
    _segments = const [];
    _previousModes = const {};
    _attempted.clear();
    _dismissed.clear();
    _manualReplay.clear();
    _manualSeekRanges.clear();
  }

  SegmentSkipDecision? evaluate({
    required Object playbackId,
    required Iterable<MediaSegment> segments,
    List<Chapter>? chapters,
    required Duration position,
    required Duration duration,
    required Map<MediaSegmentType, SegmentSkip> modes,
    required bool playing,
    required bool canAutoSkip,
  }) {
    if (_playbackId == null) {
      _playbackId = playbackId;
    } else if (playbackId != _playbackId) {
      reset(playbackId);
    }
    _segments = validSegments(segments, duration: duration, chapters: chapters);
    final currentModes = {
      for (final type in MediaSegmentType.values) type: modes[type] ?? SegmentSkip.askToSkip,
    };
    for (final segment in _segments) {
      _applyManualReplay(segment);
      if (segment.inRange(position) &&
          _previousModes.containsKey(segment.type) &&
          _previousModes[segment.type] != currentModes[segment.type]) {
        _manualReplay.add(_key(segment));
      }
    }
    _previousModes = currentModes;

    for (final segment in _segments) {
      if (!segment.inRange(position)) continue;
      final key = _key(segment);
      final mode = modes[segment.type] ?? SegmentSkip.askToSkip;
      if (mode == SegmentSkip.none || _dismissed.contains(key) || _attempted.contains(key)) continue;

      final automatic = segment.explicitBounds && (mode == SegmentSkip.skip || mode == SegmentSkip.skipOnce);
      if (automatic && !canAutoSkip) _manualReplay.add(key);
      if (automatic && playing && canAutoSkip && !_manualReplay.contains(key)) {
        // Reserve before returning, so duplicate position notifications and
        // rebuilds cannot schedule a second seek while the first is pending.
        _attempted.add(key);
        return SegmentSkipDecision(segment: segment, autoSkip: true);
      }
      return SegmentSkipDecision(segment: segment, autoSkip: false);
    }
    return null;
  }

  /// A position-only update inside the same range cannot change the prompt.
  /// Playback status, duration, item and settings changes are handled separately.
  bool changesSegment(Duration before, Duration after) {
    if (before == after) return false;
    for (final segment in _segments) {
      if (segment.start > before && segment.start > after) break;
      if (segment.inRange(before) != segment.inRange(after)) return true;
    }
    return false;
  }

  /// Inform the policy before an intentional user seek, including chapter taps.
  /// Rewinding across a segment means the user may be replaying that material.
  void manualSeek(Duration from, Duration to) {
    if (to < from) {
      _rememberManualReplay(to, from);
    } else {
      _rememberManualReplay(from, from);
      _rememberManualReplay(to, to);
    }
    for (final segment in _segments) {
      _applyManualReplay(segment);
    }
  }

  // Metadata and duration may arrive after a manual seek. Retain exact replay
  // intervals until this occurrence ends, merging overlaps rather than storing
  // position notifications or guessing when a user intended a replay.
  void _rememberManualReplay(Duration start, Duration end) {
    for (var i = _manualSeekRanges.length - 1; i >= 0; i--) {
      final range = _manualSeekRanges[i];
      if (range.$2 < start || range.$1 > end) continue;
      if (range.$1 < start) start = range.$1;
      if (range.$2 > end) end = range.$2;
      _manualSeekRanges.removeAt(i);
    }
    _manualSeekRanges.add((start, end));
  }

  void _applyManualReplay(MediaSegment segment) {
    for (final range in _manualSeekRanges) {
      if (range.$1 < segment.end && range.$2 >= segment.start) {
        _manualReplay.add(_key(segment));
        return;
      }
    }
  }

  void markSkipped(MediaSegment segment) => _attempted.add(_key(segment));

  /// Dismissal lasts until the next playback occurrence, including after seeks
  /// or mode changes. It must never turn into a deferred automatic skip.
  void cancel(MediaSegment segment) => _dismissed.add(_key(segment));

  static _SegmentKey _key(MediaSegment segment) => (segment.type, segment.start, segment.end);

  /// Never trust cached segments without explicit bounds. Only a fresh pair
  /// of chapter timestamps can supply a separate, prompt-only fallback.
  static List<MediaSegment> validSegments(Iterable<MediaSegment> segments,
      {required Duration duration, List<Chapter>? chapters}) {
    if (duration <= Duration.zero) return const [];
    final unique = <_SegmentKey, MediaSegment>{};
    for (final segment in segments) {
      if (!segment.explicitBounds ||
          segment.type == MediaSegmentType.unknown ||
          segment.start < Duration.zero ||
          segment.end <= segment.start ||
          segment.end > duration) {
        continue;
      }
      unique.putIfAbsent(_key(segment), () => segment);
    }
    if (!unique.values.any((segment) => segment.type == MediaSegmentType.intro)) {
      final opening = OpeningChapter.find(chapters);
      if (opening != null &&
          opening.end < duration &&
          !unique.values.any((other) => opening.start < other.end && other.start < opening.end)) {
        unique[_key(opening)] = opening;
      }
    }
    if (unique.isEmpty) return const [];
    final sorted = unique.values.toList()..sort((a, b) => a.start.compareTo(b.start));
    final valid = <MediaSegment>[];
    var furthestEnd = Duration.zero;
    // In start order, a range must clear every earlier end and only the
    // nearest later start. Touching endpoints are valid, overlaps reject both.
    for (var i = 0; i < sorted.length; i++) {
      final segment = sorted[i];
      if (segment.start >= furthestEnd && (i + 1 == sorted.length || segment.end <= sorted[i + 1].start)) {
        valid.add(segment);
      }
      if (segment.end > furthestEnd) furthestEnd = segment.end;
    }
    return valid;
  }
}
