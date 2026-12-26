import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/chapters_model.dart' as item;
import 'package:jms/models/items/media_segments_model.dart' as item;
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/transcode_playback_model.dart';
import 'package:jms/models/playback/tv_playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/playback_orientation_provider.dart';
import 'package:jms/services/playback/opening_chapter.dart';
import 'package:jms/src/video_player_helper.g.dart';
import 'package:jms/wrappers/players/base_player.dart';
import 'package:jms/wrappers/players/player_states.dart';

bool nativeActivityStarted = false;

/// Keep chapter recognition identical across renderers. Media3 checks these
/// candidates against the actual duration and server ranges before use.
List<MediaSegment> nativeSkipSegments(
  BuildContext? context,
  item.MediaSegmentsModel? metadata,
  List<item.Chapter>? chapters,
) {
  MediaSegment encode(item.MediaSegment segment, {bool chapter = false}) => MediaSegment(
        type: MediaSegmentType.values.byName(segment.type.name),
        name: context == null ? segment.type.name : segment.type.label(context),
        start: segment.start.inMilliseconds,
        end: segment.end.inMilliseconds,
        chapterPrompt: chapter,
      );

  return [
    for (final segment in metadata?.segments ?? const <item.MediaSegment>[])
      if (segment.explicitBounds && segment.type != item.MediaSegmentType.unknown) encode(segment),
    if (OpeningChapter.find(chapters) case final opening?) encode(opening, chapter: true),
  ];
}

typedef NativeRemoteState = ({bool paused, Duration position, Duration duration});

class NativePlayer extends BasePlayer implements VideoPlayerListenerCallback {
  bool? playWhenReady;
  bool _foreground = false;
  int _streamEpoch = 0;
  bool _acceptRemoteState = false;
  NativeRemoteState? _confirmedState;

  // Flutter's activity is paused even while native video is visible. Only the
  // player activity can distinguish that from a user returning to their launcher.
  bool get foreground => nativeActivityStarted && _foreground;
  NativeRemoteState? get remoteState => foreground ? _confirmedState : null;

  @override
  Future<void> onActivityForegroundChanged(bool foreground) async {
    _foreground = foreground;
  }

  final player = VideoPlayerApi();
  final activity = NativeVideoActivity();

  void _clearRemoteState() {
    _streamEpoch++;
    _acceptRemoteState = false;
    _confirmedState = null;
  }

  @override
  Future<void> dispose() async {
    _clearRemoteState();
    _foreground = false;
    nativeActivityStarted = false;
    return activity.disposeActivity();
  }

  @override
  Future<void> init(VideoPlayerSettingsModel settings, {bool lowResourceMode = false}) async =>
      VideoPlayerListenerCallback.setUp(this);

  @override
  Future<void> loop(bool loop) {
    return player.setLooping(loop);
  }

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    // Media3 can still emit the previous item's position during a pending open.
    _clearRemoteState();
    final epoch = _streamEpoch;
    playWhenReady = play;
    lastState.update(position: startPosition, duration: Duration.zero, completed: false);
    final accepted = await player.open(url, play);
    if (epoch == _streamEpoch) _acceptRemoteState = accepted;
  }

  @override
  Future<StartResult> open(BuildContext newContext) async {
    final orientation = ProviderScope.containerOf(newContext, listen: false).read(playbackOrientationProvider);
    nativeActivityStarted = true;
    try {
      final result = await activity.launchActivity();
      orientation.nativePlayerClosed();
      return result;
    } finally {
      _foreground = false;
      _clearRemoteState();
      nativeActivityStarted = false;
    }
  }

  @override
  Future<void> pause() async {
    await player.pause();
    playWhenReady = false;
    lastState = lastState.update(playing: false);
    _stateController.add(lastState);
  }

  @override
  Future<void> play() async {
    await player.play();
    playWhenReady = true;
    lastState = lastState.update(playing: true);
    _stateController.add(lastState);
  }

  @override
  Future<void> playOrPause() async {
    if (lastState.playing) {
      return player.pause();
    } else {
      return player.play();
    }
  }

  @override
  Future<void> seek(Duration position) {
    return player.seekTo(position.inMilliseconds);
  }

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    return model?.index ?? 0;
  }

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    return model?.index ?? 0;
  }

  @override
  Future<void> setVolume(double volume) async {
    return player.setVolume(volume);
  }

  @override
  Future<void> stop() async {
    // stopBeforePlayback also stops the stream when reusing the same native
    // activity for the next title. Only an activity exit ends its foreground.
    _clearRemoteState();
    return player.stop();
  }

  @override
  Future<Uint8List?> takeScreenshot() async {
    return null;
  }

  @override
  Widget? subtitles(bool showOverlay, {GlobalKey<State<StatefulWidget>>? controlsKey}) => null;

  @override
  Widget? videoWidget(Key key, BoxFit fit) => null;

  @override
  Future<void> onPlaybackStateChanged(PlaybackState state) async {
    playWhenReady = state.playWhenReady;
    lastState = lastState.update(
      playing: state.playing,
      completed: state.completed,
      duration: state.duration > 0 ? Duration(milliseconds: state.duration) : Duration.zero,
      position: Duration(milliseconds: state.position),
      buffer: Duration(milliseconds: state.buffered),
      buffering: state.buffering,
    );
    final ready = state.playWhenReady;
    if (!_acceptRemoteState || state.failed || state.completed || state.position < 0 || ready == null) {
      _confirmedState = null;
    } else {
      // A play request during initial buffering isn't playback confirmation.
      // Preserve an existing transport state through rebuffering, but require
      // Media3's isPlaying before reporting a new play or resume as successful.
      final paused = !ready ? true : state.playing ? false : _confirmedState?.paused;
      _confirmedState = paused == null
          ? null
          : (paused: paused, position: lastState.position, duration: lastState.duration);
    }
    _stateController.add(lastState);
  }

  final StreamController<PlayerState> _stateController = StreamController.broadcast();

  @override
  Stream<PlayerState> get stateStream => _stateController.stream;

  Future<void> sendTVGuideModel(TVGuideModel guide) async {
    await player.sendTVGuideModel(guide);
  }

  Future<void> sendPlaybackDataToNative(
    BuildContext? context,
    PlaybackModel model,
    Duration startPosition,
  ) async {
    final nativeCurrentItem = switch (model) {
      TvPlaybackModel tvModel => SimpleItemModel(
          id: tvModel.channel.id,
          title: tvModel.channel.name,
          subTitle: tvModel.playingProgram?.name,
          overview: tvModel.playingProgram?.overview ?? tvModel.channel.overview.summary,
          logoUrl: tvModel.channel.getPosters?.logo?.path ?? tvModel.channel.images?.logo?.path,
          primaryPoster: tvModel.playingProgram?.images?.primary?.path ?? tvModel.channel.images?.primary?.path ?? "",
        ),
      _ => model.item.toSimpleItem(context),
    };

    final chapters = model.chapters;
    final playableData = PlayableData(
      currentItem: nativeCurrentItem,
      startPosition: startPosition.inMilliseconds,
      description: model.item.overview.summary,
      defaultAudioTrack: model.mediaStreams?.defaultAudioStreamIndex ?? 1,
      nextVideo: model.nextVideo?.toSimpleItem(context),
      previousVideo: model.previousVideo?.toSimpleItem(context),
      audioTracks: model.audioStreams
              ?.map(
                (audio) => AudioTrack(
                  name: audio.displayTitle,
                  languageCode: audio.language,
                  codec: audio.codec,
                  index: audio.index,
                  external: false,
                ),
              )
              .toList() ??
          [],
      defaultSubtrack: model.mediaStreams?.defaultSubStreamIndex ?? 1,
      subtitleTracks: model.subStreams
              ?.map(
                (sub) => SubtitleTrack(
                  name: sub.displayTitle,
                  languageCode: sub.language,
                  codec: sub.codec,
                  index: sub.index,
                  external: sub.isExternal,
                  url: sub.url,
                ),
              )
              .toList() ??
          [],
      segments: nativeSkipSegments(context, model.mediaSegments, chapters),
      trickPlayModel: model.trickPlay != null
          ? TrickPlayModel(
              width: model.trickPlay!.width,
              height: model.trickPlay!.height,
              tileWidth: model.trickPlay!.tileWidth,
              tileHeight: model.trickPlay!.tileHeight,
              thumbnailCount: model.trickPlay!.thumbnailCount,
              interval: model.trickPlay!.interval.inMilliseconds,
              images: model.trickPlay?.images ?? [])
          : null,
      chapters: chapters
              ?.map((e) => Chapter(name: e.name, url: e.imageUrl, time: e.startPosition.inMilliseconds))
              .toList() ??
          [],
      mediaInfo: MediaInfo(
        playbackType: switch (model) {
          DirectPlaybackModel() => PlaybackType.direct,
          OfflinePlaybackModel() => PlaybackType.offline,
          TranscodePlaybackModel() => PlaybackType.transcoded,
          TvPlaybackModel() => PlaybackType.tv,
          _ => PlaybackType.direct,
        },
        videoInformation: model.item.streamModel?.mediaInfoTag ?? " ",
      ),
      url: model.media?.url ?? "",
      videoWidth: model.mediaStreams?.videoStreams.firstOrNull?.width,
      videoHeight: model.mediaStreams?.videoStreams.firstOrNull?.height,
      videoFrameRate: model.mediaStreams?.videoStreams.firstOrNull?.frameRate,
    );
    await player.sendPlayableModel(playableData);
  }
}
