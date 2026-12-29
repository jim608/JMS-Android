import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:jms/util/subtitle_cues.dart';

void main() {
  test('SubRip preserves milliseconds, multiline entities, Unicode and mixed line endings', () {
    final lines = parseSubtitleLines(
      'WEBVTT\r\n\r\n'
      '120:59:59.080 --> 121:00:00.001 align:middle\r\n'
      ' <i>示例 🎬</i> \r second &lt;b&gt;&amp;&nbsp; end\n\n'
      '0:00:01,020 --> 0:00:01,021\nfirst',
    );
    expect(lines, [
      (start: const Duration(milliseconds: 1020), text: 'first'),
      (start: const Duration(hours: 120, minutes: 59, seconds: 59, milliseconds: 80), text: '示例 🎬 second <b>&  end'),
    ]);
  });

  test('custom ASS columns handle commas, tags, drawings, duplicate karaoke and empty fields', () {
    final lines = parseSubtitleLines(
      '[EVENTS]\rFormat: End, Start, Text\r'
      'Dialogue: 0:00:05.0, 0:00:03.123, {\\i1}字幕,\\Ntext\r'
      'Dialogue: 0:00:04.99, 0:00:03.123, {\\k80}字幕,\\Ntext\r'
      'Dialogue: 0:00:04.0, 0:00:03.02, {\\p1}m 1 2 l 3 4\r'
      'Dialogue: 0:00:02.0, 0:00:01.7, first\r'
      'Dialogue: 0:00:02.0, 0:00:01.02, earlier\r'
      'Dialogue: 0:00:01.50, 0:00:01.60, backwards\r'
      'Dialogue: 0:00:02.5, \r'
      'Dialogue: 0:00:02.5, 0:00:01.2\r'
      'Dialogue: 0:00:02.5, ,missing time\r',
    );
    expect(lines, [
      (start: const Duration(milliseconds: 1020), text: 'earlier'),
      (start: const Duration(milliseconds: 1700), text: 'first'),
      (start: const Duration(milliseconds: 3123), text: '字幕, text'),
    ]);
  });

  test('overlapping timestamps retain the original full sort order', () {
    final rows = [for (var i = 0; i < 140; i++) (start: Duration(seconds: i ~/ 20), text: '$i')];
    final input = rows.map((row) => '0:00:0${row.start.inSeconds},000 --> 0:00:09,000\n${row.text}\n\n').join();
    rows.sort((a, b) => a.start.compareTo(b.start));
    expect(parseSubtitleLines(input), rows);
  });

  test('invalid times, blank dialogue and oversized tracks still fail', () {
    for (final text in [
      '0:00:01,000 --> 0:00:01,000\nzero length',
      '0:60:01,000 --> 0:61:01,000\nout of range',
      '0:00:00,1234 --> 0:00:01,000\ninvalid precision',
      '0:00:00,123 --> 0:00:01,000\n<i></i>',
      '[Events]\nFormat: Text, Start, End\nDialogue: text,0:00:01.0,0:00:02.0',
      '[Events]\nDialogue: ${'x' * 16384}',
      '0:00:00,000 --> 0:00:01,000\nX\n\n' * 25001,
    ]) {
      expect(() => parseSubtitleLines(text), throwsFormatException);
    }
  });

  test('nearby choices match a full scan with equal times, gaps and inclusive bounds', () {
    const limit = Duration(seconds: 60);
    final rng = Random(20261229);
    for (final n in [0, 1, 4, 5, 6, 70, 4096]) {
      final lines = [for (var i = 0; i < n; i++) (start: Duration(seconds: (i ~/ 3) * 5), text: 'line $i')];
      for (var i = 0; i < 96; i++) {
        final anchor = Duration(seconds: i < 12 ? 60 + i * 5 : rng.nextInt(n * 2 + 200) - 100);
        final offset = Duration(seconds: i < 6 ? (i - 2) * 30 : rng.nextInt(181) - 90);
        final available = lines.where((line) => (anchor - line.start).abs() <= limit).toList();
        final index = available.lastIndexWhere((line) => line.start <= anchor - offset);
        final first = (index - 2).clamp(0, available.length > 5 ? available.length - 5 : 0);
        expect(subtitleLineWindow(lines, anchor, offset, limit), available.skip(first).take(5));
      }
    }
  });

  test('large UTF-8 tracks and malformed responses retain local parsing semantics', () async {
    const cue = '0:00:00,000 --> 0:00:01,000\n中文\n\n';
    final large = cue * 3100;
    final result = await decodeSubtitleTrack(utf8.encode(large), subRip: true);
    expect(result.usedRust, isFalse);
    expect(result.lines, parseSubtitleLines(large));
    await expectLater(decodeSubtitleTrack(utf8.encode('x' * 105000), subRip: true), throwsFormatException);
    await expectLater(decodeSubtitleTrack(utf8.encode('x' * 105000)..last = 0xff, subRip: true), throwsFormatException);
  });

  test('only large canonical SubRip is eligible and unsupported final cues retry the entire track', () async {
    String cue(int index, String text) {
      final minutes = (index ~/ 60).toString().padLeft(2, '0');
      final seconds = (index % 60).toString().padLeft(2, '0');
      return '$index\r\n0:$minutes:$seconds,010 --> 0:$minutes:$seconds,999\r\n$text\r\n\r\n';
    }

    final input = [for (var i = 0; i < 2100; i++) cue(i, '<i>字幕 $i, café 🎬</i>')].join();
    final bytes = utf8.encode(input);
    final result = await decodeSubtitleTrack(bytes, subRip: true);
    const nativePath = String.fromEnvironment('JMS_SUBTITLE_RUST_LIBRARY');
    expect(result.usedRust, nativePath.isNotEmpty && const bool.fromEnvironment('dart.library.io'));
    expect(result.lines, parseSubtitleLines(input));
    expect((await decodeSubtitleTrack(bytes, subRip: false)).usedRust, isFalse);
    expect((await decodeSubtitleTrack(utf8.encode(cue(0, 'small')), subRip: true)).usedRust, isFalse);

    for (final last in ['a &amp; b', '<b>late</b>', 'a\nb', r'{\i1}unknown']) {
      final mixed = input + cue(2100, last);
      final fallback = await decodeSubtitleTrack(utf8.encode(mixed), subRip: true);
      expect(fallback.usedRust, isFalse);
      expect(fallback.lines, parseSubtitleLines(mixed));
    }
    await expectLater(decodeSubtitleTrack(utf8.encode(input)..last = 0xff, subRip: true), throwsFormatException);
  });
}
