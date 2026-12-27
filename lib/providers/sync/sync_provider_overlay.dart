import 'dart:convert';

import 'package:collection/collection.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/transcode_download_model.dart';
import 'package:jms/models/syncing/transcode_music_download_model.dart';
import 'package:jms/providers/sync/sync_provider_media.dart';
import 'package:jms/providers/sync_provider.dart';

Future<void> _saveOverlay(SyncedItem row, Map<String, dynamic> data, bool Function()? current) async {
  if (current?.call() == false) return;
  if (!await replaceOfflineAsset(row.overlayFile, utf8.encode(jsonEncode(data)), current) && current?.call() != false) {
    throw StateError('Unable to save offline playback options.');
  }
}

extension SyncOverlayHelpers on SyncNotifier {
  Future<void> writeOverlayFile(
    SyncedItem syncItem,
    TranscodeDownloadModel transcodeModel,
    List<SubStreamModel> subtitles, {
    bool Function()? current,
  }) async {
    if (!syncItem.dataFile.existsSync()) return;

    if (!transcodeModel.enabled) {
      if (subtitles.isNotEmpty) {
        final dataContent = await syncItem.dataFile.readAsString();
        final originalDto = BaseItemDto.fromJson(jsonDecode(dataContent));
        final originalSource = originalDto.mediaSources?.firstOrNull;
        if (originalSource != null) {
          final subStreams = subtitles
              .map((sub) => MediaStream(
                    type: MediaStreamType.subtitle,
                    codec: sub.codec,
                    language: sub.language,
                    title: sub.title,
                    displayTitle: sub.displayTitle,
                    isDefault: sub.isDefault,
                    isExternal: true,
                    index: sub.index,
                    supportsExternalStream: true,
                  ))
              .toList();

          final originalStreams =
              originalSource.mediaStreams?.where((s) => s.type != MediaStreamType.subtitle).toList() ?? [];

          final overlaySource = originalSource.copyWith(
            mediaStreams: [...originalStreams, ...subStreams],
          );

          final overlay = {
            'isTranscoded': false,
            'container': originalDto.container,
            'mediaSources': [overlaySource.toJson()],
          };

          await _saveOverlay(syncItem, overlay, current);
        }
      } else {
        if (current?.call() != false && syncItem.overlayFile.existsSync()) {
          await syncItem.overlayFile.delete();
        }
      }
      return;
    }

    final originalDto = BaseItemDto.fromJson(jsonDecode(syncItem.dataFile.readAsStringSync()));
    final originalSource = originalDto.mediaSources?.firstOrNull;
    if (originalSource == null) return;

    final videoStreams =
        (originalSource.mediaStreams?.where((s) => s.type == MediaStreamType.video).toList() ?? []).map((stream) {
      final targetHeight = transcodeModel.maxHeight.value;
      final targetWidth = _calculateWidth(stream.width, stream.height, targetHeight);
      final codecName = transcodeModel.videoCodec.name;
      final displayTitle = '${targetHeight}p $codecName SDR';
      return stream.copyWithWrapped(
        codec: Wrapped.value(codecName.toLowerCase()),
        height: Wrapped.value(targetHeight),
        width: Wrapped.value(targetWidth),
        bitRate: Wrapped.value(transcodeModel.maxBitrate.bitRate),
        displayTitle: Wrapped.value(displayTitle),
        videoRange: const Wrapped.value(VideoRange.sdr),
        videoRangeType: const Wrapped.value(VideoRangeType.sdr),
        hdr10PlusPresentFlag: const Wrapped.value(false),
        isAVC: Wrapped.value(transcodeModel.videoCodec == VideoCodec.h264),
        profile: Wrapped.value(_transcodeProfile(transcodeModel.videoCodec)),
      );
    }).toList();

    final audioStreams = originalSource.mediaStreams?.where((s) => s.type == MediaStreamType.audio).map((stream) {
          final codecName = transcodeModel.audioCodec.name;
          return stream.copyWith(
            codec: codecName.toLowerCase(),
            displayTitle: stream.displayTitle?.replaceAll(
                  RegExp(stream.codec ?? '', caseSensitive: false),
                  codecName,
                ) ??
                codecName,
          );
        }).toList() ??
        [];

    final subStreams = subtitles
        .map((sub) => MediaStream(
              type: MediaStreamType.subtitle,
              codec: sub.codec,
              language: sub.language,
              title: sub.title,
              displayTitle: sub.displayTitle,
              isDefault: sub.isDefault,
              isExternal: true,
              index: sub.index,
              supportsExternalStream: true,
            ))
        .toList();

    final overlaySource = originalSource.copyWith(
      container: transcodeModel.container.name,
      bitrate: transcodeModel.maxBitrate.bitRate,
      mediaStreams: [...videoStreams, ...audioStreams, ...subStreams],
    );

    final overlay = {
      'isTranscoded': true,
      'container': transcodeModel.container.name,
      'mediaSources': [overlaySource.toJson()],
    };

    await _saveOverlay(syncItem, overlay, current);
  }

  Future<void> writeMusicOverlayFile(
    SyncedItem syncItem,
    TranscodeMusicDownloadModel transcodeModel, {
    bool Function()? current,
  }) async {
    if (!syncItem.dataFile.existsSync()) return;

    if (!transcodeModel.enabled) {
      if (current?.call() != false && syncItem.overlayFile.existsSync()) {
        await syncItem.overlayFile.delete();
      }
      return;
    }

    final dataContent = await syncItem.dataFile.readAsString();
    final originalDto = BaseItemDto.fromJson(jsonDecode(dataContent));
    final originalSource = originalDto.mediaSources?.firstOrNull;
    if (originalSource == null) return;

    final audioStreams = originalSource.mediaStreams?.where((s) => s.type == MediaStreamType.audio).map((stream) {
          final codecName = transcodeModel.audioCodec.name;
          return stream.copyWith(
            codec: codecName.toLowerCase(),
            bitRate: transcodeModel.maxBitrate.bitRate,
            displayTitle: stream.displayTitle?.replaceAll(
                  RegExp(stream.codec ?? '', caseSensitive: false),
                  codecName.toUpperCase(),
                ) ??
                codecName.toUpperCase(),
          );
        }).toList() ??
        [];

    final overlaySource = originalSource.copyWith(
      container: transcodeModel.container.name,
      bitrate: transcodeModel.maxBitrate.bitRate,
      mediaStreams: [...audioStreams],
    );

    final overlay = {
      'isTranscoded': true,
      'container': transcodeModel.container.name,
      'mediaSources': [overlaySource.toJson()],
    };

    await _saveOverlay(syncItem, overlay, current);
  }

  Future<void> writePlaylistChildrenOverlay(
    SyncedItem syncItem,
    List<String> childIds, {
    bool Function()? current,
  }) async {
    final overlay = {
      ...?syncItem.offlineOverlay,
      'playlistChildIds': childIds,
    };

    await _saveOverlay(syncItem, overlay, current);
  }

  static int? _calculateWidth(int? originalWidth, int? originalHeight, int targetHeight) {
    if (originalWidth == null || originalHeight == null || originalHeight == 0) {
      return null;
    }
    return ((originalWidth / originalHeight) * targetHeight).round();
  }

  static String _transcodeProfile(VideoCodec codec) => switch (codec) {
        VideoCodec.h264 => 'High',
        VideoCodec.h265 => 'Main',
        VideoCodec.vp9 => 'Profile 0',
        VideoCodec.av1 => 'Main',
      };
}
