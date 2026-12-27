import 'package:flutter/widgets.dart' hide RepeatMode;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/items/trick_play_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/services/playback_reporting_scope.dart';
import 'package:jms/util/bitrate_helper.dart';
import 'package:jms/util/duration_extensions.dart';
import 'package:jms/util/subtitle_selection_failure.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';

/// Keeps the public direct and transcoded model types through stream changes.
typedef NetworkPlaybackFactory<T extends PlaybackModel> =
    T Function({
      required PlaybackReportingScope? reportingScope,
      required ItemBaseModel item,
      required Media? media,
      required PlaybackInfoResponse? playbackInfo,
      required MediaStreamsModel? mediaStreams,
      required MediaSegmentsModel? mediaSegments,
      required List<Chapter>? chapters,
      required TrickPlayModel? trickPlay,
      required List<ItemBaseModel> queue,
      required PlaybackQueueState playbackQueue,
      required PlaybackQueueSource? queueSource,
      required Map<Bitrate, bool> bitRateOptions,
    });

abstract class NetworkPlaybackModel<T extends PlaybackModel> extends PlaybackModel {
  final NetworkPlaybackFactory<T> _create;
  PlayMethod get _method => isServerTranscoded ? PlayMethod.transcode : PlayMethod.directplay;

  NetworkPlaybackModel({
    required NetworkPlaybackFactory<T> create,
    required super.item,
    required super.media,
    required super.playbackInfo,
    super.reportingScope,
    super.mediaStreams,
    super.mediaSegments,
    super.chapters,
    super.trickPlay,
    super.queue,
    super.playbackQueue,
    super.queueSource,
    super.bitRateOptions,
  }) : _create = create;

  @override
  List<SubStreamModel> get subStreams => [SubStreamModel.no(), ...mediaStreams?.subStreams ?? []];

  List<QueueItem> get itemsInQueue => localItemsInQueue;

  @override
  Future<T> setSubtitle(SubStreamModel? model, MediaControlsWrapper player) async {
    final wanted = model ?? defaultSubStream;
    final newIndex = await player.setSubtitleTrack(model, this);
    requireSubtitleSelectionIndex(wanted?.index, newIndex);
    return copyWith(mediaStreams: () => mediaStreams?.copyWith(defaultSubStreamIndex: newIndex));
  }

  @override
  List<AudioStreamModel> get audioStreams => [
    AudioStreamModel.no(),
    ...mediaStreams?.audioStreams ?? [],
  ];

  @override
  Future<T>? setAudio(AudioStreamModel? model, MediaControlsWrapper player) async {
    final newIndex = await player.setAudioTrack(model, this);
    return copyWith(mediaStreams: () => mediaStreams?.copyWith(defaultAudioStreamIndex: newIndex));
  }

  @override
  Future<T>? setQualityOption(Map<Bitrate, bool> map) async {
    return copyWith(bitRateOptions: map);
  }

  @override
  Future<PlaybackModel?> playbackStarted(Duration position, Ref ref) async {
    final reporting = reportingScope;
    if (reporting == null || !reporting.isOwned) return null;
    await reporting.start(
      PlaybackStartInfo(
        sessionId: isServerTranscoded ? playbackInfo?.playSessionId : null,
        canSeek: true,
        itemId: item.id,
        mediaSourceId: mediaStreams?.currentVersionStream?.id,
        playlistItemId: currentPlaylistItemId,
        nowPlayingQueue: itemsInQueue,
        playSessionId: playbackInfo?.playSessionId,
        subtitleStreamIndex: subtitleStreamIndexForReport(ref),
        audioStreamIndex: mediaStreams?.defaultAudioStreamIndex,
        volumeLevel: 100,
        positionTicks: position.toRuntimeTicks,
        playbackStartTimeTicks: DateTime.now().millisecondsSinceEpoch * 10000,
        playMethod: _method,
        isMuted: false,
        isPaused: pausedForReport(ref, playing: true),
        repeatMode: RepeatMode.repeatall,
      ),
    );
    return null;
  }

  @override
  Future<PlaybackModel?> playbackStopped(
    Duration position,
    Duration? totalDuration,
    Ref ref,
  ) async {
    final reporting = reportingScope;
    if (reporting == null || !reporting.isOwned) return null;
    final stopPosition = resolvedStopPosition(position, totalDuration);

    await reporting.stop(
      PlaybackStopInfo(
        itemId: item.id,
        mediaSourceId: mediaStreams?.currentVersionStream?.id,
        playlistItemId: currentPlaylistItemId,
        nowPlayingQueue: itemsInQueue,
        playSessionId: playbackInfo?.playSessionId,
        positionTicks: stopPosition.toRuntimeTicks,
      ),
    );

    return null;
  }

  @override
  Future<PlaybackModel?> updatePlaybackPosition(Duration position, bool isPlaying, Ref ref) async {
    final reporting = reportingScope;
    if (reporting == null || !reporting.isCurrent) return null;
    await reporting.progress(
      PlaybackProgressInfo(
        canSeek: true,
        itemId: item.id,
        mediaSourceId: mediaStreams?.currentVersionStream?.id,
        playlistItemId: currentPlaylistItemId,
        nowPlayingQueue: itemsInQueue,
        playSessionId: playbackInfo?.playSessionId,
        subtitleStreamIndex: subtitleStreamIndexForReport(ref),
        audioStreamIndex: mediaStreams?.defaultAudioStreamIndex,
        volumeLevel: 100,
        playMethod: _method,
        isPaused: pausedForReport(ref, playing: isPlaying),
        isMuted: false,
        positionTicks: position.toRuntimeTicks,
        repeatMode: RepeatMode.repeatall,
      ),
    );

    return isServerTranscoded ? this : null;
  }

  @override
  T? updateUserData(UserData userData) {
    return copyWith(item: item.copyWith(userData: userData));
  }

  @override
  T updatePlaybackQueue(PlaybackQueueState newQueue) {
    return copyWith(playbackQueue: newQueue);
  }

  @override
  T copyWith({
    ItemBaseModel? item,
    ValueGetter<Media?>? media,
    ValueGetter<Duration>? lastPosition,
    PlaybackInfoResponse? playbackInfo,
    ValueGetter<MediaStreamsModel?>? mediaStreams,
    ValueGetter<MediaSegmentsModel?>? mediaSegments,
    ValueGetter<List<Chapter>?>? chapters,
    ValueGetter<TrickPlayModel?>? trickPlay,
    List<ItemBaseModel>? queue,
    PlaybackQueueState? playbackQueue,
    PlaybackQueueSource? queueSource,
    Map<Bitrate, bool>? bitRateOptions,
  }) {
    final updatedStreams = mediaStreams != null ? mediaStreams() : this.mediaStreams;
    return _create(
      reportingScope: reportingScopeForCopy(
        item: item ?? this.item,
        playbackInfo: playbackInfo ?? this.playbackInfo,
        mediaStreams: updatedStreams,
      ),
      item: item ?? this.item,
      media: media != null ? media() : this.media,
      playbackInfo: playbackInfo ?? this.playbackInfo,
      mediaStreams: updatedStreams,
      mediaSegments: mediaSegments != null ? mediaSegments() : this.mediaSegments,
      chapters: chapters != null ? chapters() : this.chapters,
      trickPlay: trickPlay != null ? trickPlay() : this.trickPlay,
      queue: queue ?? this.queue,
      playbackQueue: playbackQueue ?? this.playbackQueue,
      queueSource: queueSource ?? this.queueSource,
      bitRateOptions: bitRateOptions ?? this.bitRateOptions,
    );
  }
}
