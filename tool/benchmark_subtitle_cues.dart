// dart compile exe tool/benchmark_subtitle_cues.dart -o <path>
// For the optional Windows build, also supply these compile-time settings:
// -DJMS_SUBTITLE_RUST_LIBRARY=<absolute DLL path> -DJMS_REQUIRE_SUBTITLE_RUST=true
// Local synthetic inputs only. Includes UTF-8 decoding, excludes I/O.
// All timings are per operation. No player, network or device is involved.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:jms/util/subtitle_cues.dart';

const _limit = Duration(seconds: 60);

String _clock(int value) {
  final duration = Duration(seconds: value);
  String digits(int n) => (n % 60).toString().padLeft(2, '0');
  return '${duration.inHours}:${digits(duration.inMinutes)}:${digits(duration.inSeconds)}';
}

String _body(int i) => '字幕 $i, café 🎬';

Uint8List subtitleFixture(bool ass, int count) {
  final buffer = StringBuffer();
  if (ass) buffer.writeln('[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text');
  for (var i = 0; i < count; i++) {
    final start = _clock(i * 2), end = _clock(i * 2 + 1);
    if (ass) {
      buffer.writeln('Dialogue: 0,$start.00,$end.75,Default,,0,0,0,,{\\i1}${_body(i)}');
    } else {
      buffer.writeln('$i\r\n$start,000 --> $end,750\r\n<i>${_body(i)}</i>\r\n');
    }
  }
  final bytes = utf8.encode(buffer.toString());
  if (bytes.length > 2 * 1024 * 1024) throw StateError('Oversized fixture');
  return bytes;
}

Map<String, Object> _stats(List<int> us, [int divisor = 1]) {
  final sorted = us.toList()..sort();
  final n = us.length;
  return {
    'p50_us': (sorted[(n - 1) ~/ 2] + sorted[n ~/ 2]) / (2 * divisor),
    'p95_us': sorted[(n * .95).ceil() - 1] / divisor,
    'batch_us': us,
  };
}

Future<Map<String, Object>> _run(bool ass, int count, bool inline) async {
  final bytes = subtitleFixture(ass, count);
  var nativeRuns = 0;
  final parse = <int>[], window = <int>[], delay = <int>[];
  // Mix beginnings, midpoints and endings with both signs of offset.
  final positions = [for (var i = 0; i < 32; i++) Duration(seconds: (count * 2 - 1) * i ~/ 31)];
  final offsets = [for (var i = 0; i < 32; i++) Duration(milliseconds: ((i * 37 % 97) - 48) * 997)];
  for (var round = 0; round < 24; round++) {
    final clock = Stopwatch()..start();
    final nextEvent = Future<int>.delayed(Duration.zero, () => clock.elapsedMicroseconds);
    final result = inline
        ? (lines: parseSubtitleLines(utf8.decode(bytes)), usedRust: false)
        : await decodeSubtitleTrack(bytes, subRip: !ass);
    final lines = result.lines;
    final elapsed = clock.elapsedMicroseconds;
    final firstEvent = await nextEvent;
    clock.stop();
    const requireRust = bool.fromEnvironment('JMS_REQUIRE_SUBTITLE_RUST');
    final eligible = !inline && !ass && bytes.length >= 96 * 1024;
    if (result.usedRust) nativeRuns++;
    if (result.usedRust && !eligible || requireRust && eligible && !result.usedRust) {
      throw StateError('Unexpected subtitle backend');
    }
    if (round >= 3) {
      parse.add(elapsed);
      delay.add(firstEvent);
    }
    if (lines.length != count) throw StateError('Wrong cue count');
    for (var i = 0; i < count; i++) {
      if (lines[i].text != _body(i) || lines[i].start != Duration(seconds: i * 2)) {
        throw StateError('Unexpected dialogue or ordering');
      }
    }

    clock.reset();
    clock.start();
    final results = [
      for (var i = 0; i < positions.length; i++) subtitleLineWindow(lines, positions[i], offsets[i], _limit),
    ];
    clock.stop();
    if (round >= 3) window.add(clock.elapsedMicroseconds);
    for (var i = 0; i < positions.length; i++) {
      final at = positions[i];
      final eligible = lines.where((line) => (at - line.start).abs() <= _limit).toList();
      final index = eligible.lastIndexWhere((line) => line.start <= at - offsets[i]);
      final first = (index - 2).clamp(0, eligible.length > 5 ? eligible.length - 5 : 0);
      final expected = eligible.skip(first).take(5).toList();
      final actual = results[i];
      if (actual.length != expected.length || actual.indexed.any((pair) => pair.$2 != expected[pair.$1])) {
        throw StateError('Nearby lines differ from reference scan');
      }
    }
  }
  return {
    'input_bytes': bytes.length,
    'native_runs_including_warmup': nativeRuns,
    'parse': _stats(parse),
    'first_event_delay': _stats(delay),
    'window': _stats(window, positions.length),
    'queries_per_batch': positions.length,
    'verified': true,
  };
}

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && args.single != '--inline') throw ArgumentError('Expected --inline or no arguments');
  final inline = args.isNotEmpty;
  final output = {
    'mode': inline ? 'inline' : 'automatic',
    'event_probe': 'Time until the first zero-delay event, not a frame time.',
    'warmups': 3,
    'runs': 21,
    for (final count in [200, 2000, 20000])
      for (final ass in [false, true]) '${ass ? 'ASS' : 'SRT'}-$count': await _run(ass, count, inline),
    'whole_process_peak_rss_bytes': ProcessInfo.maxRss,
  };
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(output));
}
