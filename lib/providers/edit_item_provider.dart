import 'dart:convert';

import 'package:jms/providers/user_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/api_result.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/item_editing_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/screens/metadata/edit_item.dart';

final editItemProvider = StateNotifierProvider.autoDispose<EditItemNotifier, ItemEditingModel>(
  (ref) => EditItemNotifier(ref),
);

class EditItemNotifier extends StateNotifier<ItemEditingModel> {
  EditItemNotifier(this.ref) : super(ItemEditingModel()) {
    ref.listen(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) => _clear());
    ref.listen(serverUrlProvider, (_, _) => _clear());
  }

  final Ref ref;
  late final api = ref.read(jellyApiProvider);
  int _session = 0;
  final _requests = <ImageType, Future<bool>>{};
  int _artwork = 0;
  static const _readTimeout = Duration(seconds: 30);

  Map<String, dynamic>? get getFields => state.editAbleFields();
  Map<String, dynamic>? get advancedFields => state.editAdvancedAbleFields(ref);

  int get session => _session;

  void _clear({bool loading = false}) {
    ++_session;
    _requests.clear();
    state = ItemEditingModel(loadFailed: !loading);
  }

  bool _active(int session) => mounted && _session == session;

  Future<void> fetchInformation(String id) async {
    if (state.saving) return;
    _clear(loading: true);
    final session = _session;
    try {
      final response = await api.usersUserIdItemsItemIdGet(itemId: id).timeout(_readTimeout);
      if (!_active(session)) return;
      final item = response.body;
      if (!response.isSuccessful || item == null || id.isEmpty || item.id != id) throw const FormatException();
      final data = jsonDecode(response.bodyString) as Map<String, dynamic>;
      if (data["Id"] != id) throw const FormatException();
      final original = Map<String, dynamic>.unmodifiable(data);
      final (images, details) = await (
        api.itemsItemIdImagesGet(itemId: id).timeout(_readTimeout).apiResult,
        api.itemsItemIdMetadataEditorGet(itemId: id).timeout(_readTimeout).apiResult,
      ).wait;
      if (!_active(session)) return;
      final draft = state.copyWith(
        item: () => item,
        json: () => original,
        editedJson: () => original,
        editorInfo: () => details.data,
      );
      state = _withArtwork(draft, images.data);
    } catch (_) {
      if (_active(session)) state = ItemEditingModel(loadFailed: true);
    }
  }

  ItemEditingModel _withArtwork(ItemEditingModel draft, List<ImageInfo>? rows) {
    final groups = <ImageType, List<EditingImageModel>>{};
    for (final row in rows ?? const <ImageInfo>[]) {
      final type = row.imageType;
      if (type == null || !_art.containsValue(type)) continue;
      (groups[type] ??= []).add(EditingImageModel.fromImage(row, draft.item!.id, ref));
    }
    for (final type in _art.values) {
      draft = draft.withImages(type, draft.imagesFor(type).copyWith(serverImages: groups[type] ?? const []));
    }
    return draft.copyWith(imagesUnavailable: rows == null);
  }

  Future<void> refreshArtwork() async {
    final id = state.item?.id;
    if (id != null && !state.saving) await _readArtwork(id);
  }

  Future<void> _readArtwork(String id) async {
    final session = _session, request = ++_artwork;
    final result = await api.itemsItemIdImagesGet(itemId: id).timeout(_readTimeout).apiResult;
    if (_active(session) && request == _artwork) state = _withArtwork(state, result.data);
  }

  Future<bool> fetchRemoteImages({ImageType type = ImageType.primary}) {
    final id = state.item?.id;
    if (id == null) return Future.value(false);
    final cached = _requests[type];
    if (cached != null) return cached;
    // At most one entry per tab, all invalidated by a language, item or session change.
    late final Future<bool> request;
    request = api
        .itemsItemIdRemoteImagesGet(itemId: id, type: type, includeAllLanguages: state.includeAllImages)
        .timeout(_readTimeout)
        .apiResult
        .then((result) {
          if (!mounted || _requests[type] != request) return false;
          if (!result.isSuccess || result.data == null) {
            _requests.remove(type);
            return false;
          }
          final images = result.data!.images?.map(EditingImageModel.fromDto).toList() ?? const <EditingImageModel>[];
          state = state.withImages(type, state.imagesFor(type).copyWith(images: images));
          return true;
        });
    return _requests[type] = request;
  }

  Future<void> updateField(MapEntry<String, dynamic> field) async {
    final draft = state.editedJson;
    if (state.saving || draft == null || draft[field.key] == field.value) return;
    state = state.copyWith(editedJson: () => Map.unmodifiable({...draft, field.key: field.value}));
  }

  void updateNumber(String key, String raw, num? value) {
    if (state.saving || state.editedJson == null) return;
    if (value == null || !value.isFinite) {
      state = state.copyWith(invalidNumbers: {...state.invalidNumbers, key: raw});
    } else {
      if (state.invalidNumbers.containsKey(key)) {
        state = state.copyWith(invalidNumbers: Map.of(state.invalidNumbers)..remove(key));
      }
      updateField(MapEntry(key, value));
    }
  }

  Future<void> resetChanged() async {
    if (!state.saving) state = state.copyWith(editedJson: () => state.json, invalidNumbers: const {});
  }

  static const _art = {
    MetaEditOptions.primary: ImageType.primary,
    MetaEditOptions.logo: ImageType.logo,
    MetaEditOptions.backdrops: ImageType.backdrop,
  };

  Future<ApiResult<ItemBaseModel>?> saveInformation(Set<MetaEditOptions> options) async {
    final id = state.item?.id;
    final draft = state.editedJson;
    if (state.saving || id == null || draft == null || state.invalidNumbers.isNotEmpty || options.isEmpty) {
      return null;
    }
    final session = _session;
    var mustReloadArt = false;
    final failure = ApiResult<ItemBaseModel>.failure(ApiError(message: "Unable to save changes"));
    state = state.copyWith(saving: true);
    try {
      // Checkpoint each confirmed write. Jellyfin accepts these as separate requests.
      if (!identical(draft, state.json) && options.any((option) => !_art.containsKey(option))) {
        final result = await api.itemsItemIdPost(itemId: id, body: BaseItemDto.fromJson(draft));
        if (!_active(session)) return null;
        if (!result.isSuccessful) return failure;
        state = state.copyWith(json: () => draft, changedOnServer: true);
      }

      for (final entry in _art.entries) {
        if (!options.contains(entry.key)) continue;
        final type = entry.value;
        for (final image in state.imagesFor(type).pending) {
          if (!_active(session)) return null;
          final bytes = image.imageData;
          if (bytes == null && image.url?.isNotEmpty != true) return failure;
          final result = bytes != null
              ? await api.itemIdImagesImageTypePost(type, id, bytes)
              : await api.itemsItemIdRemoteImagesDownloadPost(itemId: id, type: type, imageUrl: image.url);
          if (!_active(session)) return null;
          if (result?.isSuccessful != true) return failure;
          ++_artwork;
          mustReloadArt = true;
          state = state.withImages(type, state.imagesFor(type).confirmed(image)).copyWith(changedOnServer: true);
        }
      }
      final updated = await api.usersUserIdItemsItemIdGet(itemId: id).timeout(_readTimeout);
      if (!_active(session)) return null;
      if (!updated.isSuccessful || updated.body?.id != id) return failure;
      mustReloadArt = false;
      return ApiResult.success(updated.body);
    } catch (_) {
      return _active(session) ? failure : null;
    } finally {
      try {
        if (_active(session) && mustReloadArt) await _readArtwork(id);
      } finally {
        if (_active(session)) state = state.copyWith(saving: false);
      }
    }
  }

  void selectImage(ImageType type, EditingImageModel? image) {
    if (state.saving || state.item == null) return;
    final group = state.imagesFor(type);
    if (type != ImageType.backdrop) {
      state = state.withImages(type, group.copyWith(selected: () => image == group.selected ? null : image));
    } else if (image != null) {
      final selection = List.of(group.selection);
      if (!selection.remove(image)) selection.add(image);
      state = state.withImages(type, group.copyWith(selection: selection));
    }
  }

  void setIncludeImages(bool value) {
    if (state.saving || value == state.includeAllImages) return;
    _requests.clear();
    var draft = state.copyWith(includeAllImages: value);
    for (final type in _art.values) {
      draft = draft.withImages(type, draft.imagesFor(type).copyWith(images: const []));
    }
    state = draft;
  }

  void addCustomImages(ImageType type, Iterable<EditingImageModel> list) {
    if (state.saving || state.item == null) return;
    final additions = list.toSet();
    if (additions.isEmpty) return;
    final group = state.imagesFor(type);
    state = state.withImages(
      type,
      group.copyWith(
        customImages: {...group.customImages, ...additions}.toList(),
        selected: () => type == ImageType.backdrop ? null : additions.first,
        selection: type == ImageType.backdrop ? {...group.selection, ...additions}.toList() : const [],
      ),
    );
  }

  Future<bool> deleteImage(ImageType type, EditingImageModel image) async {
    final id = state.item?.id;
    if (id == null ||
        state.saving ||
        type != image.type ||
        (type == ImageType.backdrop && image.index == null) ||
        !state.imagesFor(type).serverImages.any((row) => identical(row, image))) {
      return false;
    }
    final session = _session;
    state = state.copyWith(saving: true);
    try {
      final result = await api.itemsItemIdImagesImageTypeDelete(itemId: id, imageType: type, imageIndex: image.index);
      if (!_active(session) || !result.isSuccessful) return false;
      // Removing a backdrop can renumber every subsequent index.
      state = _withArtwork(state.copyWith(changedOnServer: true), null);
      await _readArtwork(id);
      return true;
    } catch (_) {
      return false;
    } finally {
      if (_active(session)) state = state.copyWith(saving: false);
    }
  }
}
