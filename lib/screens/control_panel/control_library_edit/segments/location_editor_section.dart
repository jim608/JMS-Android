import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/screens/control_panel/control_library_edit/control_library_location.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';

class LocationEditorSection extends ConsumerWidget {
  final VirtualFolderInfo selectedFolder;

  const LocationEditorSection({required this.selectedFolder, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final editor = ref.watch(libraryOptionEditorProvider);

    return librarySection(context, selectedFolder.name ?? '', [
      ControlLibraryLocationEditor(
        library: selectedFolder,
        onAdd: (path) => editor.changeLocation(path, add: true),
        onRemove: (path) => editor.changeLocation(path, add: false),
      ),
    ]);
  }
}
