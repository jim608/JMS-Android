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

/// The Jellyfin subtitle endpoint converts text tracks to UTF-8 SubRip.
List<SubtitleLine> parseSubtitleLines(String input) {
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
      'Stream.srt',
    ],
  );
  final request = http.Request('GET', url)
    ..followRedirects = false
    ..headers.addAll(headers);
  final response = await client.send(request);
  if (response.statusCode != 200 || (response.contentLength ?? 0) > _maxBytes) {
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
