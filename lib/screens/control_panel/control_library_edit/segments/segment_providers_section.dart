import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/sortable_item_list.dart';

class SegmentProvidersSection extends ConsumerWidget {
  final LibraryOptions? currentOptions;
  final LibraryOptionsResultDto? availableOptions;

  const SegmentProvidersSection({required this.currentOptions, required this.availableOptions, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = currentOptions;
    if (options == null) return const SizedBox.shrink();
    final editor = ref.watch(libraryOptionEditorProvider);
    final local = context.localized;
    final available = <String>{
      ...?options.mediaSegmentProviderOrder,
      ...(availableOptions?.mediaSegmentProviders ?? []).map((e) => e.name).nonNulls,
    }.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        libraryOptionList(
          context,
          local.mediaSegmentProviders,
          SortableItemList<String>(
            items: available,
            included: available.where((item) => options.disabledMediaSegmentProviders?.contains(item) != true).toList(),
            itemBuilder: (item) => Text(item),
            onIncludeChange: (items) => editor.update(
              (current) => current.copyWith(
                disabledMediaSegmentProviders: available.where((name) => !items.contains(name)).toList(),
              ),
            ),
            onReorder: (items) => editor.update((current) => current.copyWith(mediaSegmentProviderOrder: items)),
          ),
          description: local.enableAndRankMediaSegmentProviders,
        ),
      ],
    );
  }
}
