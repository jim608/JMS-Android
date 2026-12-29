// Android AOT lab entry point. Run only with synthetic fixtures. Every route
// uses the same rendering workload and the same production history processor.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import 'package:jms/services/viewing_history.dart';
import 'package:jms/util/subtitle_cues.dart';
import 'package:jms/widgets/shared/viewing_recap.dart';

import 'benchmark_subtitle_cues.dart' show subtitleFixture;
import 'benchmark_viewing_history.dart' show distinctHistoryPages, historySignature;

// Set JMS_LAB_SUBTITLES to measure 20k SRT cues during the same scroll.
// The eligible Rust route requires the matching packaged library.
const _subtitles = bool.fromEnvironment('JMS_LAB_SUBTITLES');

void main() {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final mode = binding.platformDispatcher.defaultRouteName.replaceFirst('/', '');
  if (!const ['inline', 'dart', 'rust', 'idle'].contains(mode)) {
    throw ArgumentError('Expected /inline, /dart, /rust or /idle');
  }
  runApp(MaterialApp(initialRoute: '/', debugShowCheckedModeBanner: false, home: _Run(mode)));
}

class _Run extends StatefulWidget {
  const _Run(this.mode);
  final String mode;

  @override
  State<_Run> createState() => _RunState();
}

class _RunState extends State<_Run> with SingleTickerProviderStateMixin {
  final pages = distinctHistoryPages();
  late final track = subtitleFixture(false, 20000);
  final scroll = ScrollController();
  final ticks = <int>[];
  final timings = <FrameTiming>[];
  late final animation = AnimationController(vsync: this, duration: const Duration(seconds: 3))..addListener(_scroll);
  ViewingHistory? snapshot;

  void _scroll() {
    if (!scroll.hasClients || SchedulerBinding.instance.schedulerPhase != SchedulerPhase.transientCallbacks) return;
    ticks.add(SchedulerBinding.instance.currentSystemFrameTimeStamp.inMicroseconds);
    scroll.jumpTo(scroll.position.maxScrollExtent * animation.value);
  }

  Future<ViewingHistory> _load(String mode) async {
    final processor = HistoryProcessor(
      background: mode != 'inline',
      libraryPath: mode == 'rust' ? 'android:bundled' : null,
    );
    try {
      for (var i = 0; i < pages.length - 1; i++) {
        await processor.addPage(pages[i], offset: i * 200, expectedTotal: 8000, resumable: false);
      }
      await processor.addPage(pages.last, offset: 0, resumable: true);
      if ((await processor.missingParents()).isNotEmpty) throw StateError('Bad fixture');
      final result = await processor.finish();
      if (processor.rustPages != (mode == 'rust' ? pages.length : 0) ||
          processor.inBackground != (mode != 'inline') ||
          result.items != 8000 ||
          result.estimatedReplays != 48000) {
        throw StateError('Backend or result mismatch');
      }
      return result;
    } finally {
      processor.close();
    }
  }

  Future<List<SubtitleLine>> _decode(String mode) async {
    if (mode == 'inline') return parseSubtitleLines(utf8.decode(track));
    // The format hint controls native eligibility. Both modes parse the
    // exact same SubRip bytes and dispatch to a worker.
    final decoded = await decodeSubtitleTrack(track, subRip: mode == 'rust');
    if (decoded.usedRust != (mode == 'rust')) throw StateError('Unexpected subtitle backend');
    return decoded.lines;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  Future<void> _measure() async {
    final mode = widget.mode;
    final hz = View.of(context).display.refreshRate;
    final budget = 1000000 / hz;
    final binding = SchedulerBinding.instance;
    final collect = timings.addAll;
    binding.addTimingsCallback(collect);
    try {
      snapshot = await _load('dart');
      final signature = historySignature(snapshot!);
      if (_subtitles && track.length < 96 * 1024) throw StateError('Small fixture');
      final hash = sha256.convert(utf8.encode(signature)).toString();
      setState(() {});
      await Future<void>.delayed(const Duration(seconds: 2));
      // Discard the first round. No input or network is involved.
      for (int round = 0; round <= 4; round++) {
        scroll.jumpTo(0);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        ticks.clear();
        timings.clear();
        final moving = animation.forward(from: 0);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        final loads = <int>[];
        var result = snapshot!;
        final tracks = <List<SubtitleLine>>[];
        for (int i = 0; i < 2 && mode != 'idle'; i++) {
          if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 550));
          final clock = Stopwatch()..start();
          if (_subtitles) {
            tracks.add(await _decode(mode));
          } else {
            result = await _load(mode);
          }
          loads.add(clock.elapsedMicroseconds);
          if (!_subtitles) setState(() => snapshot = result);
        }
        await moving;
        // Timings callbacks are batched on release builds.
        await Future<void>.delayed(const Duration(milliseconds: 1250));
        if (historySignature(result) != signature || ticks.length < 2) throw StateError('Invalid run');
        for (final lines in tracks) {
          if (lines.length != 20000) throw StateError('Missing subtitles');
          for (final (i, cue) in lines.indexed) {
            if (cue.start != Duration(seconds: i * 2) || cue.text != '字幕 $i, café 🎬') {
              throw StateError('Subtitle mismatch');
            }
          }
        }
        final active = timings.where((t) {
          final start = t.timestampInMicroseconds(FramePhase.vsyncStart);
          return start >= ticks.first && start <= ticks.last;
        }).toList();
        if (active.isEmpty) throw StateError('No matching frame timings');
        final gaps = [for (int i = 1; i < ticks.length; i++) ticks[i] - ticks[i - 1]];
        final missed = gaps.fold<int>(0, (sum, gap) => sum + math.max(0, (gap / budget).round() - 1));
        final stats = {
          'mode': mode,
          'work': _subtitles ? 'subtitles' : 'history',
          'round': round,
          'signature': hash,
          'hz': hz,
          'loadUs': loads,
          'durationUs': ticks.last - ticks.first,
          'ticks': ticks.length,
          'estimatedMissedSlots': missed,
          'gapP95Us': _p95(gaps),
          'maxGapUs': gaps.last,
          'frames': active.length,
          'uiP95Us': _p95(active.map((f) => f.buildDuration.inMicroseconds).toList()),
          'rasterP95Us': _p95(active.map((f) => f.rasterDuration.inMicroseconds).toList()),
          'overBudget': active
              .where((f) => f.buildDuration.inMicroseconds > budget || f.rasterDuration.inMicroseconds > budget)
              .length,
          'rss': ProcessInfo.currentRss,
          'maxRss': ProcessInfo.maxRss,
        };
        print('JMS_FRAME ${jsonEncode(stats)}');
      }
      print('JMS_FRAME_END');
    } catch (e, st) {
      print('JMS_FRAME_FAILED $e $st');
    } finally {
      binding.removeTimingsCallback(collect);
    }
  }

  int _p95(List<int> values) {
    values.sort();
    return values[(values.length * .95).ceil() - 1];
  }

  @override
  void dispose() {
    animation.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final history = snapshot;
    return Scaffold(
      body: history == null
          ? const SizedBox.shrink()
          : ListView.builder(
              controller: scroll,
              padding: const EdgeInsets.all(12),
              itemCount: 8,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: ViewingRecap(summary: history.years[2025]!, history: history, isCurrent: () => true),
              ),
            ),
    );
  }
}
