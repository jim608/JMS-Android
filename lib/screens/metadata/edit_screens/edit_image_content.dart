import 'package:material_ui/material_ui.dart';

import 'package:jms/models/items/images_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:jms/models/item_editing_model.dart';
import 'package:jms/providers/edit_item_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/file_picker.dart';
import 'package:jms/util/image_sizing.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/localization_helper.dart';

class EditImageContent extends ConsumerStatefulWidget {
  final ImageType type;
  const EditImageContent({required this.type, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _EditImageContentState();
}

class _EditImageContentState extends ConsumerState<EditImageContent> {
  bool _loading = true;
  bool _failed = false;
  int _request = 0;
  ImageType get type => widget.type;
  late final _editor = ref.read(editItemProvider.notifier);

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final request = ++_request;
    if (!_loading) setState(() => _loading = true);
    final ok = await _editor.fetchRemoteImages(type: type);
    if (mounted && request == _request) {
      setState(() {
        _loading = false;
        _failed = !ok;
      });
    }
  }

  Future<void> _delete(EditingImageModel image) async {
    final l = context.localized;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.editorDelete),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.delete),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final ok = await _editor.deleteImage(type, image);
    if (mounted && !ok) JmsSnack.show(l.somethingWentWrong, context: context);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.localized;
    final (group, all, unavailable) = ref.watch(
      editItemProvider.select((s) => (s.imagesFor(type), s.includeAllImages, s.imagesUnavailable)),
    );
    final size =
        AdaptiveLayout.poster(context).gridRatio * ref.watch(clientSettingsProvider.select((s) => s.posterSize));
    final hint = AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer
        ? l.metadataImageLongPressClick
        : l.metadataImageLongPressTouch;
    final existing = group.serverImages;
    final selected = group.pending.toSet();
    final extras = group.customImages;
    final images = group.images;
    // Keep selections visible if the language filter hides a previous result.
    final orphan = selected.isEmpty
        ? const <EditingImageModel>[]
        : (Set.of(selected)
                ..removeAll(extras)
                ..removeAll(images))
              .toList();
    final count = existing.length + orphan.length + extras.length + images.length;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(12),
          sliver: SliverToBoxAdapter(
            child: Column(
              spacing: 8,
              children: [
                FilePickerBar(
                  multipleFiles: type == ImageType.backdrop,
                  extensions: JmsFile.imageTypes,
                  urlPicked: (url) => _editor.addCustomImages(type, [EditingImageModel(providerName: l.url, url: url)]),
                  onFilesPicked: (files) => _editor.addCustomImages(
                    type,
                    files.map((file) => EditingImageModel(providerName: file.name, imageData: file.data)),
                  ),
                ),
                Row(
                  children: [
                    Expanded(child: Text(l.anyLanguage)),
                    Semantics(
                      label: l.anyLanguage,
                      child: Switch(
                        value: all,
                        onChanged: (value) {
                          _editor.setIncludeImages(value);
                          _load();
                        },
                      ),
                    ),
                  ],
                ),
                if (existing.isNotEmpty) Text(hint, style: Theme.of(context).textTheme.bodyMedium),
                if (unavailable) ...[
                  Text(l.editorImageLoad),
                  TextButton(onPressed: _editor.refreshArtwork, child: Text(l.retry)),
                ],
                if (_loading)
                  const LinearProgressIndicator()
                else if (_failed)
                  TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: Text(l.retry))
                else if (count == 0 && !unavailable)
                  Text(l.noResults),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          sliver: SliverGrid.builder(
            itemCount: count,
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: size.isFinite ? size.clamp(96, 640).toDouble() : 160,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
            ),
            itemBuilder: (context, index) {
              final offset = index - existing.length;
              final onServer = offset < 0;
              final image = onServer
                  ? existing[index]
                  : offset < extras.length
                  ? extras[offset]
                  : offset < extras.length + orphan.length
                  ? orphan[offset - extras.length]
                  : images[offset - extras.length - orphan.length];
              return _tile(image, onServer, onServer ? group.selected == null : selected.contains(image));
            },
          ),
        ),
      ],
    );
  }

  Widget _tile(EditingImageModel image, bool server, bool selected) {
    final l = context.localized;
    final label = server
        ? l.editorImage
        : [
            image.providerName,
            image.language,
            if (image.width > 0) '${image.width} × ${image.height}',
          ].where((s) => s.isNotEmpty).join(' · ');
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      child: Tooltip(
        message: label,
        child: FocusButton(
          onTap: () => _editor.selectImage(type, server ? null : image),
          onLongPress: server ? () => _delete(image) : null,
          onSecondaryTapDown: server ? (_) => _delete(image) : null,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(width: selected ? 3 : 1, color: selected ? colors.primary : colors.outlineVariant),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final bytes = image.imageData;
                      final url = image.url ?? '';
                      final size = ImageRequestSize.fromConstraints(context, box);
                      if (bytes == null && !validWebLink(url)) return const Icon(Icons.broken_image_outlined);
                      final ImageProvider provider = bytes != null
                          ? MemoryImage(bytes)
                          : ImageData(path: url, key: server ? image.providerName : '').imageProvider;
                      return Image(
                        image: ResizeImage(
                          provider,
                          width: size.width,
                          height: size.height,
                          policy: ResizeImagePolicy.fit,
                        ),
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
                      );
                    },
                  ),
                ),
              ),
              if (selected)
                PositionedDirectional(
                  top: 4,
                  end: 4,
                  child: CircleAvatar(
                    radius: 13,
                    backgroundColor: colors.primary,
                    child: Icon(Icons.check, size: 18, color: colors.onPrimary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
