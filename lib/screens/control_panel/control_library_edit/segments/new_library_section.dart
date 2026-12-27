import 'package:material_ui/material_ui.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/control_panel/control_libraries_provider.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/widgets/settings_label_divider.dart';
import 'package:jms/screens/settings/widgets/settings_list_group.dart';
import 'package:jms/screens/shared/outlined_text_field.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/string_extensions.dart';
import 'package:jms/widgets/shared/enum_selection.dart';
import 'package:jms/widgets/shared/item_actions.dart';

class NewLibrarySection extends ConsumerStatefulWidget {
  final VirtualFolderInfo selectedFolder;
  const NewLibrarySection({required this.selectedFolder, super.key});

  @override
  ConsumerState<NewLibrarySection> createState() => _NewLibrarySectionState();
}

class _NewLibrarySectionState extends ConsumerState<NewLibrarySection> {
  late final _name = TextEditingController(text: widget.selectedFolder.name);

  @override
  void didUpdateWidget(covariant NewLibrarySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.selectedFolder.name ?? '';
    if (_name.text != next) _name.text = next;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selectedFolder = widget.selectedFolder;
    final load = ref.watch(controlLibrariesProvider.select((s) => s.typeLoad));
    final editor = ref.watch(libraryOptionEditorProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...settingsListGroup(context, SettingsLabelDivider(label: context.localized.newLibrary), [
          SettingsListTile(
            label: Text(context.localized.name),
            trailing: OutlinedTextField(
              placeHolder: context.localized.name,
              controller: _name,
              onChanged: editor.rename,
              onSubmitted: editor.rename,
            ),
          ),
          SettingsListTile(
            label: Text(context.localized.contentType),
            subLabel: switch (load) {
              LibraryTypeLoad.ready => null,
              LibraryTypeLoad.loading => Text(context.localized.loading),
              LibraryTypeLoad.failed => Text(context.localized.jmsLibraryPaths('typeFailed')),
            },
            trailing: EnumBox(
              current: selectedFolder.collectionType?.name.toUpperCaseSplit() ?? context.localized.none,
              itemBuilder: (context) => CollectionTypeOptions.values
                  .whereNot((value) => value == CollectionTypeOptions.swaggerGeneratedUnknown)
                  .map(
                    (type) => ItemActionButton(
                      label: Text((type.value ?? "").toUpperCaseSplit()),
                      action: () {
                        editor.changeType(type);
                      },
                    ),
                  )
                  .toList(),
            ),
          ),
        ]),
      ],
    );
  }
}
