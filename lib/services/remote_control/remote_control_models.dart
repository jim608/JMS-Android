import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:jms/util/bitrate_helper.dart';

/// A label for distinguishing identical device names, never an authorization
/// or routing key. An account change gives the same device a different label.
String remoteDeviceCode(String userId, String deviceId) {
  final bytes = utf8.encode(jsonEncode(['JMS-remote', userId, deviceId]));
  return sha256.convert(bytes).toString().substring(0, 6).toUpperCase();
}

enum RemoteActionType {
  play,
  pause,
  seek,
  subtitle,
  audio,
  subtitleOffset,
  quality,
}

class RemoteAction {
  const RemoteAction._(
    this.type, {
    this.position,
    this.subtitleIndex,
    this.audioIndex,
    this.offset,
    this.bitrate,
  });
  const RemoteAction.play() : this._(RemoteActionType.play);
  const RemoteAction.pause() : this._(RemoteActionType.pause);
  const RemoteAction.seek(Duration value)
    : this._(RemoteActionType.seek, position: value);
  const RemoteAction.subtitle(int value)
    : this._(RemoteActionType.subtitle, subtitleIndex: value);
  const RemoteAction.audio(int value)
    : this._(RemoteActionType.audio, audioIndex: value);
  const RemoteAction.subtitleOffset(Duration value, {int? subtitleIndex})
    : this._(
        RemoteActionType.subtitleOffset,
        offset: value,
        subtitleIndex: subtitleIndex,
      );
  const RemoteAction.quality(Bitrate value)
    : this._(RemoteActionType.quality, bitrate: value);

  final RemoteActionType type;
  final Duration? position;
  final int? subtitleIndex;
  final int? audioIndex;
  final Duration? offset;
  final Bitrate? bitrate;
  @override
  bool operator ==(Object other) =>
      other is RemoteAction &&
      other.type == type &&
      other.position == position &&
      other.subtitleIndex == subtitleIndex &&
      other.audioIndex == audioIndex &&
      other.offset == offset &&
      other.bitrate == bitrate;

  @override
  int get hashCode =>
      Object.hash(type, position, subtitleIndex, audioIndex, offset, bitrate);
}

/// A response to a one-use challenge for this exact occurrence. Jellyfin's
/// ordinary PlayState does not carry track timing or available bitrate limits.
class RemoteSettings {
  const RemoteSettings({
    this.audioIndex,
    this.subtitleIndex,
    this.offset,
    this.quality,
    this.options = const [],
    this.audioSupported = false,
  });
  final int? audioIndex;
  final int? subtitleIndex;
  final Duration? offset;
  final Bitrate? quality;
  final List<Bitrate> options;
  final bool audioSupported;
}

abstract interface class RemoteSettingsApi {
  Future<RemoteSettings?> readSettings(RemoteTarget target);
  Future<({List<RemoteSubtitle> audio, List<RemoteSubtitle> subtitles})> tracks(
    RemoteTarget target,
  );
}

class RemotePlaybackBinding {
  const RemotePlaybackBinding({
    required this.itemId,
    required this.mediaSourceId,
    required this.playbackId,
  });
  final String itemId;
  final String mediaSourceId;
  final String playbackId;

  bool get isComplete =>
      itemId.isNotEmpty &&
      mediaSourceId.isNotEmpty &&
      playbackId.startsWith('jms-remote-') &&
      playbackId.length > 'jms-remote-'.length;

  @override
  bool operator ==(Object other) =>
      other is RemotePlaybackBinding &&
      other.itemId == itemId &&
      other.mediaSourceId == mediaSourceId &&
      other.playbackId == playbackId;
  @override
  int get hashCode => Object.hash(itemId, mediaSourceId, playbackId);
}

class RemoteTarget {
  const RemoteTarget({
    required this.id,
    required this.deviceId,
    required this.name,
    required this.userId,
    this.serverId,
    this.binding,
    this.positionTicks,
    this.durationTicks,
    this.paused,
    this.canSeek = false,
    this.canOpenItem = false,
    this.supportsSubtitles = true,
    this.audioIndex,
    this.supportsAudio = false,
    this.supportsSettings = false,
    this.quality,
    this.qualityOptions = const [],
    this.subtitleOffset,
    this.settingsVerified = false,
    this.subtitleIndex,
    this.lastPlaybackCheckIn,
  });
  final String id;
  final String deviceId;
  final String name;
  final String userId;
  final String? serverId;
  final RemotePlaybackBinding? binding;
  final int? positionTicks;
  final int? durationTicks;
  final bool? paused;
  final bool canSeek;
  final bool canOpenItem;
  final bool supportsSubtitles;
  final int? subtitleIndex;
  final int? audioIndex;
  final bool supportsAudio;
  final bool supportsSettings;
  final Bitrate? quality;
  final List<Bitrate> qualityOptions;
  final Duration? subtitleOffset;
  final bool settingsVerified;
  bool get supportsSubtitleOffset =>
      supportsSubtitles && subtitleOffset != null && (subtitleIndex ?? -1) >= 0;
  bool get supportsQuality => qualityOptions.isNotEmpty;

  RemoteTarget withSettings(RemoteSettings settings, {bool verified = true}) =>
      RemoteTarget(
        id: id,
        deviceId: deviceId,
        name: name,
        userId: userId,
        serverId: serverId,
        binding: binding,
        positionTicks: positionTicks,
        durationTicks: durationTicks,
        paused: paused,
        canSeek: canSeek,
        canOpenItem: canOpenItem,
        supportsSubtitles: supportsSubtitles,
        supportsSettings: supportsSettings,
        lastPlaybackCheckIn: lastPlaybackCheckIn,
        supportsAudio: supportsAudio && settings.audioSupported,
        audioIndex: settings.audioIndex,
        subtitleIndex: settings.subtitleIndex,
        subtitleOffset: settings.offset,
        quality: settings.quality,
        qualityOptions: settings.options,
        settingsVerified: verified,
      );

  RemoteSettings get settings => RemoteSettings(
    audioIndex: audioIndex,
    subtitleIndex: subtitleIndex,
    offset: subtitleOffset,
    quality: quality,
    options: qualityOptions,
    audioSupported: supportsAudio,
  );
  final DateTime? lastPlaybackCheckIn;

  String get deviceCode => remoteDeviceCode(userId, deviceId);
  RemotePlaybackBinding? get currentBinding => binding;
  bool get canControl => binding?.isComplete == true;
  bool sameEndpoint(RemoteTarget other) =>
      id == other.id &&
      deviceId == other.deviceId &&
      userId == other.userId &&
      serverId == other.serverId;
  bool samePlayback(RemoteTarget other) =>
      sameEndpoint(other) && binding != null && binding == other.binding;
}

class RemoteSubtitle {
  const RemoteSubtitle({
    required this.sourceId,
    required this.index,
    required this.label,
    this.language,
  });
  final String sourceId;
  final int index;
  final String label;
  final String? language;
}

enum RemoteFailureCode {
  denied,
  stale,
  invalidTarget,
  invalidAction,
  unsupported,
  protocol,
  server,
  timeoutUnknown,
  closed,
}

/// Contains only a safe category, never HTTP bodies, credentials or URLs.
class RemoteControlFailure implements Exception {
  const RemoteControlFailure(this.code);
  final RemoteFailureCode code;
  @override
  String toString() => 'RemoteControlFailure(${code.name})';
}

abstract interface class RemoteControlApi {
  Future<List<RemoteTarget>> discover();
  Future<List<RemoteSubtitle>> subtitles(RemoteTarget target);

  /// Successful return means accepted by the server, not applied by the player.
  Future<void> send(RemoteTarget target, RemoteAction action);
  Future<void> close();
}

abstract interface class RemoteItemApi {
  Future<void> openItem(RemoteTarget target, String itemId, Duration position);
}

/// Invalidates a sender's asynchronous preflight without closing its receiver.
abstract interface class RemoteControlCancellation {
  void invalidatePending();
}

/// The final server snapshot obtained immediately before an accepted write.
abstract interface class RemoteControlSendObservation {
  RemoteTarget? get lastAcceptedBaseline;
}

enum RemoteCommandStatus { idle, pending, accepted, confirmed, unknown, failed }

class RemoteControlState {
  const RemoteControlState({
    this.targets = const [],
    this.target,
    this.audioTracks = const [],
    this.subtitles = const [],
    this.status = RemoteCommandStatus.idle,
    this.failure,
    this.refreshing = false,
    this.openingItemId,
  });
  final List<RemoteTarget> targets;
  final RemoteTarget? target;
  final List<RemoteSubtitle> audioTracks;
  final List<RemoteSubtitle> subtitles;
  final RemoteCommandStatus status;
  final RemoteControlFailure? failure;
  final bool refreshing;
  final String? openingItemId;
  bool get canControl => openingItemId == null && target?.canControl == true;
  bool get busy =>
      openingItemId != null || status == RemoteCommandStatus.pending;
}
