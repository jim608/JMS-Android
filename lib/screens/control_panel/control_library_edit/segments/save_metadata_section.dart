import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/sortable_item_list.dart';

class SaveMetadataSection extends ConsumerWidget {
  final LibraryOptions? currentOptions;

  final List<String> names;

  const SaveMetadataSection({required this.currentOptions, required this.names, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final editor = ref.watch(libraryOptionEditorProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        libraryOptionList(
          context,
          context.localized.saveMetadata,
          SortableItemList<String>(
            items: names,
            included: currentOptions?.metadataSavers ?? const [],
            itemBuilder: (item) => Text(item),
            onIncludeChange: (items) => editor.update((current) => current.copyWith(metadataSavers: items)),
          ),
        ),
      ],
    );
  }
}
