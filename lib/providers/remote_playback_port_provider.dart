import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/models/playback/transcode_playback_model.dart';
import 'package:jms/services/remote_control/native_remote_tracks.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/primary_subtitle_selection_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/services/remote_control/remote_receiver.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';

final remotePlaybackPortProvider = Provider<RemotePlaybackPort>((ref) {
  ref.watch(userProvider.select((value) => (value?.id, value?.credentials)));
  final port = JmsRemotePlaybackPort(ref, ref.read(userProvider));
  ref.onDispose(port.invalidate);
  return port;
});

/// Keeps remote input on the same player, subtitle owner and seek rules as UI.
class JmsRemotePlaybackPort
    implements
        RemotePlaybackPort,
        RemotePlaybackSettings,
        RemotePlaybackCancellation,
        RemoteSubtitleSupport,
        RemotePlaybackForeground {
  JmsRemotePlaybackPort(this.ref, this.owner);
  final Ref ref;
  final AccountModel? owner;
  bool _invalidated = false;
  int _inputEpoch = 0;
  PrimarySubtitleSelectionController? _pendingSubtitleController;
  Object? _pendingSubtitleOwner;

  bool get _current {
    if (_invalidated || owner == null) return false;
    try {
      final user = ref.read(userProvider);
      return user?.id == owner!.id &&
          user?.credentials == owner!.credentials &&
          user?.policy?.isDisabled != true &&
          user?.policy?.enableMediaPlayback != false;
    } catch (_) {
      invalidate();
      return false;
    }
  }

  void invalidate() {
    if (_invalidated) return;
    _invalidated = true;
    cancelPendingInput();
  }

  @override
  void cancelPendingInput() {
    _inputEpoch++;
    final owner = _pendingSubtitleOwner;
    if (owner != null) {
      try {
        _pendingSubtitleController?.cancelOwnedSelection(owner);
      } catch (_) {}
    }
  }

  RemotePlaybackBinding? _binding(PlaybackModel? model) {
    final source = model?.mediaStreams?.currentVersionStream?.id;
    final occurrence = model?.currentPlaylistItemId;
    if (model == null ||
        model.reportingScope?.isCurrent != true ||
        model.isAudioPlayback ||
        source == null ||
        source.isEmpty ||
        occurrence == null) {
      return null;
    }
    return RemotePlaybackBinding(
      itemId: model.item.id,
      mediaSourceId: source,
      playbackId: occurrence,
    );
  }

  @override
  bool get blockedBySyncPlay {
    if (!_current) return true;
    try {
      // A home join owns playback before a wrapper is bound. Once a user
      // leaves, remote cleanup alone must not block the local player.
      final sync = ref.read(syncPlayProvider);
      return sync.busy ||
          sync.preparingPlayback ||
          sync.readyHomeJoin != null ||
          ref.read(syncPlayProvider.notifier).active ||
          ref.read(videoPlayerProvider).syncPlayActive;
    } catch (_) {
      return true;
    }
  }

  @override
  bool get supportsSubtitles {
    if (!_current) return false;
    final active = ref.read(playBackModel) != null
        ? ref.read(videoPlayerProvider).backend
        : null;
    final backend =
        active ?? ref.read(videoPlayerSettingsProvider).wantedPlayer;
    return backend != PlayerOptions.nativePlayer ||
        NativeRemoteTracks.supported;
  }

  @override
  bool get isNativeForeground =>
      _current && ref.read(videoPlayerProvider).nativeForeground;

  @override
  RemotePlaybackSnapshot? get snapshot {
    if (!_current) return null;
    final model = ref.read(playBackModel);
    final binding = _binding(model);
    if (binding == null) return null;
    final media = ref.read(mediaPlaybackProvider);
    if (media.state == VideoPlayerState.disposed ||
        media.errorPlaying ||
        media.completed) {
      return null;
    }
    final player = ref.read(videoPlayerProvider);
    final native = player.backend == PlayerOptions.nativePlayer;
    final confirmed = native ? player.nativeRemoteState : null;
    if (native && confirmed == null) return null;
    final position = confirmed?.position ?? media.position;
    final duration = confirmed?.duration ?? media.duration;
    int? applied;
    if (!native) {
      final subtitle = ref.read(primarySubtitleSelectionProvider);
      if (subtitle.isFor(model, player) &&
          !subtitle.pending &&
          subtitle.error == null) {
        applied = subtitle.appliedIndex;
      }
    }
    return RemotePlaybackSnapshot(
      binding: binding,
      positionTicks: position.inMicroseconds * 10,
      durationTicks: duration > Duration.zero
          ? duration.inMicroseconds * 10
          : null,
      paused: confirmed?.paused ?? player.mpvRemotePaused ?? !media.playing,
      canSeek: duration > Duration.zero,
      subtitleIndex: applied,
      playSessionId: model!.playbackInfo?.playSessionId,
      audioStreamIndex: model.mediaStreams?.defaultAudioStreamIndex,
    );
  }

  (PlaybackModel, MediaControlsWrapper, int, int) _capture(
    RemotePlaybackBinding binding,
  ) {
    if (!_current || blockedBySyncPlay) {
      throw const RemoteControlFailure(RemoteFailureCode.denied);
    }
    final model = ref.read(playBackModel);
    if (model == null || snapshot?.binding != binding) {
      throw const RemoteControlFailure(RemoteFailureCode.stale);
    }
    final player = ref.read(videoPlayerProvider);
    return (model, player, player.playbackStopEpoch, player.rendererGeneration);
  }

  void _after(
    RemotePlaybackBinding binding,
    MediaControlsWrapper player,
    int stopEpoch,
    int rendererGeneration, {
    int? inputEpoch,
  }) {
    if (!_current ||
        (inputEpoch != null && inputEpoch != _inputEpoch) ||
        blockedBySyncPlay ||
        _binding(ref.read(playBackModel)) != binding ||
        snapshot?.binding != binding ||
        player.playbackStopEpoch != stopEpoch ||
        player.rendererGeneration != rendererGeneration ||
        !identical(player, ref.read(videoPlayerProvider))) {
      throw const RemoteControlFailure(RemoteFailureCode.stale);
    }
  }

  bool _allows(
    RemotePlaybackBinding binding,
    MediaControlsWrapper player,
    int stopEpoch,
    int renderer,
    int inputEpoch,
  ) {
    try {
      _after(binding, player, stopEpoch, renderer, inputEpoch: inputEpoch);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> play(RemotePlaybackBinding binding) async {
    final (_, player, stopEpoch, renderer) = _capture(binding);
    final epoch = _inputEpoch;
    await player.playRemotely(
      isCurrent: () => _allows(binding, player, stopEpoch, renderer, epoch),
    );
    _after(binding, player, stopEpoch, renderer, inputEpoch: epoch);
  }

  @override
  Future<void> pause(RemotePlaybackBinding binding) async {
    final (_, player, stopEpoch, renderer) = _capture(binding);
    final epoch = _inputEpoch;
    await player.pauseRemotely(
      isCurrent: () => _allows(binding, player, stopEpoch, renderer, epoch),
    );
    _after(binding, player, stopEpoch, renderer, inputEpoch: epoch);
  }

  @override
  Future<void> seek(Duration position, RemotePlaybackBinding binding) async {
    final (_, player, stopEpoch, renderer) = _capture(binding);
    final epoch = _inputEpoch;
    final current = snapshot;
    if (current == null ||
        !current.canSeek ||
        position.isNegative ||
        position.inMicroseconds * 10 > (current.durationTicks ?? 0)) {
      throw const RemoteControlFailure(RemoteFailureCode.invalidAction);
    }
    await player.seekRemotely(
      position,
      isCurrent: () => _allows(binding, player, stopEpoch, renderer, epoch),
    );
    _after(binding, player, stopEpoch, renderer, inputEpoch: epoch);
  }

  @override
  Future<RemoteSettings?> readSettings(RemotePlaybackBinding binding) async {
    final (model, player, stopEpoch, renderer) = _capture(binding);
    final epoch = _inputEpoch;
    final native = player.backend == PlayerOptions.nativePlayer;
    final tracks = native ? await NativeRemoteTracks.read(model) : null;
    _after(binding, player, stopEpoch, renderer, inputEpoch: epoch);
    if (!identical(model, ref.read(playBackModel)) ||
        (native && tracks == null)) {
      return null;
    }
    final offsets = native ? null : player.subtitleOffsets;
    // MPV may have bound a confirmed initial track before a user selection
    // has populated primarySubtitleSelectionProvider.
    final subtitle = native
        ? tracks?.subtitle
        : snapshot?.subtitleIndex ?? offsets?.boundTrack();
    final applied =
        offsets != null &&
        offsets.primaryAvailable &&
        offsets.boundTrack() == subtitle &&
        !offsets.busy &&
        !offsets.failed;
    final quality = model.bitRateOptions;
    final enabled = quality.entries.where((entry) => entry.value);
    return RemoteSettings(
      audioSupported: native || player.backend == PlayerOptions.libMPV,
      audioIndex: native ? tracks?.audio : player.remoteAudioIndex(model),
      subtitleIndex: subtitle,
      offset: (subtitle ?? -1) < 0
          ? null
          : native
          ? tracks?.offset
          : applied
          ? offsets.primary
          : null,
      options: List.unmodifiable(quality.keys),
      quality: enabled.length == 1 ? enabled.single.key : null,
    );
  }

  static PlaybackModel _choice(
    PlaybackModel model, {
    int? audio,
    int? subtitle,
  }) {
    final streams = model.mediaStreams?.copyWith(
      defaultAudioStreamIndex: audio,
      defaultSubStreamIndex: subtitle,
    );
    return switch (model) {
      DirectPlaybackModel() => model.copyWith(mediaStreams: () => streams),
      TranscodePlaybackModel() => model.copyWith(mediaStreams: () => streams),
      _ => throw const RemoteControlFailure(RemoteFailureCode.unsupported),
    };
  }

  Future<void> _publish(
    PlaybackModel owner,
    PlaybackModel? choice,
    RemotePlaybackBinding binding,
    MediaControlsWrapper player,
    int stopEpoch,
    int renderer,
    int epoch, {
    required bool reload,
  }) async {
    _after(binding, player, stopEpoch, renderer, inputEpoch: epoch);
    if (choice == null || !identical(ref.read(playBackModel), owner)) {
      throw const RemoteControlFailure(RemoteFailureCode.stale);
    }
    if (reload) {
      await ref
          .read(playbackModelHelper)
          .reloadRemote(
            owner,
            choice,
            () => _current && epoch == _inputEpoch && !blockedBySyncPlay,
          );
    } else {
      ref.read(playBackModel.notifier).state = choice;
    }
  }

  Future<void> _nativeSubtitle(
    PlaybackModel model,
    MediaControlsWrapper player,
    int stopEpoch,
    int renderer,
    RemotePlaybackBinding binding,
    int index,
  ) async {
    final epoch = _inputEpoch;
    if (!isNativeForeground) {
      throw const RemoteControlFailure(RemoteFailureCode.unsupported);
    }
    final reload = model.isServerTranscoded;
    if (!reload) {
      final result = await NativeRemoteTracks.read(model, subtitle: index);
      if (result == null) {
        throw const RemoteControlFailure(RemoteFailureCode.unsupported);
      }
      await _waitTrack(
        model,
        player,
        stopEpoch,
        renderer,
        binding,
        epoch,
        subtitle: index,
      );
    }
    await _publish(
      model,
      _choice(model, subtitle: index),
      binding,
      player,
      stopEpoch,
      renderer,
      epoch,
      reload: reload,
    );
  }

  Future<void> _waitTrack(
    PlaybackModel model,
    MediaControlsWrapper player,
    int stopEpoch,
    int renderer,
    RemotePlaybackBinding binding,
    int epoch, {
    int? audio,
    int? subtitle,
  }) async {
    for (var attempt = 0; attempt < 20; attempt++) {
      _after(binding, player, stopEpoch, renderer, inputEpoch: epoch);
      if (!identical(model, ref.read(playBackModel))) {
        throw const RemoteControlFailure(RemoteFailureCode.stale);
      }
      if (player.backend == PlayerOptions.nativePlayer) {
        final tracks = await NativeRemoteTracks.read(model);
        if (tracks != null &&
            (audio == null || tracks.audio == audio) &&
            (subtitle == null || tracks.subtitle == subtitle)) {
          return;
        }
      } else if (audio != null && player.remoteAudioIndex(model) == audio) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw const RemoteControlFailure(RemoteFailureCode.timeoutUnknown);
  }

  @override
  Future<void> applySetting(
    RemoteAction action,
    RemotePlaybackBinding binding,
  ) async {
    final (model, player, stopEpoch, renderer) = _capture(binding);
    final epoch = _inputEpoch;
    final native = player.backend == PlayerOptions.nativePlayer;
    const invalid = RemoteControlFailure(RemoteFailureCode.invalidAction);
    const unsupported = RemoteControlFailure(RemoteFailureCode.unsupported);
    if (native && (!NativeRemoteTracks.supported || !isNativeForeground)) {
      throw unsupported;
    }
    switch (action.type) {
      case RemoteActionType.audio:
        final index = action.audioIndex!;
        if (index < 0 ||
            model.audioStreams?.where((s) => s.index == index).length != 1) {
          throw invalid;
        }
        if (!model.isServerTranscoded) {
          if (native) {
            if (await NativeRemoteTracks.read(model, audio: index) == null) {
              throw unsupported;
            }
          } else if (!await player.selectRemoteAudio(model, index)) {
            throw unsupported;
          }
          await _waitTrack(
            model,
            player,
            stopEpoch,
            renderer,
            binding,
            epoch,
            audio: index,
          );
        }
        await _publish(
          model,
          _choice(model, audio: index),
          binding,
          player,
          stopEpoch,
          renderer,
          epoch,
          reload: model.isServerTranscoded,
        );
      case RemoteActionType.quality:
        if (!model.bitRateOptions.containsKey(action.bitrate)) throw invalid;
        final choice = await model.setQualityOption(
          model.bitRateOptions.map(
            (rate, _) => MapEntry(rate, rate == action.bitrate),
          ),
        );
        await _publish(
          model,
          choice,
          binding,
          player,
          stopEpoch,
          renderer,
          epoch,
          reload: true,
        );
      case RemoteActionType.subtitleOffset:
        final offset = action.offset!;
        final index = action.subtitleIndex;
        if (index == null || index < 0 || offset.inMilliseconds.abs() > 60000) {
          throw invalid;
        }
        if (native) {
          final result = await NativeRemoteTracks.read(
            model,
            offset: offset,
            expectedSubtitle: index,
          );
          if (result == null || result.subtitle != index) throw unsupported;
        } else {
          final offsets = player.subtitleOffsets;
          if (offsets == null ||
              offsets.busy ||
              !offsets.primaryAvailable ||
              offsets.boundTrack() != index ||
              (snapshot?.subtitleIndex ?? index) != index) {
            throw unsupported;
          }
          if (!await offsets.setOffset(offset)) throw unsupported;
        }
        _after(binding, player, stopEpoch, renderer, inputEpoch: epoch);
      default:
        throw invalid;
    }
  }

  @override
  Future<void> setSubtitle(int index, RemotePlaybackBinding binding) async {
    final (model, player, stopEpoch, renderer) = _capture(binding);
    // NativeActivity owns its tracks. Never trust the Dart setter's echo.
    if (!supportsSubtitles) {
      throw const RemoteControlFailure(RemoteFailureCode.unsupported);
    }
    final matches = (model.subStreams ?? <SubStreamModel>[])
        .where((track) => track.index == index)
        .toList();
    if (index < -1 || (index != -1 && matches.length != 1)) {
      throw const RemoteControlFailure(RemoteFailureCode.invalidAction);
    }
    if (player.backend == PlayerOptions.nativePlayer) {
      await _nativeSubtitle(model, player, stopEpoch, renderer, binding, index);
      return;
    }
    final owner = Object();
    final selection = ref.read(primarySubtitleSelectionProvider.notifier);
    _pendingSubtitleController = selection;
    _pendingSubtitleOwner = owner;
    final epoch = _inputEpoch;
    try {
      final result = await selection.select(
        index == -1 ? SubStreamModel.no() : matches.single,
        expectedModel: model,
        expectedPlayer: player,
        owner: owner,
        isCurrent: () =>
            _current &&
            epoch == _inputEpoch &&
            !blockedBySyncPlay &&
            player.playbackStopEpoch == stopEpoch &&
            player.rendererGeneration == renderer &&
            _binding(ref.read(playBackModel)) == binding &&
            identical(player, ref.read(videoPlayerProvider)),
      );
      _after(binding, player, stopEpoch, renderer, inputEpoch: epoch);
      if (!result.applied || result.failure != null) {
        throw const RemoteControlFailure(RemoteFailureCode.unsupported);
      }
    } finally {
      if (identical(_pendingSubtitleOwner, owner)) {
        _pendingSubtitleController = null;
        _pendingSubtitleOwner = null;
      }
    }
  }
}
