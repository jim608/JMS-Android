import 'package:material_ui/material_ui.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/jms_image.dart';

final _enabled = clientSettingsProvider.select((value) => value.backgroundImage != BackgroundType.disabled);

// The current page, sidebar and title bar share one backdrop per active account.
final _backgroundImageProvider = StateNotifierProvider.autoDispose<_Backdrop, ImageData?>((ref) {
  ref.watch(userProvider.select((user) => (user?.id, user?.credentials)));
  ref.watch(_enabled);
  return _Backdrop(ref);
});

class _Backdrop extends StateNotifier<ImageData?> {
  _Backdrop(this.ref) : super(null);
  final Ref ref;
  int _request = 0;

  ImageData? _available(ItemBaseModel item) =>
      item.parentBaseModel.getPosters?.randomBackDrop ?? item.getPosters?.randomBackDrop;

  Future<void> update(BackgroundImage source, bool Function() active) async {
    if (!mounted || !active()) return;
    final request = ++_request;
    final item = source.images.isEmpty ? randomImageCandidate(source.items) : null;
    var image = item == null ? randomImageCandidate(source.images)?.randomBackDrop : _available(item);
    if (image == null && item != null) {
      final id = item.type == FladderItemType.series ? item.parentId ?? item.id : item.id;
      if (id.isEmpty) return;
      try {
        final response = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: id);
        if (!mounted || !active() || request != _request || !response.isSuccessful) return;
        final details = response.body;
        if (details != null) image = _available(details);
      } catch (_) {
        // Background art is optional. Leave the current page usable offline.
        return;
      }
    }
    if (image != null && image != state) state = image;
  }
}

class BackgroundImage extends ConsumerStatefulWidget {
  final List<ItemBaseModel> items;
  final List<ImagesData> images;
  const BackgroundImage({this.items = const [], this.images = const [], super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _BackgroundImageState();
}

class _BackgroundImageState extends ConsumerState<BackgroundImage> {
  bool _dirty = true;
  int _revision = 0;

  @override
  void didUpdateWidget(covariant BackgroundImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.images.equals(widget.images) || !_sameItems(oldWidget.items, widget.items)) {
      _dirty = true;
      _revision++;
    }
  }

  bool _sameItems(List<ItemBaseModel> a, List<ItemBaseModel> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].type != b[i].type ||
          a[i].parentId != b[i].parentId ||
          a[i].getPosters != b[i].getPosters) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(clientSettingsProvider.select((value) => value.backgroundImage));
    final image = ref.watch(_backgroundImageProvider);
    if (settings == BackgroundType.disabled) {
      _dirty = true;
      return const SizedBox.shrink();
    }
    if (_dirty && (widget.images.isNotEmpty || widget.items.isNotEmpty)) {
      _dirty = false;
      final owner = ref.read(_backgroundImageProvider.notifier);
      final revision = _revision;
      bool active() => mounted && _revision == revision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (active()) owner.update(widget, active);
      });
    }
    if (image == null) return const SizedBox.shrink();
    return RepaintBoundary(
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 250),
        child: Container(
          key: ObjectKey(image),
          foregroundDecoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: settings.opacityValues),
          ),
          child: JmsImage(
            image: image,
            fit: BoxFit.cover,
            decodeHeight: 64,
            blurOnly: settings == BackgroundType.blurred,
          ),
        ),
      ),
    );
  }
}
