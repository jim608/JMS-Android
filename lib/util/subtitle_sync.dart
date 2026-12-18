import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:jms/util/subtitle_offset_preference.dart';

const _maxBytes = 2 * 1024 * 1024;
const _maxCues = 25000;

typedef SubtitleLine = ({Duration start, String text});

final _timestamp = RegExp(
  r'^(\d{1,3}):([0-5]\d):([0-5]\d)[,.](\d{3})\s*-->\s*(\d{1,3}):([0-5]\d):([0-5]\d)[,.](\d{3})(?:\s+.*)?$',
);
final _markup = RegExp(r'<[^>\n]{1,100}>|\{\\[^}\n]{1,100}\}');

final _assTime = RegExp(r'^(\d{1,3}):([0-5]\d):([0-5]\d)\.(\d{1,3})$');
final _assTags = RegExp(r'\{[^{}\r\n]*\}');
final _drawing = RegExp(r'\\p[1-9]\d*', caseSensitive: false);

Duration? _assStamp(String text) {
  final m = _assTime.firstMatch(text.trim());
  if (m == null) return null;
  return Duration(
    hours: int.parse(m[1]!),
    minutes: int.parse(m[2]!),
    seconds: int.parse(m[3]!),
    milliseconds: int.parse(m[4]!.padRight(3, '0')),
  );
}

/// Read dialogue only. Tags, vector drawing commands and stacked karaoke
/// duplicates are not selectable. The actual subtitle file is never rewritten.
List<SubtitleLine> _assLines(String input) {
  var events = false;
  var startCol = 1, endCol = 2, textCol = 9;
  final rows = <SubtitleLine>{};
  for (final raw in const LineSplitter().convert(input)) {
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
      final fields = line
          .substring(colon + 1)
          .toLowerCase()
          .split(',')
          .map((x) => x.trim())
          .toList();
      startCol = fields.indexOf('start');
      endCol = fields.indexOf('end');
      textCol = fields.last == 'text' ? fields.length - 1 : -1;
      continue;
    }
    if (key != 'dialogue' ||
        startCol < 0 ||
        endCol < 0 ||
        textCol <= startCol ||
        textCol <= endCol) {
      continue;
    }
    final cells = line.substring(colon + 1).split(',');
    if (cells.length <= textCol) continue;
    final start = _assStamp(cells[startCol]), end = _assStamp(cells[endCol]);
    if (start == null || end == null || end <= start) continue;
    final body = cells.skip(textCol).join(',');
    if (_drawing.hasMatch(body)) continue;
    final text = body
        .replaceAll(_assTags, '')
        .replaceAll(RegExp(r'\\[nNh]'), ' ')
        .trim();
    if (text.isEmpty) continue;
    rows.add((start: start, text: text));
    if (rows.length > _maxCues) {
      throw const FormatException('Subtitle cue limit exceeded');
    }
  }
  if (rows.isEmpty) throw const FormatException('No ASS dialogue');
  return rows.toList()..sort((a, b) => a.start.compareTo(b.start));
}

/// Both native dialogue and Jellyfin's converted SubRip are supported.
List<SubtitleLine> parseSubtitleLines(String input) {
  if (RegExp(
    r'^\s*\[events\]\s*$',
    multiLine: true,
    caseSensitive: false,
  ).hasMatch(input)) {
    return _assLines(input);
  }
  final result = <SubtitleLine>[];
  final lines = const LineSplitter().convert(input);
  for (var i = 0; i < lines.length; i++) {
    final match = _timestamp.firstMatch(lines[i].trim());
    if (match == null) continue;
    Duration time(int first) => Duration(
      hours: int.parse(match[first]!),
      minutes: int.parse(match[first + 1]!),
      seconds: int.parse(match[first + 2]!),
      milliseconds: int.parse(match[first + 3]!),
    );
    final start = time(1);
    if (time(5) <= start) continue;
    final words = <String>[];
    while (++i < lines.length && lines[i].trim().isNotEmpty) {
      words.add(lines[i].trim());
    }
    final text = words
        .join(' ')
        .replaceAll(_markup, '')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll('&nbsp;', ' ')
        .trim();
    if (text.isEmpty) continue;
    if (result.length >= _maxCues) {
      throw const FormatException('Subtitle cue limit exceeded');
    }
    result.add((start: start, text: text));
  }
  if (result.isEmpty) throw const FormatException('No timed subtitle lines');
  result.sort((a, b) => a.start.compareTo(b.start));
  return result;
}

/// Find the surrounding lines in source time. Apply the absolute difference
/// from the captured playback position, without adding the old delay twice.
List<SubtitleLine> nearbySubtitleLines(
  List<SubtitleLine> lines,
  Duration anchor,
  Duration offset,
) {
  final sourceTime = anchor - offset;
  final eligible = lines
      .where((line) => (anchor - line.start).abs() <= subtitleOffsetLimit)
      .toList();
  final index = eligible.lastIndexWhere((line) => line.start <= sourceTime);
  final first = (index - 2).clamp(
    0,
    eligible.length > 5 ? eligible.length - 5 : 0,
  );
  return eligible.skip(first).take(5).toList();
}

/// Construct the known endpoint from the active account and bound stream.
/// Never forward authentication to a media-supplied URL or follow redirects.
Future<List<SubtitleLine>> loadSubtitleLines(
  http.Client client, {
  required Uri server,
  required Map<String, String> headers,
  required String itemId,
  required String sourceId,
  required int index,
  String? externalCodec,
}) async {
  if (!const {'https', 'http'}.contains(server.scheme) ||
      server.host.isEmpty ||
      server.userInfo.isNotEmpty ||
      index < 0 ||
      [
        itemId,
        sourceId,
      ].any((id) => !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id))) {
    throw const FormatException('Missing subtitle source');
  }
  final codec = externalCodec?.toLowerCase();
  Future<List<SubtitleLine>> fetch(String ext) async {
    final url = Uri(
      scheme: server.scheme,
      host: server.host,
      port: server.hasPort ? server.port : null,
      pathSegments: [
        ...server.pathSegments.where((part) => part.isNotEmpty),
        'Videos',
        itemId,
        sourceId,
        'Subtitles',
        '$index',
        '0',
        'Stream.$ext',
      ],
    );
    final request = http.Request('GET', url)
      ..followRedirects = false
      ..headers.addAll(headers);
    final response = await client.send(request);
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > _maxBytes) {
      await response.stream.listen(null).cancel();
      throw const FormatException('Subtitle unavailable');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in response.stream) {
      if (part.length > _maxBytes - bytes.length) {
        throw const FormatException('Subtitle too large');
      }
      bytes.add(part);
    }
    return parseSubtitleLines(utf8.decode(bytes.takeBytes()));
  }

  if (codec == 'ass' || codec == 'ssa') {
    try {
      return await fetch(codec!);
    } on FormatException {
      // Some servers expose only the converted text track.
    }
  }
  return fetch('srt');
}
