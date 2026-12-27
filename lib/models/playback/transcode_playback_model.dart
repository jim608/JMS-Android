import 'package:jms/models/playback/network_playback_model.dart';

class TranscodePlaybackModel extends NetworkPlaybackModel<TranscodePlaybackModel> {
  @override
  bool get isServerTranscoded => true;

  TranscodePlaybackModel({
    required super.item,
    required super.media,
    required super.playbackInfo,
    super.reportingScope,
    super.mediaStreams,
    super.mediaSegments,
    super.chapters,
    super.trickPlay,
    super.queue = const [],
    super.playbackQueue,
    super.queueSource,
    super.bitRateOptions,
  }) : super(create: TranscodePlaybackModel.new);

  @override
  String toString() => 'TranscodePlaybackModel(item: $item, playbackInfo: $playbackInfo)';
}
