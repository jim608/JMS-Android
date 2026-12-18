import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/models/playback/tv_playback_model.dart';
import 'package:jms/providers/playback_performance_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/playback_comparison.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/util/diagnostic_event.dart';

class PlaybackComparisonPanel extends ConsumerStatefulWidget {
  const PlaybackComparisonPanel({super.key});

  @override
  ConsumerState<PlaybackComparisonPanel> createState() => _ComparisonState();
}

class _ComparisonState extends ConsumerState<PlaybackComparisonPanel>
    with WidgetsBindingObserver {
  ReplayPass? pass;
  bool cancel = false;
  bool interrupted = false;
  Object? source;
  List<ReplayMeasurement> results = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) cancel = true;
  }

  @override
  void dispose() {
    cancel = true;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _start() async {
    final controller = ref.read(videoPlayerProvider);
    final model = ref.read(playBackModel);
    final player = controller.comparisonPlayer;
    if (pass != null || player == null || model == null) return;
    final state = ref.read(mediaPlaybackProvider);
    final work = ref.read(ambientWorkProvider);
    final ambient =
        ref.read(videoPlayerSettingsProvider).ambientBlur &&
        work != AmbientWork.suspended;
    final subtitles = !{
      DiagnosticSubtitle.off,
      DiagnosticSubtitle.unknown,
    }.contains(controller.activeSubtitleKind);
    final test = ref.read(comparisonWorkProvider.notifier);
    if (test.state != null) return;
    source = controller.ambientFrameSource;
    setState(() {
      results = const [];
      cancel = interrupted = false;
      pass = ReplayPass.baseline;
    });
    try {
      if (model is TvPlaybackModel ||
          model.isAudioPlayback ||
          !state.playing ||
          state.buffering ||
          state.position.inSeconds < 8 ||
          state.duration - state.position < const Duration(seconds: 5)) {
        return;
      }
      test.state = work;
      results = await player.compareSegment(
        ambient: ambient,
        subtitles: subtitles,
        allowed: () =>
            controller.ref.mounted &&
            !controller.syncPlayActive &&
            identical(source, controller.ambientFrameSource) &&
            identical(model, controller.ref.read(playBackModel)),
        cancelled: () => cancel,
        onPass: (next) {
          if (!mounted) return;
          test.state = next == ReplayPass.withoutAmbient
              ? AmbientWork.suspended
              : work;
          setState(() => pass = next);
        },
      );
    } catch (_) {
      results = const [];
    } finally {
      if (test.mounted) test.state = null;
      if (mounted) {
        setState(() {
          interrupted = results.isEmpty;
          pass = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(playBackModel);
    final controller = ref.watch(videoPlayerProvider);
    if (kIsWeb ||
        model == null ||
        model is TvPlaybackModel ||
        model.isAudioPlayback ||
        controller.comparisonPlayer == null ||
        controller.syncPlayActive) {
      return const SizedBox.shrink();
    }
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    String label(ReplayPass value) => switch (value) {
      ReplayPass.baseline => zh ? '原設定' : 'Current',
      ReplayPass.withoutAmbient => zh ? '暫停環境光' : 'Ambient off',
      ReplayPass.withoutSubtitles => zh ? '隱藏字幕' : 'Subtitles hidden',
    };
    String comparison(ReplayMeasurement result) {
      final baseline = results.first.drops;
      final drops = result.drops;
      if (result.pass == ReplayPass.baseline || baseline == null || drops == null) return '';
      final delta = drops - baseline;
      return zh
          ? '（較原設定${delta > 0 ? '+' : ''}$delta 幀）'
          : ' (${delta > 0 ? '+' : ''}$delta vs current)';
    }
    final same = identical(source, controller.ambientFrameSource);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: Colors.white),
          onPressed: pass == null ? _start : () => cancel = true,
          icon: Icon(pass == null ? Icons.replay : Icons.stop),
          label: Text(
            pass == null
                ? (zh ? '比較最近 6 秒的卡頓' : 'Compare the last 6 seconds')
                : '${label(pass!)} · ${zh ? '取消' : 'Cancel'}',
          ),
        ),
        if (pass == null && same && interrupted)
          Text(
            zh
                ? '測試中斷。請開啟字幕或環境光，播放至少 8 秒後重試。'
                : 'Test interrupted. Enable subtitles or ambient light and play for at least 8 seconds.',
          ),
        if (same && results.isNotEmpty) ...[
          Text(
            zh
                ? '各輪掉幀數與緩衝時間（— 表示無讀值）'
                : 'Dropped frames and buffering per pass (— if unavailable)',
          ),
          for (final result in results)
            Text(
              '${label(result.pass)} · ${result.drops ?? '—'} · ${result.buffering.inMilliseconds} ms${comparison(result)}',
            ),
        ],
      ],
    );
  }
}
