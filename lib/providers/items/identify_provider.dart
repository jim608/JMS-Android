import 'package:flutter/widgets.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/api_result.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/service_provider.dart';

class IdentifyModel {
  final ItemBaseModel? item;
  final String searchString;
  final List<ExternalIdInfo> externalIds;
  final Map<String, String> keys;
  final List<RemoteSearchResult> results;
  final int? year;
  final bool replaceAllImages;
  final bool processing;
  IdentifyModel({
    this.item,
    this.searchString = "",
    this.externalIds = const [],
    this.keys = const {},
    this.results = const [],
    this.year,
    this.replaceAllImages = true,
    this.processing = false,
  });

  Map<String, dynamic> get body => {
        "SearchInfo": {
          "ProviderIds": keys,
          "Name": searchString,
          "Year": year,
        },
        "ItemId": item?.id,
      }..removeWhere((key, value) => value == null);

  IdentifyModel copyWith({
    ValueGetter<ItemBaseModel?>? item,
    String? searchString,
    List<ExternalIdInfo>? externalIds,
    Map<String, String>? keys,
    List<RemoteSearchResult>? results,
    ValueGetter<int?>? year,
    bool? replaceAllImages,
    bool? processing,
  }) {
    return IdentifyModel(
      item: item != null ? item() : this.item,
      searchString: searchString ?? this.searchString,
      externalIds: externalIds ?? this.externalIds,
      keys: keys ?? this.keys,
      results: results ?? this.results,
      year: year != null ? year() : this.year,
      replaceAllImages: replaceAllImages ?? this.replaceAllImages,
      processing: processing ?? this.processing,
    );
  }
}

final identifyProvider = StateNotifierProvider.autoDispose.family<IdentifyNotifier, IdentifyModel, String>((ref, id) {
  return IdentifyNotifier(ref, id);
});

class IdentifyNotifier extends StateNotifier<IdentifyModel> {
  IdentifyNotifier(this.ref, this.id) : super(IdentifyModel());

  final String id;
  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  Future<void> fetchInformation() async {
    if (state.processing) return;
    state = state.copyWith(processing: true);
    try {
      final item = await api.usersUserIdItemsItemIdGet(itemId: id);
      if (!mounted) return;
      final itemModel = item.bodyOrThrow;
      final response = await api.itemsItemIdExternalIdInfosGet(itemId: id);
      if (!mounted) return;
      state = state.copyWith(
        item: () => itemModel,
        externalIds: response.body,
        searchString: itemModel.name,
        year: () => itemModel.overview.yearAired,
        keys: {for (final element in response.body ?? const <ExternalIdInfo>[]) element.key ?? "": ""},
      );
    } finally {
      if (mounted) state = state.copyWith(processing: false);
    }
  }

  IdentifyModel update(IdentifyModel Function(IdentifyModel state) cb) => state = cb(state);

  void clearFields() {
    state = state.copyWith(
      searchString: "",
      year: () => null,
      keys: {for (final key in state.keys.keys) key: ""},
    );
  }

  void updateKey(MapEntry<String, String> map) {
    state = state.copyWith(keys: {...state.keys, map.key: map.value});
  }

  Future<Response<List<RemoteSearchResult>>?> remoteSearch() async {
    if (state.item == null || state.processing) return null;
    state = state.copyWith(processing: true);
    try {
      final response = state.item is SeriesModel
          ? await api.itemsRemoteSearchSeriesPost(body: SeriesInfoRemoteSearchQuery.fromJson(state.body))
          : await api.itemsRemoteSearchMoviePost(body: MovieInfoRemoteSearchQuery.fromJson(state.body));
      if (mounted) state = state.copyWith(results: response.isSuccessful ? response.body ?? [] : []);
      return response;
    } finally {
      if (mounted) state = state.copyWith(processing: false);
    }
  }

  Future<ApiResult<dynamic>?> setIdentity(RemoteSearchResult result) async {
    if (state.item == null || state.processing) return null;
    state = state.copyWith(processing: true);
    try {
      final response = await api.itemsRemoteSearchApplyItemIdPost(
          itemId: state.item?.id ?? "", body: RemoteSearchResult.fromJson(result.toJson()));
      return response.apiResult;
    } finally {
      if (mounted) state = state.copyWith(processing: false);
    }
  }
}
