import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/util/selected_media_source.dart';

const subtitleOffsetLimit = Duration(seconds: 60);

/// A device-local opt-in for one account, source, stream and subtitle channel.
class SubtitleOffsetPreference {
  const SubtitleOffsetPreference._(this._preferences, this.key, {this.seriesOffset, this.onSeriesEdit});

  final Duration? seriesOffset;
  final Future<void> Function(Duration)? onSeriesEdit;

  SubtitleOffsetPreference withSeries(Duration? offset, Future<void> Function(Duration) onEdit) =>
      SubtitleOffsetPreference._(_preferences, key, seriesOffset: offset, onSeriesEdit: onEdit);

  final SharedPreferences _preferences;
  final String key;

  static SubtitleOffsetPreference? forPlayback(
    SharedPreferences preferences,
    AccountModel account,
    PlaybackModel model,
    int streamIndex,
    bool secondary,
  ) {
    var source = model.mediaStreams?.currentVersionStream?.id;
    if (model is OfflinePlaybackModel) {
      final downloaded = model.syncedItem;
      if (downloaded.userId != account.id) return null;
      // Older downloads may contain metadata for several editions, without
      // recording which one was actually downloaded.
      source =
          downloaded.itemModel?.streamModel?.versionStreams.singleOrNull?.id;
    }
    return forTrack(
      preferences,
      serverId: account.credentials.serverId,
      userId: account.id,
      itemId: model.item.id,
      mediaSourceId: source,
      streamIndex: streamIndex,
      secondary: secondary,
    );
  }

  static SubtitleOffsetPreference? forTrack(
    SharedPreferences preferences, {
    required String? serverId,
    required String? userId,
    required String itemId,
    required String? mediaSourceId,
    required int streamIndex,
    required bool secondary,
  }) {
    if (serverId == null ||
        serverId.trim().isEmpty ||
        userId == null ||
        userId.trim().isEmpty ||
        itemId.trim().isEmpty ||
        mediaSourceId == null ||
        mediaSourceId.trim().isEmpty ||
        streamIndex < 0) {
      return null;
    }
    final track = playbackSubtitleKey(mediaSourceId, streamIndex);
    final digest = sha256.convert(
      utf8.encode(jsonEncode([serverId, userId, itemId, track, secondary])),
    );
    return SubtitleOffsetPreference._(
      preferences,
      'jms.subtitle-offset.v1.$digest',
    );
  }

  Duration? read() {
    final value = _preferences.get(key);
    if (value is! int || value < -subtitleOffsetLimit.inMilliseconds || value > subtitleOffsetLimit.inMilliseconds) {
      return null;
    }
    return Duration(milliseconds: value);
  }

  Future<bool> write(Duration? value) => value == null
      ? _preferences.remove(key)
      : _preferences.setInt(key, value.inMilliseconds);
}
