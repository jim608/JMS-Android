import 'package:jms/models/playback/network_playback_model.dart';

class DirectPlaybackModel extends NetworkPlaybackModel<DirectPlaybackModel> {
  DirectPlaybackModel({
    required super.item,
    required super.media,
    super.playbackInfo,
    super.reportingScope,
    super.mediaStreams,
    super.mediaSegments,
    super.chapters,
    super.trickPlay,
    super.queue,
    super.playbackQueue,
    super.queueSource,
    super.bitRateOptions,
  }) : super(create: DirectPlaybackModel.new);

  @override
  String toString() => 'DirectPlaybackModel(item: $item, playbackInfo: $playbackInfo)';
}
