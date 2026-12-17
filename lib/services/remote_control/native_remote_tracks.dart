import 'package:flutter/services.dart';

import 'package:jms/models/playback/playback_model.dart';

/// TV playback is owned by Media3. A setter returning the requested index is
/// insufficient, so inspect Media3's selected groups for this exact open.
class NativeRemoteTracks {
  const NativeRemoteTracks(this.audio, this.subtitle, this.offset);
  final int? audio;
  final int? subtitle;
  final Duration? offset;
  static const channel = MethodChannel('com.jim608.jms/remote_tracks');
  static const supported = false;

  static Future<void> bind(PlaybackModel model) async {
    if (!supported) return;
    try {
      await channel.invokeMethod<void>('bind', {
        'playbackId': model.currentPlaylistItemId,
        'itemId': model.item.id,
      });
    } on MissingPluginException {
      // A legacy host cannot verify tracks.
    } on PlatformException {
      // Standard transport controls remain available.
    }
  }

  static Future<NativeRemoteTracks?> read(
    PlaybackModel model, {
    int? audio,
    int? subtitle,
    Duration? offset,
    int? expectedSubtitle,
  }) async {
    if (!supported || model.currentPlaylistItemId == null) return null;
    try {
      final info = await channel.invokeMapMethod<String, int?>('tracks', {
        'playbackId': model.currentPlaylistItemId,
        'itemId': model.item.id,
        if (audio != null) 'audio': audio,
        if (subtitle != null) 'subtitle': subtitle,
        if (offset != null) 'offset': offset.inMilliseconds,
        if (expectedSubtitle != null) 'expectedSubtitle': expectedSubtitle,
      });
      if (info == null) return null;
      final ms = info['offset'];
      return NativeRemoteTracks(
        info['audio'],
        info['subtitle'],
        ms == null ? null : Duration(milliseconds: ms),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
