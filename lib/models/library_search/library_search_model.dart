import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/library_filter_model.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/map_bool_helper.dart';

part 'library_search_model.freezed.dart';

@Freezed(copyWith: true)
abstract class LibrarySearchModel with _$LibrarySearchModel {
  const factory LibrarySearchModel({
    @Default(false) bool loading,
    @Default(false) bool selecteMode,
    @Default(<ItemBaseModel, bool>{}) Map<ItemBaseModel, bool> folderOverwrite,
    @Default(<ViewModel, bool>{}) Map<ViewModel, bool> views,
    @Default(<ItemBaseModel>[]) List<ItemBaseModel> posters,
    @Default(<ItemBaseModel>[]) List<ItemBaseModel> selectedPosters,
    @Default(LibraryFilterModel()) LibraryFilterModel filters,
    @Default(<String, int>{}) Map<String, int> lastIndices,
    @Default(<String, int>{}) Map<String, int> libraryItemCounts,
    @Default(false) bool fetchingItems,
  }) = _LibrarySearchModel;
}

extension LibraryEntryIdentity on ItemBaseModel {
  // A playlist can contain multiple references to the same media item.
  // Library entries still compare by item ID when no entry ID is supplied.
  Object get libraryKey => playlistId?.isNotEmpty == true ? (id, playlistId) : id;
}

/// Membership for an immutable selection. Visit only as far as the first
/// match, then reuse the prefix across cells and scrolls.
class LibrarySelection {
  LibrarySelection._(this._items);
  final List<ItemBaseModel> _items;
  late final _keys = <Object>{};
  int _next = 0;

  // Riverpod keeps the current index when only loading or paging changes.
  // Equality depends only on the immutable list backing this selection.
  @override
  bool operator ==(Object other) => other is LibrarySelection && other._items == _items;
  @override
  int get hashCode => _items.hashCode;

  bool contains(Object key) {
    if (_keys.contains(key)) return true;
    while (_next < _items.length) {
      final current = _items[_next++].libraryKey;
      _keys.add(current);
      if (current == key) return true;
    }
    return false;
  }
}

extension LibrarySearchModelX on LibrarySearchModel {
  LibrarySelection get selectedKeys => LibrarySelection._(selectedPosters);
  bool get hasActiveFilters => filters.hasActiveFilters;

  int get totalItemCount {
    if (libraryItemCounts.isEmpty) return posters.length;
    int totalCount = 0;
    for (var item in libraryItemCounts.values) {
      totalCount += item;
    }
    return totalCount;
  }

  bool get allDoneFetching {
    if (libraryItemCounts.isEmpty) return false;
    if (libraryItemCounts.length != lastIndices.length) {
      return false;
    } else {
      for (var item in libraryItemCounts.entries) {
        if (lastIndices[item.key] != item.value) {
          return false;
        }
      }
    }
    return true;
  }

  String searchBarTitle(BuildContext context) {
    if (folderOverwrite.isNotEmpty) {
      return "${context.localized.search} ${folderOverwrite.included.map((e) => e.name).join(",")}...";
    }
    return views.included.length == 1
        ? "${context.localized.search} ${views.included.first.name}..."
        : "${context.localized.search} ${context.localized.library(2)}...";
  }

  List<ItemBaseModel> get activePosters => selectedPosters.isNotEmpty ? selectedPosters : posters;

  bool get showOpenMultiple =>
      totalItemCount > 0 &&
      selectedPosters.isNotEmpty &&
      selectedPosters.every(
        (item) => const {
          FladderItemType.folder,
          FladderItemType.photoAlbum,
          FladderItemType.musicAlbum,
          FladderItemType.musicArtist,
          FladderItemType.series,
          FladderItemType.season,
        }.contains(item.type),
      );

  bool _allows(Set<FladderItemType> types) {
    if (totalItemCount == 0) return false;
    final visible = activePosters;
    if (visible.isNotEmpty) return visible.any((item) => types.contains(item.type));
    final enabled = filters.types.included;
    return enabled.isEmpty || enabled.any(types.contains);
  }

  bool get showPlayButtons => _allows(const {...FladderItemType.playable, FladderItemType.folder});
  bool get showGalleryButtons =>
      _allows(const {...FladderItemType.galleryItem, FladderItemType.photoAlbum, FladderItemType.folder});
  bool get showMusicButtons => _allows(const {...FladderItemType.musicPlayable, FladderItemType.folder});

  LibrarySearchModel resetLazyLoad() {
    return copyWith(selectedPosters: [], lastIndices: const {}, libraryItemCounts: const {});
  }

  LibrarySearchModel fullReset() {
    return copyWith(posters: [], selectedPosters: [], lastIndices: const {}, libraryItemCounts: const {});
  }

  LibrarySearchModel setFiltersToDefault() {
    return copyWith(filters: const LibraryFilterModel());
  }

  (int? min, int? max) get yearRange {
    final years = filters.years.included;
    if (years.isEmpty) return (null, null);
    return (
      years.reduce((value, element) => value < element ? value : element),
      years.reduce((value, element) => value > element ? value : element),
    );
  }

  (int min, int max) get availableYearRange {
    final years = filters.years.keys;
    if (years.isEmpty) return (DateTime.now().year - 100, DateTime.now().year + 10);
    return (
      years.reduce((value, element) => value < element ? value : element),
      years.reduce((value, element) => value > element ? value : element),
    );
  }

  List<String> get currentIds => folderOverwrite.isNotEmpty
      ? folderOverwrite.included.map((e) => e.id).toList()
      : views.included.map((e) => e.id).toList();

  bool shouldRefresh(LibrarySearchModel other) {
    return !const DeepCollectionEquality().equals(folderOverwrite, other.folderOverwrite) ||
        !const DeepCollectionEquality().equals(views, other.views) ||
        filters != other.filters;
  }
}
