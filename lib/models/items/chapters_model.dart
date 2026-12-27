import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/providers/image_provider.dart';
import 'package:jms/util/custom_cache_manager.dart';

class Chapter {
  final String name;
  final String imageUrl;
  final Uint8List? imageData;
  final Duration startPosition;
  Chapter({
    required this.name,
    required this.imageUrl,
    this.imageData,
    required this.startPosition,
  });

  ImageProvider get imageProvider {
    if (imageData != null) {
      return Image.memory(imageData!).image;
    }
    if (imageUrl.startsWith("http")) {
      return CachedNetworkImageProvider(
        cacheKey: name + imageUrl,
        cacheManager: CustomCacheManager.instance,
        imageUrl,
      );
    } else {
      return Image.file(
        key: Key(name + imageUrl),
        File(imageUrl),
      ).image;
    }
  }

  static List<Chapter> chaptersFromInfo(
      String itemId, List<dto.ChapterInfo> chapters, Ref ref) {
    return chapters
        // Missing timestamps are not chapter starts. Keep the original server
        // index for thumbnails even when malformed entries are discarded.
        .mapIndexed((index, element) {
          final ticks = element.startPositionTicks;
          if (ticks == null || ticks < 0) return null;
          return Chapter(
            name: element.name ?? "",
            imageUrl:
                ref.read(imageUtilityProvider).getChapterUrl(itemId, index),
            startPosition: Duration(microseconds: ticks ~/ 10),
          );
        })
        .whereType<Chapter>()
        .toList();
  }

  Chapter copyWith({
    String? name,
    String? imageUrl,
    Duration? startPosition,
  }) {
    return Chapter(
      name: name ?? this.name,
      imageUrl: imageUrl ?? this.imageUrl,
      startPosition: startPosition ?? this.startPosition,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'name': name,
      'imageUrl': imageUrl,
      'startPosition': startPosition.inMilliseconds,
    };
  }

  factory Chapter.fromMap(Map<String, dynamic> map) {
    return Chapter(
      name: map['name'] ?? '',
      imageUrl: map['imageUrl'] ?? '',
      startPosition: Duration(milliseconds: map['startPosition'] as int),
    );
  }

  String toJson() => json.encode(toMap());

  factory Chapter.fromJson(String source) =>
      Chapter.fromMap(json.decode(source));
}

extension ChapterExtension on List<Chapter> {
  ChapterNavigation navigationAt(Duration position, {Duration? duration}) =>
      ChapterTimeline(this, duration: duration).at(position);

  Chapter? getChapterFromDuration(Duration duration) =>
      lastWhereOrNull((chapter) => chapter.startPosition < duration);
}

typedef ChapterNavigation = ({List<Chapter> chapters, Chapter? previous, Chapter? next});

/// Normalize once per source and duration. Equal starts retain the first
/// thumbnail, and unknown durations impose no upper bound.
class ChapterTimeline {
  final _starts = SplayTreeMap<Duration, Chapter>();
  late final List<Chapter> chapters = List.unmodifiable(_starts.values);

  ChapterTimeline(Iterable<Chapter> source, {Duration? duration}) {
    for (final chapter in source) {
      final start = chapter.startPosition;
      if (start.isNegative || (duration != null && duration > Duration.zero && start >= duration)) continue;
      _starts.putIfAbsent(start, () => chapter);
    }
  }

  ChapterNavigation at(Duration position) => (
        chapters: chapters,
        previous: _starts[_starts.lastKeyBefore(position)],
        next: _starts[_starts.firstKeyAfter(position)],
      );
}
