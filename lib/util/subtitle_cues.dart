import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'subtitle_native_stub.dart' if (dart.library.ffi) 'subtitle_native.dart' as native;

const _maxCues = 25000;

typedef SubtitleLine = ({Duration start, String text});

final _timestamp = RegExp(r'^(\d{1,3}:[0-5]\d:[0-5]\d[,.]\d{3})\s*-->\s*(\d{1,3}:[0-5]\d:[0-5]\d[,.]\d{3})(?:\s+.*)?$');
final _markup = RegExp(r'<[^>\n]{1,100}>|\{\\[^}\n]{1,100}\}');

final _assTime = RegExp(r'^\d{1,3}:[0-5]\d:[0-5]\d\.\d{1,3}$');
final _assTags = RegExp(r'\{[^{}\r\n]*\}');
final _assBreaks = RegExp(r'\\[nNh]');
final _drawing = RegExp(r'\\p[1-9]\d*', caseSensitive: false);

// Both timestamp expressions validate ASCII digits and the range of
// minutes/seconds. Read those digits directly without slicing each field.
Duration _stamp(String text) {
  final colon = text.indexOf(':');
  int digits(int at, int count) {
    var value = 0;
    for (var i = 0; i < count; i++) {
      value = value * 10 + text.codeUnitAt(at + i) - 0x30;
    }
    return value;
  }

  final fractions = text.length - colon - 7;
  return Duration(
    hours: digits(0, colon),
    minutes: digits(colon + 1, 2),
    seconds: digits(colon + 4, 2),
    milliseconds:
        digits(colon + 7, fractions) *
        (fractions == 1
            ? 100
            : fractions == 2
            ? 10
            : 1),
  );
}

Duration? _assStamp(String text) {
  final stamp = text.trim();
  return _assTime.hasMatch(stamp) ? _stamp(stamp) : null;
}

/// Read dialogue only. Tags, vector drawing commands and stacked karaoke
/// duplicates are not selectable. The actual subtitle file is never rewritten.
List<SubtitleLine> _assLines(String input) {
  var events = false;
  var startCol = 1, endCol = 2, textCol = 9;
  final rows = <SubtitleLine>{};
  for (final raw in LineSplitter.split(input)) {
    final line = raw.trim();
    if (line.startsWith('[')) {
      events = line.toLowerCase() == '[events]';
      continue;
    }
    if (!events || line.isEmpty || line.length > 16384) continue;
    final colon = line.indexOf(':');
    if (colon < 0) continue;
    final key = line.substring(0, colon).trim().toLowerCase();
    if (key == 'format') {
      final fields = line.substring(colon + 1).toLowerCase().split(',').map((x) => x.trim()).toList();
      startCol = fields.indexOf('start');
      endCol = fields.indexOf('end');
      textCol = fields.last == 'text' ? fields.length - 1 : -1;
      continue;
    }
    if (key != 'dialogue' || startCol < 0 || endCol < 0 || textCol <= startCol || textCol <= endCol) {
      continue;
    }
    // Read only the two timestamps. Preserve the entire text column,
    // including embedded commas in tags and dialogue.
    Duration? start, end;
    var position = colon + 1;
    for (var column = 0; column < textCol; column++) {
      final comma = line.indexOf(',', position);
      if (comma < 0) {
        position = -1;
        break;
      }
      if (column == startCol) start = _assStamp(line.substring(position, comma));
      if (column == endCol) end = _assStamp(line.substring(position, comma));
      position = comma + 1;
    }
    if (position < 0 || start == null || end == null || end <= start) continue;
    final body = line.substring(position);
    if (_drawing.hasMatch(body)) continue;
    final text = body.replaceAll(_assTags, '').replaceAll(_assBreaks, ' ').trim();
    if (text.isEmpty) continue;
    rows.add((start: start, text: text));
    if (rows.length > _maxCues) {
      throw const FormatException('Subtitle cue limit exceeded');
    }
  }
  if (rows.isEmpty) throw const FormatException('No ASS dialogue');
  return _ordered(rows.toList());
}

/// Both native dialogue and Jellyfin's converted SubRip are supported.
List<SubtitleLine> parseSubtitleLines(String input) {
  if (RegExp(r'^\s*\[events\]\s*$', multiLine: true, caseSensitive: false).hasMatch(input)) {
    return _assLines(input);
  }
  final result = <SubtitleLine>[];
  final lines = LineSplitter.split(input).iterator;
  while (lines.moveNext()) {
    final line = lines.current;
    if (!line.contains('-->')) continue;
    final match = _timestamp.firstMatch(line.trim());
    if (match == null) continue;
    final start = _stamp(match[1]!);
    if (_stamp(match[2]!) <= start) continue;
    var text = '';
    StringBuffer? multiline;
    while (lines.moveNext()) {
      final word = lines.current.trim();
      if (word.isEmpty) break;
      if (text.isEmpty) {
        text = word;
      } else {
        (multiline ??= StringBuffer(text))
          ..write(' ')
          ..write(word);
      }
    }
    text = multiline?.toString() ?? text;
    if (text.contains('<') || text.contains(r'{\')) text = text.replaceAll(_markup, '');
    if (text.contains('&')) {
      text = text.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&').replaceAll('&nbsp;', ' ');
    }
    text = text.trim();
    if (text.isEmpty) continue;
    if (result.length >= _maxCues) {
      throw const FormatException('Subtitle cue limit exceeded');
    }
    result.add((start: start, text: text));
  }
  if (result.isEmpty) throw const FormatException('No timed subtitle lines');
  return _ordered(result);
}

List<SubtitleLine> _ordered(List<SubtitleLine> rows) {
  // Dart sort is unstable. Equal starts must follow the original sort path
  // to preserve the ordering of overlapping dialogue.
  for (var i = 1; i < rows.length; i++) {
    if (rows[i - 1].start >= rows[i].start) {
      rows.sort((a, b) => a.start.compareTo(b.start));
      break;
    }
  }
  return rows;
}

/// Return up to five neighbouring cues in the ordered output of
/// [parseSubtitleLines]. The allowed adjustment window includes both ends.
List<SubtitleLine> subtitleLineWindow(List<SubtitleLine> lines, Duration anchor, Duration offset, Duration limit) {
  int bound(Duration time, {required bool after}) {
    var low = 0, high = lines.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      final start = lines[mid].start;
      if (start < time || (after && start == time)) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  final from = bound(anchor - limit, after: false);
  final to = bound(anchor + limit, after: true);
  if (to - from <= 5) return lines.sublist(from, to);
  final first = (bound(anchor - offset, after: true) - 3).clamp(from, to - 5);
  return lines.sublist(first, first + 5);
}

typedef SubtitleDecodeResult = ({List<SubtitleLine> lines, bool usedRust});

SubtitleDecodeResult _decode(Uint8List bytes, bool subRip) {
  final projected = subRip ? native.trySubtitleIndex(bytes) : null;
  // The index is all-or-nothing. Unsupported markup, overlapping starts
  // and invalid UTF-8 must be reinterpreted by the original Dart rules.
  return (lines: projected ?? parseSubtitleLines(utf8.decode(bytes)), usedRust: projected != null);
}

/// Only bytes and the format hint cross the isolate boundary. Small files
/// and Web tracks use the local Dart parser with no extra copies.
Future<SubtitleDecodeResult> decodeSubtitleTrack(Uint8List bytes, {required bool subRip}) async {
  if (const bool.fromEnvironment('dart.library.io') && bytes.length >= 96 * 1024) {
    try {
      return await Isolate.run(() => _decode(bytes, subRip), debugName: 'JMS subtitle sync');
    } on IsolateSpawnException {
      // No worker started. Retain the local path on constrained devices.
    }
  }
  return _decode(bytes, false);
}
