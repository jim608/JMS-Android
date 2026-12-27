import 'package:material_ui/material_ui.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/screens/settings/widgets/settings_list_group.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/sortable_item_list.dart';

class FetchersSection extends ConsumerWidget {
  final LibraryOptions? currentOptions;

  const FetchersSection({required this.currentOptions, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = currentOptions;
    if (options == null) return const SizedBox.shrink();
    final editor = ref.watch(libraryOptionEditorProvider);
    final local = context.localized;
    final types = options.typeOptions ?? const <TypeOptions>[];
    final metadata = types.where((item) => item.metadataFetcherOrder?.isNotEmpty == true).toList();
    final images = types.where((item) => item.imageFetcherOrder?.isNotEmpty == true).toList();

    Widget sources(int index, TypeOptions row, {required bool image}) {
      final type = row.type ?? '';
      void change(TypeOptions Function(TypeOptions) apply) => editor.update(
        (current) => current.copyWith(
          typeOptions: current.typeOptions?.map((item) => item.type == row.type ? apply(item) : item).toList(),
        ),
      );

      return libraryOptionList(
        context,
        image ? local.imageFetchers(type) : local.metadataFetchers(type),
        SortableItemList<String>(
          items: (image ? row.imageFetcherOrder : row.metadataFetcherOrder) ?? [],
          included: image ? row.imageFetchers : row.metadataFetchers,
          itemBuilder: (item) => Text(item),
          onIncludeChange: (items) =>
              change((item) => image ? item.copyWith(imageFetchers: items) : item.copyWith(metadataFetchers: items)),
          onReorder: (items) => change(
            (item) => image ? item.copyWith(imageFetcherOrder: items) : item.copyWith(metadataFetcherOrder: items),
          ),
        ),
        first: index == 0,
        last: !image && index == metadata.length - 1,
        description: image ? local.enableAndRankImagesFetchers : local.enableAndRankMetadataFetchers,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...metadata.mapIndexed((index, row) => sources(index, row, image: false)),
        const SizedBox(height: 16),
        ...images.mapIndexed((index, row) => sources(index, row, image: true)),
        if (images.isNotEmpty)
          SettingsListChild(
            isFirst: false,
            isLast: true,
            child: editor.toggle(
              local.saveArtWorkNextToMedia,
              options.saveLocalMetadata,
              (current, value) => current.copyWith(saveLocalMetadata: value),
              description: local.saveArtWorkNextToMediaDesc,
            ),
          ),
      ],
    );
  }
}
