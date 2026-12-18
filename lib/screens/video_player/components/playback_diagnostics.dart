import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/playback_performance_provider.dart';
import 'package:jms/providers/settings/performance_priority_provider.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/screens/video_player/components/playback_comparison_panel.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/util/build_info.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/playback_diagnostics.dart';
import 'package:jms/widgets/shared/ambient_blur.dart';
import 'package:jms/widgets/shared/ambient_controls.dart';
import 'package:jms/widgets/shared/ambient_sample_preview.dart';

final playbackDiagnosticsVisibleProvider =
    StateProvider.autoDispose<bool>((ref) => false);

class _PerformanceSummary extends ConsumerWidget {
  const _PerformanceSummary({required this.ambientEnabled, required this.ambientRunning});

  final bool ambientEnabled;
  final bool ambientRunning;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sample = ref.watch(playbackPerformanceProvider);
    final priority = ref.watch(performancePriorityProvider);
    final work = ref.watch(ambientWorkProvider);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    String label(String chinese, String english) => zh ? chinese : english;
    final hint = switch (sample.hint) {
      PlaybackHint.waiting => label('尚無可比較的掉幀資料。', 'No comparable frame counts yet.'),
      PlaybackHint.stable => label('最近一次取樣未見明顯掉幀。', 'No substantial drops in the latest sample.'),
      PlaybackHint.buffering => label('曾等待緩衝，資料不足以判斷原因。', 'Buffering detected. Its cause is unclear.'),
      PlaybackHint.network => label('緩衝不足 1.5 秒，可能是網路或伺服器供應不及。請檢查連線。',
          'Less than 1.5 s buffered. The network or server may be too slow. Check the connection.'),
      PlaybackHint.transcode => label('轉碼串流緩衝不足 1.5 秒。請檢查伺服器轉碼速度與網路。',
          'Less than 1.5 s buffered while transcoding. Check server transcode speed and the network.'),
      PlaybackHint.decode => label('解碼器回報掉幀，可能是解碼跟不上。請確認是否使用硬體解碼。',
          'The decoder reported drops. Check whether hardware decoding is active.'),
      PlaybackHint.rendering => label('輸出掉幀，可能是解碼或畫面合成跟不上。', 'Output drops may indicate decoding or compositing load.'),
    };
    final dropped = sample.hint == PlaybackHint.decode || sample.hint == PlaybackHint.rendering;
    final message = [
      hint,
      if (dropped) label('近期一次取樣掉了 ${sample.drops} 幀。', 'One recent sample lost ${sample.drops} frames.'),
      if (dropped && sample.ass)
        label('當時使用 ASS 字幕，可切換字幕比較渲染負擔。', 'ASS was active. Compare another subtitle track to check rendering load.'),
      if (ambientEnabled && priority)
        label('效能優先模式已暫停環境光。', 'Performance priority has suspended ambient light.')
      else if (ambientEnabled && work == AmbientWork.suspended)
        label('持續掉幀，已暫停環境光。播放穩定後會逐步恢復。', 'Ambient light paused after repeated drops. It will recover gradually.')
      else if (ambientEnabled && work == AmbientWork.reduced)
        label('環境光已降低取樣頻率與解析度。', 'Ambient light is sampling less often at lower resolution.')
      else if (dropped && ambientRunning)
        label('可開啟效能優先模式，檢查環境光的影響。', 'Try performance priority to isolate ambient load.'),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(message.join('\n'), style: const TextStyle(fontSize: 14, color: Colors.white)),
    );
  }
}

class PlaybackDiagnostics extends ConsumerStatefulWidget {
  final AmbientBlurDiagnostics ambient;
  final ValueNotifier<AmbientComposition> composition;

  const PlaybackDiagnostics(
      {super.key, required this.ambient, required this.composition});

  @override
  ConsumerState<PlaybackDiagnostics> createState() =>
      _PlaybackDiagnosticsState();
}

class _PlaybackDiagnosticsState extends ConsumerState<PlaybackDiagnostics>
    with WidgetsBindingObserver {
  final _frames = PlaybackFrameSamples();
  Timer? _timer;
  bool _visible = false;
  bool _reading = false;
  bool _sampling = false;
  bool _active = true;
  Map<String, String> _values = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    if (_sampling) {
      SchedulerBinding.instance.removeTimingsCallback(_frames.add);
      _sampling = false;
    }
    widget.ambient.enabled = false;
  }

  void _start() {
    _stop();
    if (!_visible || !_active) return;
    _frames.clear();
    widget.ambient.enabled = true;
    SchedulerBinding.instance.addTimingsCallback(_frames.add);
    _sampling = true;
    _read();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _read());
  }

  Future<void> _read() async {
    if (_reading || !_active || !_visible) return;
    _reading = true;
    try {
      final values = await ref.read(videoPlayerProvider).playbackDiagnostics();
      if (!mounted || !_visible || !_active) return;
      if (!kIsWeb) {
        values['process RSS (not GPU memory)'] =
            '${(ProcessInfo.currentRss / 1048576).toStringAsFixed(1)} MiB';
      }
      setState(() => _values = values
          .map((key, value) => MapEntry(key, safeDiagnosticValue(value))));
    } catch (_) {
      if (mounted && _visible) setState(() => _values = {'runtime': 'unknown'});
    } finally {
      _reading = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    _start();
  }

  @override
  void dispose() {
    _stop();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(playbackDiagnosticsVisibleProvider, (previous, next) {
      _visible = next;
      _start();
    });
    if (!ref.watch(playbackDiagnosticsVisibleProvider)) {
      return const SizedBox.shrink();
    }
    final enabled = ref.watch(
        videoPlayerSettingsProvider.select((settings) => settings.ambientBlur));
    final refreshRate = View.of(context).display.refreshRate;
    final ambient = widget.ambient;
    String milliseconds(int? micros) =>
        micros == null ? 'unknown' : '${(micros / 1000).toStringAsFixed(2)} ms';
    return Align(
      alignment: Alignment.topRight,
      child: SafeArea(
        child: Material(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: 390,
                maxHeight: MediaQuery.sizeOf(context).height * 0.7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: context.localized.jmsPlaybackDiagnostics,
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () {
                    ref
                        .read(playbackDiagnosticsVisibleProvider.notifier)
                        .state = false;
                  },
                ),
                if (_visible)
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(10),
                      child: DefaultTextStyle(
                        style:
                            const TextStyle(color: Colors.white, fontSize: 11),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(JmsBuildInfo.id),
                            _PerformanceSummary(ambientEnabled: enabled, ambientRunning: ambient.running),
                            const PlaybackComparisonPanel(),
                            if (enabled) ...[
                              const AmbientControls(),
                              Text(context.localized.jmsAmbientPreview),
                              ValueListenableBuilder<AmbientSamplePreview?>(
                                valueListenable: ambient.preview,
                                builder: (context, sample, child) => sample ==
                                        null
                                    ? Text(context.localized.jmsAmbientWaiting)
                                    : RepaintBoundary(
                                        child: CustomPaint(
                                            size: const Size(128, 72),
                                            painter:
                                                AmbientPreviewPainter(sample))),
                              ),
                              Text(
                                  'source: ${ambient.source}; ${ambient.sampleStatus}; ${ambient.contentChange}'),
                              Text(
                                  'preview age: ${ambient.preview.value == null ? 'unknown' : '${DateTime.now().difference(ambient.preview.value!.capturedAt).inSeconds}s'}; '
                                  'available background: ${ambient.backgroundFraction < 0 ? 'unknown' : '${(ambient.backgroundFraction * 100).toStringAsFixed(1)}%'}'),
                              if (ambient.backgroundFraction >= 0 &&
                                  ambient.backgroundFraction < 0.01)
                                Text(context.localized.jmsAmbientNoSpace),
                            ],
                            const Text(
                                'media_kit fork: ${JmsBuildInfo.mediaKitRevision}'),
                            Text(context.localized.jmsDiagnosticHelp),
                            for (final entry in _values.entries)
                              Text('${entry.key}: ${entry.value}'),
                            Text(
                                'display: ${refreshRate > 0 ? '${refreshRate.toStringAsFixed(1)} Hz' : 'unknown'}'),
                            Text(
                                'Flutter last 600 frames: ${_frames.summary(refreshRate)}'),
                            Text(
                                'ambient: ${enabled ? (ambient.running ? 'running' : 'suspended') : 'off'}; '
                                'copy: toImage → blur → toImage; ${ambient.size} px'),
                            Text(
                                'capture: ${milliseconds(ambient.captureMicros)}; blur/image: ${milliseconds(ambient.blurMicros)}'),
                            Text(
                                'samples ${ambient.captures}; failures ${ambient.failures}; in-flight ${ambient.inFlight}'),
                            Text(
                                'images allocated/released: ${ambient.allocated}/${ambient.released}; '
                                'retained ${ambient.retainedBytes} B; peak estimate ${ambient.peakImageBytes} B (not GPU)'),
                            ValueListenableBuilder<AmbientComposition>(
                              valueListenable: widget.composition,
                              builder: (context, mode, child) =>
                                  DropdownButton<AmbientComposition>(
                                isExpanded: true,
                                value: mode,
                                items: [
                                  DropdownMenuItem(
                                      value: AmbientComposition.direct,
                                      child: Text(
                                          context.localized.jmsAmbientDirect)),
                                  DropdownMenuItem(
                                      value: AmbientComposition.previous,
                                      child: Text(context
                                          .localized.jmsAmbientPrevious)),
                                  DropdownMenuItem(
                                      value: AmbientComposition.legacy,
                                      child: Text(
                                          context.localized.jmsAmbientLegacy)),
                                ],
                                onChanged: (value) {
                                  if (value != null) {
                                    widget.composition.value = value;
                                  }
                                  _frames.clear();
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
