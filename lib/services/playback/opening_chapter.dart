import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/media_segments_model.dart';

/// A named chapter is only a suggestion for a manual jump. Never save it as a
/// server segment or infer an ending from the runtime or a typical OP length.
abstract final class OpeningChapter {
  static final _spacing = RegExp(r'\s+');
  static final _number = RegExp(
    r'^(?:(?:chapter\s*)?\d{1,3}(?:\s*[:：.\-–—_]\s*|\s+)|\[\d{1,3}\]\s*)',
    caseSensitive: false,
  );
  static final _marker = RegExp(
    r'^(?:op|intro|opening(?:\s+(?:theme|song|credits|sequence))?|片[頭头]曲?|[開开][場场]曲|オープニング(?:テーマ|曲)?)'
    r'(?:\s*#?\d{1,2})?$',
    caseSensitive: false,
  );
  static final _bracket = RegExp(r'^(?:\[([^\]]+)\]|【([^】]+)】|\(([^)]+)\))');
  static final _separator = RegExp(r' [-–—] |[:：]| ?[\[(（【]');

  static bool _isOpening(String raw) {
    final name = raw
        .trim()
        .replaceAll(_spacing, ' ')
        .replaceAll('Ｏ', 'O')
        .replaceAll('Ｐ', 'P')
        .replaceAll('ｏ', 'o')
        .replaceAll('ｐ', 'p')
        .replaceFirst(_number, '')
        .trim();
    final bracket = _bracket.firstMatch(name);
    final label = bracket == null
        ? name.substring(0, _separator.firstMatch(name)?.start)
        : bracket[1] ?? bracket[2] ?? bracket[3]!;
    return _marker.hasMatch(label.trim());
  }

  /// Use the next distinct timestamp, even when chapters arrive out of order.
  /// Duplicate names are harmless. Conflicting titles or multiple openings
  /// make the intended target ambiguous, so leave ordinary navigation intact.
  static MediaSegment? find(List<Chapter>? chapters) {
    if (chapters == null || chapters.length < 2) return null;
    Duration? start;
    for (final chapter in chapters) {
      if (chapter.startPosition.isNegative || !_isOpening(chapter.name)) continue;
      if (start != null && start != chapter.startPosition) return null;
      start = chapter.startPosition;
    }
    if (start == null) return null;
    Duration? end;
    for (final chapter in chapters) {
      final time = chapter.startPosition;
      if (time == start && chapter.name.trim().isNotEmpty && !_isOpening(chapter.name)) return null;
      if (time > start && (end == null || time < end)) end = time;
    }
    if (end == null || end.inMilliseconds <= start.inMilliseconds) return null;
    return MediaSegment(type: MediaSegmentType.intro, start: start, end: end);
  }
}
