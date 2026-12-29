import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:jms/util/subtitle_cues.dart';
import 'package:jms/util/subtitle_offset_preference.dart';

export 'package:jms/util/subtitle_cues.dart' show SubtitleLine, parseSubtitleLines;

const _maxBytes = 2 * 1024 * 1024;

/// Find the surrounding lines in source time. Apply the absolute difference
/// from the captured playback position, without adding the old delay twice.
List<SubtitleLine> nearbySubtitleLines(List<SubtitleLine> lines, Duration anchor, Duration offset) {
  return subtitleLineWindow(lines, anchor, offset, subtitleOffsetLimit);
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
      [itemId, sourceId].any((id) => !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id))) {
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
    if (response.statusCode != 200 || (response.contentLength ?? 0) > _maxBytes) {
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
    return (await decodeSubtitleTrack(bytes.takeBytes(), subRip: ext == 'srt')).lines;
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
