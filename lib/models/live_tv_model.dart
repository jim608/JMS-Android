import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:jms/models/items/channel_model.dart';

part 'live_tv_model.freezed.dart';

enum LiveTvStatus { loading, ready, failed }

@Freezed(copyWith: true)
abstract class LiveTvModel with _$LiveTvModel {
  factory LiveTvModel({
    required DateTime startDate,
    required DateTime endDate,
    @Default([]) List<ChannelModel> channels,
    @Default(LiveTvStatus.ready) LiveTvStatus status,
    @Default({}) Set<String> failedChannelIds,
    @Default({}) Set<String> loadedChannelIds,
    @Default({}) Set<String> loadingChannelIds,
  }) = _LiveTvModel;
}
