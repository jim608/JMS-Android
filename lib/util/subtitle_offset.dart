import 'package:flutter/foundation.dart';

import 'package:jms/util/subtitle_offset_preference.dart';

class _TrackTiming {
  _TrackTiming(this.index, this.preference);
  final int index;
  final SubtitleOffsetPreference? preference;
  bool remembered = false;
  bool ready = false;
  Duration? firstPosition;
  Duration? firstOffset;
  double? slope;
  Duration? lastAdjustment;
}

/// Signed playback-local offsets: positive values show subtitles later.
class SubtitleOffsetController extends ChangeNotifier {
  SubtitleOffsetController({
    required Future<void> Function(String property, String value) write,
    Future<String> Function(String property)? read,
    Future<void> Function()? refresh,
    bool supportsSecondary = true,
  }) : _write = write,
       _read = read,
       _refresh = refresh,
       _supportsSecondary = supportsSecondary;

  static const step = Duration(milliseconds: 10);
  static const limit = subtitleOffsetLimit;

  bool _supportsSecondary;
  bool get supportsSecondary => _supportsSecondary;

  /// Called after capability discovery, before opening media. The controller
  /// also exists during init/dispose, before a native player can be queried.
  void setSecondarySupported(bool supported) {
    if (_closed || _supportsSecondary == supported) return;
    _supportsSecondary = supported;
    _secondaryEditRevision++;
    if (!supported) {
      _secondaryAvailable = false;
      _secondary = Duration.zero;
    }
    notifyListeners();
  }

  final Future<void> Function(String property, String value) _write;
  final Future<String> Function(String property)? _read;
  final Future<void> Function()? _refresh;
  Future<void> _tail = Future.value();
  int _generation = 0;
  int _pending = 0;
  Duration _primary = Duration.zero;
  Duration _secondary = Duration.zero;
  bool _failed = false;
  bool _primaryAvailable = false;
  bool _secondaryAvailable = false;
  bool _closed = false;
  int _primaryEditRevision = 0;
  int _secondaryEditRevision = 0;
  _TrackTiming? _primaryTrack;
  _TrackTiming? _secondaryTrack;

  _TrackTiming? _track(bool secondary) =>
      secondary ? _secondaryTrack : _primaryTrack;

  int? boundTrack({bool secondary = false}) {
    final track = _track(secondary);
    return (secondary ? secondaryAvailable : primaryAvailable) &&
            track?.ready == true
        ? track!.index
        : null;
  }

  bool canRemember({bool secondary = false}) =>
      (secondary ? secondaryAvailable : primaryAvailable) &&
      _track(secondary)?.preference != null;

  bool isRemembered({bool secondary = false}) =>
      _track(secondary)?.remembered == true;

  Future<bool> setRemembered(bool enabled, {bool secondary = false}) {
    final track = _track(secondary);
    final preference = track?.preference;
    if (!canRemember(secondary: secondary) ||
        track == null ||
        preference == null) {
      return Future.value(false);
    }
    return _enqueue(_generation, (current) async {
      final value = secondary ? _secondary : _primary;
      if (!await preference.write(enabled ? value : null)) {
        throw StateError('Could not save subtitle timing');
      }
      if (current()) track.remembered = enabled;
    }, stillSelected: () => identical(track, _track(secondary)));
  }

  /// Bind only confirmed tracks. Hiding subtitles for a clean screenshot can
  /// then restore the same track and its temporary correction until media ends.
  Future<bool> bindTrack(
    int index, {
    SubtitleOffsetPreference? preference,
    bool secondary = false,
  }) {
    if (_closed || (secondary && !supportsSecondary)) {
      return Future.value(false);
    }
    final previous = _track(secondary);
    if (previous != null &&
        previous.index == index &&
        previous.preference?.key == preference?.key &&
        previous.ready) {
      return Future.value(true);
    }
    final track = _TrackTiming(index, preference);
    if (secondary) {
      _secondaryTrack = track;
      _secondaryEditRevision++;
    } else {
      _primaryTrack = track;
      _primaryEditRevision++;
    }
    final needsReset =
        previous != null ||
        busy ||
        (secondary ? _secondary : _primary) != Duration.zero;
    return _enqueue(_generation, (current) async {
      final saved = preference?.read();
      track.remembered = saved != null;
      final value = saved ?? preference?.seriesOffset ?? Duration.zero;
      if (needsReset || value != Duration.zero) {
        await _applyOffset(value, secondary);
        if (!current()) return;
        if (secondary) {
          _secondary = value;
        } else {
          _primary = value;
        }
        await _refresh?.call();
      }
      if (current()) track.ready = true;
    }, stillSelected: () => identical(track, _track(secondary)));
  }

  Duration get primary => _primary;
  Duration get secondary => _secondary;
  bool get busy => _pending > 0;
  bool get failed => _failed;
  bool get primaryAvailable => _primaryAvailable;
  bool get secondaryAvailable => _secondaryAvailable;
  Future<void> get idle => _tail;

  /// Invalidates input drafts after media or channel availability changes, even
  /// when several notifications are coalesced into a single widget rebuild.
  int editRevision({bool secondary = false}) =>
      secondary ? _secondaryEditRevision : _primaryEditRevision;

  void setAvailable({required bool primary, required bool secondary}) {
    if (_closed) return;
    secondary = secondary && supportsSecondary;
    if (_primaryAvailable == primary && _secondaryAvailable == secondary) {
      return;
    }
    if (_primaryAvailable != primary) _primaryEditRevision++;
    if (_secondaryAvailable != secondary) _secondaryEditRevision++;
    _primaryAvailable = primary;
    _secondaryAvailable = secondary;
    notifyListeners();
  }

  bool hasAnchor({bool secondary = false}) =>
      _track(secondary)?.firstPosition != null;
  bool correcting({bool secondary = false}) => _track(secondary)?.slope != null;

  /// Both points use absolute media time. Correct only this playback of the
  /// bound track. A file or series preference stores a constant, never a slope.
  Future<bool> markLine(
    Duration position,
    Duration delay, {
    bool secondary = false,
  }) {
    final track = _track(secondary);
    if (track == null ||
        boundTrack(secondary: secondary) == null ||
        busy ||
        position.isNegative ||
        delay.abs() > limit) {
      return Future.value(false);
    }
    final start = track.firstPosition;
    final base = track.firstOffset;
    double? slope;
    if (start != null && base != null) {
      final span = position - start;
      if (span.abs() < const Duration(seconds: 30)) return Future.value(false);
      slope = (delay - base).inMilliseconds / span.inMilliseconds;
      // Reject different cuts or an accidentally selected distant line.
      if (slope.abs() > 0.06) return Future.value(false);
    }
    return _enqueue(_generation, (current) async {
      await _applyOffset(delay, secondary);
      if (!current()) return;
      track.firstPosition ??= position;
      track.firstOffset ??= delay;
      track.slope = slope;
      track.lastAdjustment = position;
      if (secondary) {
        _secondary = delay;
      } else {
        _primary = delay;
      }
      await _refresh?.call();
    }, stillSelected: () => identical(_track(secondary), track));
  }

  void followPosition(Duration position) {
    if (_closed ||
        busy ||
        (_primaryTrack?.slope == null && _secondaryTrack?.slope == null)) {
      return;
    }
    for (final secondary in const [false, true]) {
      final track = _track(secondary);
      final slope = track?.slope;
      if (track == null ||
          slope == null ||
          boundTrack(secondary: secondary) == null) {
        continue;
      }
      if (track.lastAdjustment != null &&
          (position - track.lastAdjustment!).abs() <
              const Duration(milliseconds: 400)) {
        continue;
      }
      track.lastAdjustment = position;
      final next = Duration(
        milliseconds:
            (track.firstOffset!.inMilliseconds +
                    ((position - track.firstPosition!).inMilliseconds * slope)
                        .round())
                .clamp(-limit.inMilliseconds, limit.inMilliseconds),
      );
      final previous = secondary ? _secondary : _primary;
      if ((next - previous).abs() < step) continue;
      // A manual edit or track replacement always wins over queued corrections.
      _enqueue(
        _generation,
        (current) async {
          try {
            await _applyOffset(next, secondary);
            if (!current()) return;
            if (secondary) {
              _secondary = next;
            } else {
              _primary = next;
            }
          } catch (_) {
            track.slope = null;
            rethrow;
          }
        },
        stillSelected: () =>
            identical(_track(secondary), track) && track.slope == slope,
      );
    }
  }

  Future<bool> setOffset(Duration offset, {bool secondary = false}) {
    if (secondary && !supportsSecondary) return Future.value(false);
    final milliseconds = offset.inMilliseconds.clamp(
      -limit.inMilliseconds,
      limit.inMilliseconds,
    );
    final value = Duration(milliseconds: milliseconds);
    final track = _track(secondary);
    return _enqueue(_generation, (current) async {
      await _applyOffset(value, secondary);
      if (!current()) return;
      track?.firstPosition = null;
      track?.firstOffset = null;
      track?.slope = null;
      if (secondary) {
        _secondary = value;
      } else {
        _primary = value;
      }
      await _refresh?.call();
      if (current() && track?.remembered == false) {
        await track?.preference?.onSeriesEdit?.call(value);
      }
      if (current() &&
          track?.remembered == true &&
          !await track!.preference!.write(value)) {
        throw StateError('Could not save subtitle timing');
      }
    }, stillSelected: () => identical(track, _track(secondary)));
  }

  /// Cancel old results immediately; restore the engine before opening new media.
  Future<bool> resetForMedia() {
    clear();
    return _enqueue(_generation, (current) async {
      await _apply('sub-delay', '0.000');
      if (!current()) return;
      if (supportsSecondary) await _apply('secondary-sub-delay', '0.000');
    });
  }

  /// Invalidates queued work when the player is stopped or replaced.
  void clear() {
    if (_closed) return;
    _generation++;
    _primaryEditRevision++;
    _secondaryEditRevision++;
    _primary = Duration.zero;
    _secondary = Duration.zero;
    _failed = false;
    _primaryAvailable = false;
    _secondaryAvailable = false;
    _primaryTrack = null;
    _secondaryTrack = null;
    notifyListeners();
  }

  Future<void> _applyOffset(Duration value, bool secondary) => _apply(
    secondary ? 'secondary-sub-delay' : 'sub-delay',
    (value.inMilliseconds / 1000).toStringAsFixed(3),
  );

  Future<void> _apply(String property, String value) async {
    await _write(property, value);
    final read = _read;
    if (read == null) return;
    final actual = double.tryParse(await read(property));
    if (actual == null ||
        !actual.isFinite ||
        (actual - double.parse(value)).abs() > 0.0005) {
      throw StateError('Subtitle timing readback did not match');
    }
  }

  Future<bool> _enqueue(
    int generation,
    Future<void> Function(bool Function() current) action, {
    bool Function()? stillSelected,
  }) {
    if (_closed) return Future.value(false);
    bool current() =>
        !_closed &&
        generation == _generation &&
        (stillSelected?.call() ?? true);
    _pending++;
    notifyListeners();
    final result = _tail
        .then((_) async {
          if (!current()) return false;
          try {
            await action(current);
            if (!current()) return false;
            _failed = false;
            return true;
          } catch (_) {
            if (current()) _failed = true;
            return false;
          }
        })
        .whenComplete(() {
          _pending--;
          if (!_closed) notifyListeners();
        });
    _tail = result.then<void>((_) {});
    return result;
  }

  @override
  void dispose() {
    _closed = true;
    _generation++;
    super.dispose();
  }
}

final _subtitleOffsetSecondsPattern = RegExp(
  r'^([+-]?)(?:(\d+)(?:[.,](\d{1,2}))?|[.,](\d{1,2}))$',
);

/// Parses seconds without rounding or accepting incomplete input. Commas are
/// accepted as decimal separators for keyboards that use the local separator.
Duration? parseSubtitleOffsetSeconds(String input) {
  final match = _subtitleOffsetSecondsPattern.firstMatch(input.trim());
  if (match == null) return null;
  final whole = int.tryParse(match.group(2) ?? '0');
  if (whole == null || whole > SubtitleOffsetController.limit.inSeconds) {
    return null;
  }
  final fraction = match.group(3) ?? match.group(4) ?? '';
  final hundredths = whole * 100 + int.parse(fraction.padRight(2, '0'));
  if (hundredths > SubtitleOffsetController.limit.inMilliseconds ~/ 10) {
    return null;
  }
  return Duration(
    milliseconds: hundredths * 10 * (match.group(1) == '-' ? -1 : 1),
  );
}

/// Formats a seconds value for the numeric field or signed playback readout.
String formatSubtitleOffsetSeconds(
  Duration value, {
  bool showPositiveSign = true,
}) {
  final hundredths = (value.inMicroseconds / 10000).round();
  final absolute = hundredths.abs();
  final sign = hundredths < 0
      ? '-'
      : hundredths > 0 && showPositiveSign
      ? '+'
      : '';
  return '$sign${absolute ~/ 100}.${(absolute % 100).toString().padLeft(2, '0')}';
}

/// Keeps slider values on the same exact 0.01 second grid as numeric input.
Duration subtitleOffsetFromSliderSeconds(double seconds) {
  if (!seconds.isFinite) {
    throw ArgumentError.value(seconds, 'seconds', 'Must be finite');
  }
  final limit = SubtitleOffsetController.limit.inSeconds;
  final hundredths = (seconds.clamp(-limit, limit) * 100).round();
  return Duration(milliseconds: hundredths * 10);
}
