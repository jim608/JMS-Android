import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/remote_control_provider.dart';
import 'package:jms/providers/remote_play_now_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/playback_handoff.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/util/bitrate_helper.dart';

class RemotePlaybackTools extends ConsumerStatefulWidget {
  const RemotePlaybackTools({super.key, required this.state});
  final RemoteControlState state;
  @override
  ConsumerState<RemotePlaybackTools> createState() => _RemotePlaybackToolsState();
}

class _RemotePlaybackToolsState extends ConsumerState<RemotePlaybackTools> {
  bool _busy = false;
  String? _error;
  String t(String zh, String en) => Localizations.localeOf(context).languageCode == 'zh' ? zh : en;
  bool valid(RemoteTarget t) {
    if (!mounted) return false;
    final state = ref.read(remoteControlProvider).controller;
    return state.canControl && state.target?.samePlayback(t) == true && state.failure == null;
  }

  Future<void> _pull(RemoteTarget target) async {
    if (_busy || !valid(target)) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final route = ModalRoute.of(context);
    final controls = ref.read(remoteControlProvider.notifier);
    final local = ref.read(remotePlaybackPortProvider);
    final player = ref.read(remotePlayNowProvider);
    final message = t('未確認接力完成，請檢查兩台裝置的播放狀態。', 'Transfer not confirmed. Check playback on both devices.');
    setState(() {
      _busy = true;
      _error = null;
    });
    bool ok = false;
    try {
      final before = ref.read(playBackModel);
      if (before != null && local.snapshot == null) return;
      ok = await PlaybackHandoff.pull(
        origin: target,
        local: local,
        canStartLocal: () => mounted && identical(ref.read(playBackModel), before),
        selected: () => mounted ? ref.read(remoteControlProvider).controller.target : null,
        available: () => valid(target) && identical(ref.read(remotePlayNowProvider), player) && player.available,
        refresh: controls.refresh,
        open: player.open,
        pause: () async {
          await controls.dispatch(const RemoteAction.pause());
          for (int i = 0; i < 16 && valid(target); i++) {
            final state = ref.read(remoteControlProvider).controller;
            if (state.target?.paused == true && state.status == RemoteCommandStatus.confirmed) return;
            await Future<void>.delayed(const Duration(milliseconds: 500));
            if (i.isEven && valid(target)) await controls.refresh();
          }
          throw StateError('unconfirmed');
        },
      );
    } catch (_) {
      ok = false;
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          if (!ok) _error = message;
        });
        if (ok && route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        } else if (!ok && route?.isCurrent == false && messenger?.mounted == true) {
          messenger!.showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final target = state.target!;
    final playing = ref.watch(mediaPlaybackProvider.select((s) => s.playing));
    final item = ref.watch(playBackModel.select((m) => m?.item.id));
    final canReceive = item == null || (!playing && item == target.binding?.itemId);
    final enabled = !_busy && state.failure == null;
    final audio = state.audioTracks;
    final controls = ref.read(remoteControlProvider.notifier);
    void send(RemoteAction a) {
      if (enabled && valid(target)) unawaited(controls.dispatch(a));
    }

    final delay = target.subtitleOffset?.inMilliseconds ?? 0;
    void setDelay(int ms) => send(
      RemoteAction.subtitleOffset(Duration(milliseconds: ms.clamp(-60000, 60000)), subtitleIndex: target.subtitleIndex),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (target.supportsAudio && audio.isNotEmpty)
          DropdownButtonFormField<RemoteSubtitle>(
            key: ValueKey((target.binding, target.audioIndex, audio)),
            initialValue: audio.where((s) => s.index == target.audioIndex).firstOrNull,
            isExpanded: true,
            decoration: InputDecoration(labelText: t('音軌', 'Audio')),
            items: [
              for (final track in audio)
                DropdownMenuItem(
                  value: track,
                  child: Text(track.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: !enabled
                ? null
                : (s) {
                    if (s != null) send(RemoteAction.audio(s.index));
                  },
          ),
        if (target.supportsQuality)
          DropdownButtonFormField<Bitrate>(
            key: ValueKey((target.binding, target.quality)),
            initialValue: target.qualityOptions.contains(target.quality) ? target.quality : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: t('畫質', 'Quality')),
            items: [
              for (final rate in target.qualityOptions.toSet())
                DropdownMenuItem(value: rate, child: Text(rate.label(context))),
            ],
            onChanged: !enabled
                ? null
                : (s) {
                    if (s != null) send(RemoteAction.quality(s));
                  },
          ),
        if (target.supportsSubtitleOffset)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('${t('字幕偏移', 'Subtitle timing')}  $delay ms'),
              IconButton(
                tooltip: '−100 ms',
                onPressed: enabled && delay > -60000 ? () => setDelay(delay - 100) : null,
                icon: const Icon(Icons.remove),
              ),
              IconButton(
                tooltip: '+100 ms',
                onPressed: enabled && delay < 60000 ? () => setDelay(delay + 100) : null,
                icon: const Icon(Icons.add),
              ),
              IconButton(
                tooltip: t('歸零', 'Reset'),
                onPressed: enabled && delay != 0 ? () => setDelay(0) : null,
                icon: const Icon(Icons.restart_alt),
              ),
            ],
          ),
        if (target.positionTicks != null && (_busy || canReceive))
          OutlinedButton.icon(
            onPressed: enabled ? () => _pull(target) : null,
            icon: const Icon(Icons.move_to_inbox_outlined),
            label: Text(_busy ? t('正在接力…', 'Transferring…') : t('接回此裝置', 'Continue on this device')),
          ),
        if (_error != null) Text(_error!),
      ],
    );
  }
}
