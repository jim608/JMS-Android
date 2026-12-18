import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/services/playback_health.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/util/bitrate_helper.dart';
import 'package:jms/util/diagnostic_event.dart';

enum PlaybackForecast { unknown, direct, bandwidth, compatibility }

typedef PlaybackProfile = ({
  DiagnosticDecoder decoder,
  DiagnosticSubtitle subtitle,
  AmbientWork ambient,
});

/// No filenames, account or media identifiers. Unknown codecs cannot generate
/// unbounded preference keys or pollute unrelated profiles.
String? playbackBucket(VideoStreamModel? stream) {
  if (stream == null || stream.width <= 0 || stream.height <= 0) return null;
  final codec = switch (stream.codec.toLowerCase()) {
    'h264' || 'avc' || 'avc1' => 'avc',
    'h265' || 'hevc' || 'hev1' || 'hvc1' => 'hevc',
    'av1' || 'av01' => 'av1',
    'vp9' || 'vp09' => 'vp9',
    'mpeg2video' => 'mpeg2',
    _ => null,
  };
  if (codec == null) return null;
  final level = stream.width > 1920 || stream.height > 1080
      ? 'uhd'
      : stream.width > 960 || stream.height > 576
      ? 'hd'
      : 'sd';
  return '$codec.$level';
}

PlaybackProfile? parsePlaybackProfile(Object? value) {
  if (value is! String || value.length > 64) return null;
  final fields = value.split('.');
  if (fields.length != 3) return null;
  try {
    final decoder = DiagnosticDecoder.values.byName(fields[0]);
    final subtitle = DiagnosticSubtitle.values.byName(fields[1]);
    final ambient = AmbientWork.values.byName(fields[2]);
    if (decoder == DiagnosticDecoder.unknown) return null;
    return (decoder: decoder, subtitle: subtitle, ambient: ambient);
  } on ArgumentError {
    return null;
  }
}

Bitrate mobilePlaybackLimit({
  required Bitrate configured,
  required bool cellular,
  required bool enabled,
  required int? sourceBitrate,
}) {
  const cap = Bitrate.b6Mbps;
  if (!enabled || !cellular || (sourceBitrate ?? 0) <= cap.calculatedBitRate) {
    return configured;
  }
  if (configured.calculatedBitRate > 0 &&
      configured.calculatedBitRate <= cap.calculatedBitRate) {
    return configured;
  }
  return cap;
}

PlaybackForecast forecastPlayback(
  VideoStreamModel? video,
  Bitrate limit, {
  required bool browser,
  bool nativeSdr = false,
}) {
  if (video == null) return PlaybackForecast.unknown;
  if (limit.calculatedBitRate > 0 &&
      (video.bitRate ?? 0) > limit.calculatedBitRate) {
    return PlaybackForecast.bandwidth;
  }
  final bucket = playbackBucket(video);
  if (bucket == null) return PlaybackForecast.unknown;
  final range = video.videoRangeType?.name.toLowerCase();
  final hdr =
      range != null &&
      (range.contains('hdr') || range.startsWith('dovi') || range == 'hlg');
  if (((browser || nativeSdr) && hdr) ||
      (browser && bucket.startsWith('mpeg2.'))) {
    return PlaybackForecast.compatibility;
  }
  return PlaybackForecast.direct;
}

/// A learned format can break a tie only between two text tracks in the
/// same language. Never enable subtitles, cross languages, select a bitmap
/// track or supersede a manual selection or series language preference.
int? preferredTextTrack({
  required int? selected,
  required List<SubStreamModel> tracks,
  required DiagnosticSubtitle? learned,
  required bool explicit,
}) {
  if (explicit ||
      selected == null ||
      selected < 0 ||
      (learned != DiagnosticSubtitle.srt &&
          learned != DiagnosticSubtitle.ass)) {
    return selected;
  }
  final base = tracks.where((s) => s.index == selected).firstOrNull;
  if (base == null ||
      const {'', 'und', 'unknown'}.contains(base.language.toLowerCase())) {
    return selected;
  }
  final existing = subtitleKind(base.codec);
  if (existing == learned ||
      (existing != DiagnosticSubtitle.srt &&
          existing != DiagnosticSubtitle.ass)) {
    return selected;
  }
  final matches = tracks.where(
    (t) =>
        t.index >= 0 &&
        t.language.toLowerCase() == base.language.toLowerCase() &&
        subtitleKind(t.codec) == learned,
  );
  return matches.length == 1 ? matches.first.index : selected;
}

/// Only record sustained direct playback, with actual counters. A dropped
/// sample, discontinuity or change of renderer/track starts over.
class SmoothPlayback {
  PlaybackProfile? _last;
  int _count = 0;

  void reset() {
    _last = null;
    _count = 0;
  }

  PlaybackProfile? sample(PlaybackProfile profile, int? drops) {
    if (drops != 0 ||
        profile.decoder == DiagnosticDecoder.unknown ||
        profile.subtitle == DiagnosticSubtitle.unknown) {
      reset();
      return null;
    }
    if (_last != profile) {
      _last = profile;
      _count = 0;
    }
    return ++_count == 4 ? profile : null;
  }
}
