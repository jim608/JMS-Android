import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jms/providers/remote_control_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/services/remote_media_session.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';

/// Only active while the handset controller is open. A local playback start,
/// account switch, failure or receiver change immediately revokes the lease.
class RemoteLockScreen extends ConsumerStatefulWidget {
  const RemoteLockScreen({super.key, required this.target});
  final RemoteTarget target;
  @override
  ConsumerState<RemoteLockScreen> createState() => _RemoteLockScreenState();
}

class _RemoteLockScreenState extends ConsumerState<RemoteLockScreen> {
  RemoteMediaSession? session;
  MediaControlsWrapper? player;
  bool _valid(RemoteTarget t) {
    if (!mounted || ref.read(mediaPlaybackProvider).playing) return false;
    if (ref.read(playBackModel) != null) {
      final paused = ref.read(remotePlaybackPortProvider).snapshot;
      if (paused == null || !paused.paused || paused.binding.itemId != t.binding?.itemId) return false;
    }
    final view = ref.read(remoteControlProvider);
    final state = view.controller;
    return view.failure == null && state.failure == null && state.canControl && state.target?.samePlayback(t) == true;
  }

  void _detach() {
    final delegate = session;
    delegate?.close();
    if (player != null && identical(player!.systemControls.inner, delegate)) {
      player!.systemControls.inner = player!;
    }
    player = null;
    session = null;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  void didUpdateWidget(RemoteLockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (session == null) return;
    if (!_valid(session!.target)) {
      _detach();
    } else {
      session!.update(widget.target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    ref.listen(playBackModel, (before, after) {
      if (!identical(before, after) && session != null) setState(_detach);
    });
    ref.listen(mediaPlaybackProvider.select((v) => v.playing), (_, playing) {
      if (playing && session != null) setState(_detach);
    });
    if (ref.watch(mediaPlaybackProvider.select((s) => s.playing))) return const SizedBox.shrink();
    if (ref.watch(playBackModel) != null && !_valid(widget.target)) return const SizedBox.shrink();
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(zh ? '鎖定畫面遙控' : 'Lock screen remote'),
      subtitle: Text(zh ? '保持遙控器開啟，鎖屏後仍可播放與暫停。' : 'Keep this remote open to control playback when locked.'),
      value: session != null,
      onChanged: (v) {
        setState(() {
          _detach();
          if (!v || !_valid(widget.target)) return;
          player = ref.read(videoPlayerProvider);
          session = RemoteMediaSession(
            widget.target,
            _valid,
            (a) => ref.read(remoteControlProvider.notifier).dispatch(a),
            () {
              if (mounted) setState(_detach);
            },
          );
          player!.systemControls.inner = session!;
        });
      },
    );
  }
}
