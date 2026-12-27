import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:path/path.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/models/items/trick_play_model.dart';
import 'package:jms/models/syncing/transcode_download_model.dart';
import 'package:jms/util/localization_helper.dart';

part 'sync_item.freezed.dart';

@Freezed(copyWith: true)
abstract class SyncedItem with _$SyncedItem {
  const SyncedItem._();

  factory SyncedItem({
    required String id,
    @Default(false) bool syncing,
    String? parentId,
    required String userId,
    String? path,
    @Default(false) bool markedForDelete,
    String? sortName,
    int? fileSize,
    String? videoFileName,
    MediaSegmentsModel? mediaSegments,
    TrickPlayModel? fTrickPlayModel,
    ImagesData? fImages,
    @Default([]) List<Chapter> fChapters,
    @Default([]) List<SubStreamModel> subtitles,
    @Default(false) bool unSyncedData,
    @UserDataJsonSerializer() UserData? userData,
    TranscodeDownloadModel? transcodeDownloadModel,
    // ignore: invalid_annotation_target
    @JsonKey(includeFromJson: false, includeToJson: false) ItemBaseModel? itemModel,
  }) = _SyncItem;

  static String trickPlayPath = "TrickPlay";
  static String chaptersPath = "Chapters";

  List<Chapter> get chapters => fChapters.map((e) => e.copyWith(imageUrl: joinAll({"$path", e.imageUrl}))).toList();

  ImagesData? get images => fImages?.copyWith(
        primary: () => fImages?.primary?.copyWith(path: joinAll(["$path", "${fImages?.primary?.path}"])),
        logo: () => fImages?.logo?.copyWith(path: joinAll(["$path", "${fImages?.logo?.path}"])),
        backDrop: () => fImages?.backDrop?.map((e) => e.copyWith(path: joinAll(["$path", (e.path)]))).toList(),
      );

  TrickPlayModel? get trickPlayModel => fTrickPlayModel?.copyWith(
      images: fTrickPlayModel?.images
              .map(
                (trickPlayPath) => joinAll(["$path", trickPlayPath]),
              )
              .toList() ??
          []);

  File get dataFile => File(joinAll(["$path", "data.json"]));
  File get overlayFile => File(joinAll(["$path", "overlay.json"]));
  File get lyricsFile => File(joinAll(["$path", "lyrics.json"]));

  Future<List<String>> getPlaylistChildIdsAsync() async {
    if (!overlayFile.existsSync()) return [];
    try {
      final content = await overlayFile.readAsString();
      final overlay = jsonDecode(content) as Map<String, dynamic>;
      final ids = overlay['playlistChildIds'];
      if (ids is List) return ids.whereType<String>().toList();
    } catch (_) {}
    return [];
  }

  Map<String, dynamic>? get offlineOverlay {
    try {
      if (overlayFile.existsSync()) return jsonDecode(overlayFile.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      // A missing or interrupted sidecar must not hide the original title.
    }
    return null;
  }

  bool get isTranscoded => offlineOverlay?['isTranscoded'] == true;

  LyricDto? get lyrics {
    if (!lyricsFile.existsSync()) return null;
    try {
      return LyricDto.fromJson(jsonDecode(lyricsFile.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? get _source {
    try {
      if (path == null || !dataFile.existsSync()) return null;
      return jsonDecode(dataFile.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // Older downloads can lack ServerId. A recorded origin takes precedence
  // over matching account and item IDs on a different Jellyfin server.
  Object? get storedServerId => _source?['ServerId'];

  SyncedItem? restore(Ref ref, bool Function(Object?) acceptsServer) {
    final source = _source;
    if (!acceptsServer(source?['ServerId'])) return null;
    return copyWith(itemModel: _itemModel(ref, _metadata(source)));
  }

  BaseItemDto? _metadata(Map<String, dynamic>? source) {
    if (source == null) return null;
    final BaseItemDto dto;
    try {
      dto = BaseItemDto.fromJson(source);
      if (dto.id != id) return null;
    } catch (_) {
      return null;
    }
    final overlay = offlineOverlay;
    if (overlay == null) return dto;
    try {
      return _applyOverlay(dto, overlay);
    } catch (_) {
      return dto;
    }
  }

  BaseItemDto? get data => _metadata(
    _source,
  )?.copyWith(userData: UserData.toDto(userData), path: videoFile.existsSync() ? videoFile.path : '');

  static BaseItemDto _applyOverlay(BaseItemDto dto, Map<String, dynamic> overlay) {
    final container = overlay['container'] as String?;
    final mediaSources = overlay['mediaSources'] as List<dynamic>?;

    return dto.copyWith(
      container: container ?? dto.container,
      mediaSources: mediaSources != null
          ? mediaSources.map((e) => MediaSourceInfo.fromJson(e as Map<String, dynamic>)).toList()
          : dto.mediaSources,
    );
  }

  Directory get trickPlayDirectory => Directory(joinAll(["$path", trickPlayPath]));
  File get videoFile => File(joinAll(["$path", "$videoFileName"]));
  Directory get directory => Directory(path ?? "");

  TaskStatus get status => switch (videoFile.existsSync()) {
        true => TaskStatus.complete,
        _ => TaskStatus.notFound,
      };

  bool get hasVideoFile => videoFileName?.isNotEmpty == true && ((fileSize ?? 0) > 0 || itemModel is PhotoModel);

  Future<bool> deleteMediaFiles(bool Function() current) async {
    for (final entity in [
      if (videoFileName?.isNotEmpty == true) videoFile,
      overlayFile,
      lyricsFile,
      trickPlayDirectory,
      Directory(join(directory.path, chaptersPath)),
    ]) {
      try {
        if (!current()) return false;
        final kind = await FileSystemEntity.type(entity.path, followLinks: false);
        if (kind == FileSystemEntityType.notFound) continue;
        final expected = entity is Directory ? FileSystemEntityType.directory : FileSystemEntityType.file;
        if (!current() || kind != expected) return false;
        await entity.delete(recursive: entity is Directory);
      } on FileSystemException {
        return false;
      }
    }
    return current();
  }

  ItemBaseModel? createItemModel(Ref ref) => _itemModel(ref, _metadata(_source));

  ItemBaseModel? _itemModel(Ref ref, BaseItemDto? itemDto) {
    if (itemDto == null) return null;
    final itemModel = ItemBaseModel.fromBaseDto(itemDto, ref);
    if (itemModel is PhotoModel) {
      final hasLocalFile = videoFile.existsSync();
      final ImagesData? fullImages = switch (itemModel.internalType) {
        FladderItemType.photo when hasLocalFile => (images ?? ImagesData()).copyWith(
            primary: () => (images?.primary ?? ImageData(key: id)).copyWith(path: videoFile.path),
          ),
        _ when hasLocalFile => images,
        _ => itemModel.images,
      };
      return itemModel.copyWith(
        thumbnail: images ?? itemModel.thumbnail,
        images: fullImages,
        userData: userData,
      );
    }
    return itemModel.copyWith(
      images: images,
      userData: userData,
    );
  }
}

extension StatusExtension on TaskStatus {
  IconData get icon => switch (this) {
        TaskStatus.enqueued => IconsaxPlusLinear.calendar_circle,
        TaskStatus.running => IconsaxPlusLinear.arrow_down_1,
        TaskStatus.complete => IconsaxPlusLinear.tick_circle,
        TaskStatus.notFound => IconsaxPlusLinear.warning_2,
        TaskStatus.failed => IconsaxPlusLinear.tag_cross,
        TaskStatus.canceled => IconsaxPlusLinear.tag_cross,
        TaskStatus.waitingToRetry => IconsaxPlusLinear.clock,
        TaskStatus.paused => IconsaxPlusLinear.pause_circle,
      };

  Color color(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    return isDarkMode
        ? switch (this) {
            TaskStatus.enqueued => Colors.blueAccent,
            TaskStatus.running => Colors.greenAccent,
            TaskStatus.complete => Colors.limeAccent,
            TaskStatus.notFound => const Color.fromARGB(255, 221, 135, 23),
            TaskStatus.canceled || TaskStatus.failed => Theme.of(context).colorScheme.error,
            TaskStatus.waitingToRetry => Colors.yellowAccent,
            TaskStatus.paused => Colors.tealAccent,
          }
        : switch (this) {
            TaskStatus.enqueued => Colors.blue,
            TaskStatus.running => Colors.green,
            TaskStatus.complete => Colors.lime,
            TaskStatus.notFound => const Color.fromARGB(255, 221, 135, 23),
            TaskStatus.canceled || TaskStatus.failed => Theme.of(context).colorScheme.error,
            TaskStatus.waitingToRetry => Colors.yellow,
            TaskStatus.paused => Colors.teal,
          };
  }

  String name(BuildContext context) => switch (this) {
        TaskStatus.enqueued => context.localized.syncStatusEnqueued,
        TaskStatus.running => context.localized.syncStatusRunning,
        TaskStatus.complete => context.localized.syncStatusSynced,
        TaskStatus.notFound => context.localized.syncStatusNotFound,
        TaskStatus.failed => context.localized.syncStatusFailed,
        TaskStatus.canceled => context.localized.syncStatusCanceled,
        TaskStatus.waitingToRetry => context.localized.syncStatusWaitingToRetry,
        TaskStatus.paused => context.localized.syncStatusPaused,
      };
}
