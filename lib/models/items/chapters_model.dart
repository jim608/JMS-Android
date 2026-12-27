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

  /// Index of the playing chapter in a normalized timeline. A cut belongs to
  /// the chapter that starts there, independently of the strict skip actions.
  int chapterIndexAt(Duration position) {
    int lo = 0, hi = length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (this[mid].startPosition <= position) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }
}

typedef ChapterNavigation = ({List<Chapter> chapters, Chapter? previous, Chapter? next});

/// Normalize once per source and duration. Equal starts retain the first
/// thumbnail, and unknown durations impose no upper bound.
class ChapterTimeline {
  final List<Chapter> chapters;

  ChapterTimeline._(this.chapters);

  factory ChapterTimeline(Iterable<Chapter> source, {Duration? duration}) {
    final starts = <Duration, Chapter>{};
    for (final chapter in source) {
      final start = chapter.startPosition;
      if (start.isNegative || (duration != null && duration > Duration.zero && start >= duration)) continue;
      starts.putIfAbsent(start, () => chapter);
    }
    final ordered = starts.values.toList()..sort((a, b) => a.startPosition.compareTo(b.startPosition));
    return ChapterTimeline._(List.unmodifiable(ordered));
  }

  ChapterNavigation at(Duration position) {
    final current = chapters.chapterIndexAt(position);
    final previous = current >= 0 && chapters[current].startPosition == position ? current - 1 : current;
    return (
      chapters: chapters,
      previous: previous < 0 ? null : chapters[previous],
      next: current + 1 < chapters.length ? chapters[current + 1] : null,
    );
  }
}
