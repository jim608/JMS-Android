import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/services/playback/opening_chapter.dart';
import 'package:jms/services/playback/segment_skip_policy.dart';
import 'package:jms/src/video_player_helper.g.dart' as native;
import 'package:jms/wrappers/players/native_player.dart' show nativeSkipSegments;

Chapter chapter(String name, int seconds) => Chapter(
  name: name,
  startPosition: Duration(seconds: seconds),
  imageUrl: '',
);

MediaSegment server(MediaSegmentType type, int from, int to) => MediaSegment(
  type: type,
  start: Duration(seconds: from),
  end: Duration(seconds: to),
  explicitBounds: true,
);

void main() {
  final chapters = [chapter('A', 110), chapter('OP', 20), chapter('Intro', 20), chapter('B', 760)];
  List<MediaSegment> targets({List<MediaSegment> segments = const [], int duration = 1500}) =>
      SegmentSkipPolicy.validSegments(
        segments,
        duration: Duration(seconds: duration),
        chapters: chapters,
      );

  test('recognizes discrete chapter labels across media libraries, including zero and a cold open', () {
    for (final name in [
      'Intro',
      '  Opening ',
      'Opening Credits',
      'Opening theme',
      'OP1',
      'OP 2',
      'OP - Song',
      '01. OP',
      'chapter 2: Opening',
      '[OP] Track 1',
      '【片頭】',
      '片頭曲',
      '片头',
      '開場曲',
      'オープニング',
      'オープニングテーマ',
      'ＯＰ',
      '[02] Opening',
      '02：片頭曲',
      'OP (Opening)',
      'Opening [OP]',
      'OP（主題歌）',
      'Opening    -  Title',
    ]) {
      final result = OpeningChapter.find([chapter(name, 0), chapter('A', 75)]);
      expect(result?.type, MediaSegmentType.intro, reason: name);
      expect(result?.start, Duration.zero);
      expect(result?.end, const Duration(seconds: 75));
      expect(result?.explicitBounds, isFalse);
    }
    final result = targets().single;
    expect(result.start, const Duration(seconds: 20));
    expect(result.end, const Duration(seconds: 110));
    expect(result.inRange(const Duration(seconds: 20)), isTrue);
    expect(result.inRange(const Duration(seconds: 110)), isFalse);
    expect(chapters.first.name, 'A');
  });

  test('Jellyfin chapter ticks reach the prompt and Android bridge without assuming a 90 second opening', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final chapters = container.read(
      Provider(
        (ref) => Chapter.chaptersFromInfo('fixture', const [
          dto.ChapterInfo(name: 'OP'),
          dto.ChapterInfo(name: 'OP', startPositionTicks: 120500000),
          dto.ChapterInfo(name: 'Main', startPositionTicks: 904000000),
        ], ref),
      ),
    );
    expect(chapters, hasLength(2));
    final suggestion = OpeningChapter.find(chapters)!;
    expect(suggestion.start.inMilliseconds, 12050);
    expect(suggestion.end.inMilliseconds, 90400);
    final nativePrompt = nativeSkipSegments(null, null, chapters).single;
    expect(nativePrompt.start, suggestion.start.inMilliseconds);
    expect(nativePrompt.end, suggestion.end.inMilliseconds);
    expect(nativePrompt.chapterPrompt, isTrue);
  });

  test('avoids substrings, ordinary scenes, generic chapters, ending credits and ambiguous markers', () {
    for (final name in [
      '',
      'Chapter 1',
      'Prologue',
      'Intro to cooking',
      'Opening scene',
      'Opening the gate',
      'Shop',
      'Episode OP',
      'Open',
      'TOP',
      'End credits',
      'ED',
      '片頭過後',
      '本篇',
      'オープニング後',
    ]) {
      expect(OpeningChapter.find([chapter(name, 0), chapter('B', 100)]), isNull, reason: name);
    }
    for (final list in [
      <Chapter>[],
      [chapter('OP', 0)],
      [chapter('A', 0), chapter('OP', 30)],
      [chapter('OP', -1), chapter('A', 5)],
      [chapter('OP', 0), chapter('OP', 0)],
      [chapter('OP', 0), chapter('A', 0), chapter('B', 60)],
      [chapter('OP', 0), chapter('OP', 30), chapter('B', 60)],
    ]) {
      expect(OpeningChapter.find(list), isNull);
    }
    expect(OpeningChapter.find(null), isNull);
    for (final duration in [-1, 0, 80, 110]) {
      expect(targets(duration: duration), isEmpty);
    }
  });

  test('server intro overrides chapters and overlaps cannot hide an unrelated server segment', () {
    final intro = server(MediaSegmentType.intro, 150, 210);
    final overlap = server(MediaSegmentType.recap, 0, 25);
    final adjacent = server(MediaSegmentType.recap, 0, 20);
    expect(targets(segments: [intro]), [intro]);
    expect(targets(segments: [overlap]), [overlap]);
    expect(targets(segments: [adjacent]).map((s) => s.type), [MediaSegmentType.recap, MediaSegmentType.intro]);
    expect(targets(segments: [intro, server(MediaSegmentType.preview, 148, 170)]), isEmpty);
    // A previously serialized suggestion is never evidence on another item.
    expect(SegmentSkipPolicy.validSegments(targets(), duration: const Duration(hours: 1)), isEmpty);
  });

  test('Android transport labels chapter suggestions without promoting cached or unknown input', () {
    final entries = nativeSkipSegments(
      null,
      MediaSegmentsModel(
        segments: [...targets(), server(MediaSegmentType.unknown, 1, 3), server(MediaSegmentType.outro, 1210, 1300)],
      ),
      chapters,
    );
    expect(entries, hasLength(2));
    expect(entries.first.type, native.MediaSegmentType.outro);
    expect(entries.first.chapterPrompt, isFalse);
    final opening = native.MediaSegment.decode(entries.last.encode());
    expect(opening.type, native.MediaSegmentType.intro);
    expect(opening.chapterPrompt, isTrue);
    expect(opening.start, 20000);
    expect(opening.end, 110000);
    expect(nativeSkipSegments(null, null, null), isEmpty);
  });

  test('crossing the beginning, the end or adjacent ranges is significant, buffer-only ticks are not', () {
    final policy = SegmentSkipPolicy();
    policy.evaluate(
      playbackId: Object(),
      segments: [server(MediaSegmentType.recap, 0, 20)],
      chapters: chapters,
      duration: const Duration(hours: 1),
      position: Duration.zero,
      playing: true,
      canAutoSkip: true,
      modes: const {},
    );
    bool changes(int a, int b) => policy.changesSegment(Duration(seconds: a), Duration(seconds: b));
    expect(changes(0, 15), isFalse);
    expect(changes(19, 20), isTrue);
    expect(changes(20, 20), isFalse);
    expect(changes(20, 109), isFalse);
    expect(changes(109, 110), isTrue);
    expect(changes(150, 25), isTrue);
    expect(changes(155, 140), isFalse);
  });
}
