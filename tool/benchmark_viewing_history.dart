// Run with dart compile exe tool/benchmark_viewing_history.dart -o <output>
// and pass a trusted, matching Windows DLL by absolute path. JSON goes to stdout.
// No server, user profile, timing of fixture generation or on-disk result cache.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:jms/services/viewing_history.dart';

const _stride = 200;
const _probe = Duration(milliseconds: 16);
const _modes = ['inline Dart', 'worker Dart', 'worker Rust'];
typedef _Scenario = ({String label, int size, bool bulk, int delayMs});
typedef _Sample = ({int micros, int overrun, int ticks});

const _scenarios = [
  (label: 'single', size: 200, bulk: true, delayMs: 0),
  (label: 'large-distinct', size: 8000, bulk: false, delayMs: 0),
  (label: 'large-bulk', size: 8000, bulk: true, delayMs: 0),
  (label: 'large-distinct-latency', size: 8000, bulk: false, delayMs: 25),
];

Uint8List _page(_Scenario scenario, int offset, {bool resumable = false}) {
  final total = resumable ? 0 : scenario.size;
  final rows = <Map<String, Object>>[];
  for (var i = offset; i < math.min(offset + _stride, total); i++) {
    final local = scenario.bulk ? DateTime(2025, 1 + i % 12, 1 + i % 28) : DateTime(2025, 1, 1, i);
    rows.add({
      'Id': 'id$i',
      'Name': 'Work $i',
      'Type': 'Movie',
      'Genres': ['Drama', ' Drama ', 'Sci-Fi'],
      'RunTimeTicks': (2400 + i % 600) * 10000000,
      'UserData': {
        'Played': true,
        'PlayCount': 7,
        'PlaybackPositionTicks': 0,
        'LastPlayedDate': local.toUtc().toIso8601String(),
      },
    });
  }
  return utf8.encode(jsonEncode({'Items': rows, 'TotalRecordCount': total, 'StartIndex': offset}));
}

/// Shared with the isolated Android rendering benchmark.
List<Uint8List> distinctHistoryPages() {
  final scenario = _scenarios.singleWhere((s) => s.label == 'large-distinct');
  return [for (var i = 0; i < scenario.size; i += _stride) _page(scenario, i), _page(scenario, 0, resumable: true)];
}

// Comparing encoded entry lists also checks insertion order, including ties
// in the two rankings and non-chronological bulk dates.
String historySignature(ViewingHistory history) => jsonEncode([
  history.total,
  history.items,
  history.undated,
  history.countedItems,
  history.estimatedReplays,
  for (final entry in history.years.entries) [entry.key, _summary(entry.value)],
]);

List<Object> _summary(ViewingSummary summary) => [
  summary.year,
  summary.movies,
  summary.episodes,
  summary.series,
  summary.completed,
  summary.activeDays,
  summary.unknownDuration,
  summary.total,
  summary.longestStreak,
  summary.months,
  summary.weekdays,
  summary.hours,
  for (final ranking in [summary.genres, summary.titles])
    [
      for (final e in ranking.entries) [e.key, e.value],
    ],
  [
    for (final e in summary.days.entries) [e.key.toIso8601String(), e.value.seconds, e.value.items],
  ],
];

Future<ViewingHistory> _process(
  _Scenario scenario,
  List<Uint8List> pages,
  Uint8List empty,
  String mode,
  String libraryPath,
) async {
  final native = mode == 'worker Rust';
  final processor = HistoryProcessor(background: mode != 'inline Dart', libraryPath: native ? libraryPath : null);
  final latency = Duration(milliseconds: scenario.delayMs);
  Future<Uint8List> fetch(Uint8List page) => Future.delayed(latency, () => page);
  try {
    // Match the loader's initial probe, then overlap up to three requests.
    // Ingest in request order, regardless of the simulated completion order.
    int? total;
    for (var i = 0; i < pages.length;) {
      final count = i == 0 ? 1 : math.min(3, pages.length - i);
      final batch = pages.sublist(i, i + count);
      final ready = latency == Duration.zero ? batch : await Future.wait(batch.map(fetch));
      for (final bytes in ready) {
        final page = await processor.addPage(bytes, offset: i * _stride, resumable: false, expectedTotal: total);
        if (page.length != _stride || page.total != scenario.size) {
          throw StateError('$mode: invalid watched page $i');
        }
        total = page.total;
        i++;
      }
    }
    final resume = await processor.addPage(
      latency == Duration.zero ? empty : await fetch(empty),
      offset: 0,
      resumable: true,
    );
    if (resume.length != 0 || resume.total != 0 || (await processor.missingParents()).isNotEmpty) {
      throw StateError('$mode: unexpected resume or parent metadata');
    }
    final history = await processor.finish();
    if (processor.inBackground != (mode != 'inline Dart') || processor.rustPages != (native ? pages.length + 1 : 0)) {
      throw StateError(
        '$mode on ${scenario.label}: background=${processor.inBackground}, '
        'Rust pages=${processor.rustPages}/${pages.length + 1}',
      );
    }
    return history;
  } finally {
    processor.close();
  }
}

Map<String, num> _stats(Iterable<int> micros) {
  final sorted = micros.toList()..sort();
  final n = sorted.length;
  return {
    'n': n,
    'p50_ms': (sorted[(n - 1) ~/ 2] + sorted[n ~/ 2]) / 2000,
    'p95_ms': sorted[(0.95 * n).ceil() - 1] / 1000,
  };
}

Future<Map<String, Object>> _run(_Scenario scenario, String dll, int warmups, int runs, List<String> modes) async {
  final pages = [for (int i = 0; i < scenario.size; i += _stride) _page(scenario, i)];
  final empty = _page(scenario, 0, resumable: true);
  final first = <String, double>{};
  final samples = {for (final mode in modes) mode: <_Sample>[]};
  String? reference;
  for (var round = 0; round < warmups + runs; round++) {
    for (var position = 0; position < modes.length; position++) {
      final mode = modes[(round + position) % modes.length];
      // Let pending callbacks drain between runs, outside the measured interval.
      await Future<void>.delayed(Duration.zero);
      var previous = 0, overrun = 0, ticks = 0;
      void observe(int now) {
        overrun = math.max(overrun, now - previous - _probe.inMicroseconds);
        previous = now;
      }

      final clock = Stopwatch()..start();
      final timer = Timer.periodic(_probe, (_) {
        observe(clock.elapsedMicroseconds);
        ticks++;
      });
      final ViewingHistory result;
      try {
        result = await _process(scenario, pages, empty, mode, dll);
      } finally {
        clock.stop();
        timer.cancel();
      }
      // Include the terminal gap. Inline work may prevent every timer callback.
      final micros = clock.elapsedMicroseconds;
      observe(micros);
      final signature = historySignature(result);
      reference ??= signature;
      if (signature != reference ||
          result.items != scenario.size ||
          result.countedItems != scenario.size ||
          result.estimatedReplays != 6 * scenario.size ||
          result.years[2025]?.titles.length != 10) {
        throw StateError('Output mismatch in ${scenario.label}, $mode, round $round');
      }
      if (round == 0) first[mode] = micros / 1000;
      if (round >= warmups) samples[mode]!.add((micros: micros, overrun: overrun, ticks: ticks));
    }
  }
  return {
    'items': scenario.size,
    'played_pages': pages.length,
    'resumable_pages': 1,
    'played_bytes': pages.fold<int>(0, (sum, page) => sum + page.length),
    'latency_per_request_ms': scenario.delayMs,
    'ordered_results_equal': true,
    'cross_backend_comparison': modes.length > 1,
    'backends_verified': true,
    'modes': {
      for (final entry in samples.entries)
        entry.key: {
          'first_run_ms': first[entry.key]!,
          'elapsed': _stats(entry.value.map((s) => s.micros)),
          'max_timer_overrun_per_run': _stats(entry.value.map((s) => s.overrun)),
          'samples': [
            for (final s in entry.value) [s.micros, s.overrun, s.ticks],
          ],
        },
    },
  };
}

int? _processPeakRss() {
  try {
    final bytes = ProcessInfo.maxRss;
    return bytes > 0 ? bytes : null;
  } on UnsupportedError {
    return null;
  }
}

Future<void> main(List<String> args) async {
  // Run one mode in a fresh process to measure peak RSS and cumulative
  // processor time independently. Default runs compare all outputs in order.
  const isolated = {'--inline': 'inline Dart', '--dart': 'worker Dart', '--rust': 'worker Rust'};
  final selected = args.length == 2 ? isolated[args[1]] : null;
  final modes = selected == null ? _modes : [selected];
  if (!Platform.isWindows ||
      args.isEmpty ||
      args.length > 2 ||
      (args.length == 2 && args[1] != '--quick' && selected == null) ||
      !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(args.first) ||
      !args.first.toLowerCase().endsWith('.dll') ||
      !File(args.first).existsSync()) {
    stderr.writeln(
      'Usage on Windows: benchmark_viewing_history <trusted-absolute-dll-path> [--quick|--inline|--dart|--rust]',
    );
    exitCode = 64;
    return;
  }
  final quick = args.length == 2 && args[1] == '--quick';
  final warmups = quick ? 1 : 4;
  final runs = quick ? 3 : 36;
  final output = <String, Object>{
    'warmups_per_mode': warmups,
    'timed_runs_per_mode': runs,
    'first_run': 'First warmup in each scenario, shared process. Does not include process startup.',
    'timer': 'Largest main-isolate callback gap above 16 ms, including terminal gap. Not a frame rate.',
    'sample_columns': ['elapsed_us', 'max_timer_overrun_us', 'timer_callbacks'],
    'fixture_utc_offset_minutes': DateTime(2025).timeZoneOffset.inMinutes,
    'scenarios': {
      for (final scenario in _scenarios) scenario.label: await _run(scenario, args.first, warmups, runs, modes),
    },
    // Only attribute the peak to one mode when it ran in isolation.
    if (_processPeakRss() case final int peak) 'whole_process_peak_rss_bytes': peak,
  };
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(output));
}
