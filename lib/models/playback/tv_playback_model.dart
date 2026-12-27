import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/items/channel_program.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/live_tv_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/live_tv_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/src/video_player_helper.g.dart';
import 'package:jms/util/bitrate_helper.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';

class TvPlaybackModel extends PlaybackModel {
  late _GuideClock _clock = _GuideClock();
  final ChannelModel channel;

  final bool isNativePlayerBackend;

  final ChannelProgram? currentProgram;

  ChannelProgram? get playingProgram => currentProgram ?? channel.iCurrentProgram;

  @override
  ItemBaseModel get item => playingProgram?.toItemBaseModel() ?? channel;

  final Duration? position;
  final Duration? duration;

  TvPlaybackModel({
    required this.channel,
    super.playbackInfo,
    required super.item,
    this.position,
    this.duration,
    this.currentProgram,
    this.isNativePlayerBackend = false,
    super.media,
    super.queue,
    super.playbackQueue,
    super.queueSource,
  });

  void startTracking(Ref ref) => _clock.start(ref);

  void stopTracking() => _clock.stop();

  @override
  void dispose() => stopTracking();

  @override
  Future<PlaybackModel?> updatePlaybackPosition(Duration position, bool isPlaying, Ref ref) async {
    return this;
  }

  @override
  Future<PlaybackModel?> playbackStarted(Duration position, Ref ref) async {
    if (_clock._tickTimer == null) {
      startTracking(ref);
    }
    await ref
        .read(jellyApiProvider)
        .sessionsPlayingPost(
          body: PlaybackStartInfo(
            canSeek: true,
            itemId: item.id,
            mediaSourceId: item.id,
            playSessionId: playbackInfo?.playSessionId,
            subtitleStreamIndex: item.streamModel?.defaultSubStreamIndex,
            audioStreamIndex: item.streamModel?.defaultAudioStreamIndex,
            volumeLevel: 100,
            playMethod: PlayMethod.directplay,
            isMuted: false,
            isPaused: false,
            repeatMode: RepeatMode.repeatall,
          ),
        );
    return this;
  }

  @override
  Future<PlaybackModel?> playbackStopped(Duration position, Duration? totalDuration, Ref ref) async {
    stopTracking();

    await ref
        .read(jellyApiProvider)
        .sessionsPlayingStoppedPost(
          body: PlaybackStopInfo(itemId: item.id, mediaSourceId: item.id, playSessionId: playbackInfo?.playSessionId),
        );
    return this;
  }

  @override
  List<SubStreamModel>? get subStreams => null;

  @override
  List<AudioStreamModel>? get audioStreams => null;

  @override
  PlaybackModel? updateUserData(UserData userData) {
    return copyWith(item: item.copyWith(userData: userData));
  }

  @override
  Future<PlaybackModel>? setAudio(AudioStreamModel? model, MediaControlsWrapper player) async => this;

  @override
  Future<PlaybackModel>? setQualityOption(Map<Bitrate, bool> map) async => this;

  @override
  Future<PlaybackModel>? setSubtitle(SubStreamModel? model, MediaControlsWrapper player) async => this;

  @override
  PlaybackModel updatePlaybackQueue(PlaybackQueueState newQueue) => copyWith(playbackQueue: newQueue);

  @override
  PlaybackModel copyWith({
    ChannelModel? channel,
    ChannelProgram? currentProgram,
    bool? isNativePlayerBackend,
    PlaybackInfoResponse? playbackInfo,
    ItemBaseModel? item,
    Duration? position,
    Duration? duration,
    Media? media,
    List<ItemBaseModel>? queue,
    PlaybackQueueState? playbackQueue,
    PlaybackQueueSource? queueSource,
  }) => TvPlaybackModel(
    channel: channel ?? this.channel,
    currentProgram: currentProgram ?? this.currentProgram,
    isNativePlayerBackend: isNativePlayerBackend ?? this.isNativePlayerBackend,
    playbackInfo: playbackInfo ?? this.playbackInfo,
    item: item ?? this.item,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    media: media ?? this.media,
    queue: queue ?? this.queue,
    playbackQueue: playbackQueue ?? this.playbackQueue,
    queueSource: queueSource ?? this.queueSource,
  ).._clock = channel == null || channel.id == this.channel.id ? _clock : _GuideClock();
}

/// Copies produced by playback ticks share this clock. A new tune, even to
/// the same station, gets a separate lifetime and cannot inherit old replies.
class _GuideClock {
  Timer? _refreshTimer;
  Timer? _tickTimer;
  void Function()? _removeDispose;
  void Function()? _stopAccount;
  void Function()? _stopServer;
  int _generation = 0;
  bool _isSwitching = false;

  void start(Ref ref) {
    stop();
    _removeDispose = ref.onDispose(() {
      _removeDispose = null;
      stop();
    });
    _stopAccount = ref.listen(userProvider.select((value) => (value?.id, value?.credentials)), (_, _) => stop()).close;
    _stopServer = ref.listen(serverUrlProvider, (_, _) => stop()).close;
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tick(ref));
    unawaited(_switchProgram(ref));
  }

  void stop() {
    _generation++;
    _isSwitching = false;
    _tickTimer?.cancel();
    _tickTimer = null;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _removeDispose?.call();
    _stopAccount?.call();
    _stopServer?.call();
    _removeDispose = _stopAccount = _stopServer = null;
  }

  TvPlaybackModel? _active(Ref ref, int generation) {
    if (generation != _generation || !ref.mounted) return null;
    final model = ref.read(playBackModel);
    return model is TvPlaybackModel && identical(model._clock, this) ? model : null;
  }

  void _tick(Ref ref) {
    final model = _active(ref, _generation);
    if (model == null) return stop();
    final program = model.playingProgram;
    if (program == null || !ref.read(mediaPlaybackProvider).playing) return;
    final now = DateTime.now();
    if (now.isBefore(program.startDate) || !now.isBefore(program.endDate)) {
      if (_refreshTimer == null) unawaited(_switchProgram(ref));
      return;
    }
    ref.read(playBackModel.notifier).state = model.copyWith(
      position: now.difference(program.startDate),
      duration: program.endDate.difference(program.startDate),
    );
  }

  Future<void> _switchProgram(Ref ref) async {
    final generation = _generation;
    final current = _active(ref, generation);
    if (_isSwitching || current == null) return;
    _isSwitching = true;
    try {
      final guide = ref.read(liveTvProvider.notifier);
      final list = await guide.fetchDashboard();
      if (_active(ref, generation) == null) return;
      final channel = list.channels.firstWhereOrNull((c) => c.id == current.channel.id) ?? current.channel;
      final programs = await guide.fetchPrograms(channel);
      final latest = _active(ref, generation);
      if (latest == null) return;
      final updated = channel.copyChannelWith(programs: programs);
      final now = DateTime.now();
      final program = updated.currentProgram;
      final start = program?.startDate ?? now;
      final end = program?.endDate ?? now;
      ref.read(playBackModel.notifier).state = latest.copyWith(
        channel: updated,
        currentProgram: program,
        position: now.isBefore(start) ? Duration.zero : now.difference(start),
        duration: end.isBefore(start) ? Duration.zero : end.difference(start),
      );
      if (_active(ref, generation) == null) return;
      _refreshTimer?.cancel();
      final next = start.isAfter(now) ? start : end;
      final delay = next.isAfter(now) ? next.difference(now) + const Duration(seconds: 1) : const Duration(seconds: 30);
      _refreshTimer = Timer(delay, () {
        _refreshTimer = null;
        unawaited(_switchProgram(ref));
      });
      await _sendNativeGuideUpdate(ref, program, updated, list, latest.isNativePlayerBackend);
    } finally {
      if (generation == _generation) _isSwitching = false;
    }
  }

  Future<void> _sendNativeGuideUpdate(
    Ref ref,
    ChannelProgram? prog,
    ChannelModel channelWithPrograms,
    LiveTvModel tempState,
    bool isNativePlayerBackend,
  ) async {
    if (!isNativePlayerBackend || tempState.channels.isEmpty) {
      return;
    }

    final context = ref.read(localizationContextProvider);

    var guideProgram = prog != null
        ? GuideProgram(
            id: prog.id,
            channelId: channelWithPrograms.id,
            name: prog.name,
            startMs: prog.startDate.millisecondsSinceEpoch,
            endMs: prog.endDate.millisecondsSinceEpoch,
            overview: prog.overview,
            primaryPoster: prog.images?.primary?.path,
            subTitle: context != null ? prog.subLabel(context.localized) : null,
          )
        : null;

    final newGuide = TVGuideModel(
      currentProgram: guideProgram,
      channels: tempState.channels.map((e) {
        final isCurrentChannel = e.id == channelWithPrograms.id;
        return GuideChannel(
          channelId: e.id,
          name: e.name,
          logoUrl: e.images?.primary?.path,
          programs: isCurrentChannel
              ? channelWithPrograms.programs
                    .map(
                      (p) => GuideProgram(
                        id: p.id,
                        channelId: e.id,
                        name: p.name,
                        startMs: p.startDate.millisecondsSinceEpoch,
                        endMs: p.endDate.millisecondsSinceEpoch,
                        primaryPoster: p.images?.primary?.path,
                        overview: p.overview,
                        subTitle: context != null ? p.subLabel(context.localized) : null,
                      ),
                    )
                    .toList()
              : [],
          programsLoaded: isCurrentChannel,
        );
      }).toList(),
      startMs: tempState.startDate.millisecondsSinceEpoch,
      endMs: tempState.endDate.millisecondsSinceEpoch,
    );

    try {
      await VideoPlayerApi().sendTVGuideModel(newGuide);
    } catch (_) {
      // The platform view may have closed during the guide refresh.
    }
  }
}
