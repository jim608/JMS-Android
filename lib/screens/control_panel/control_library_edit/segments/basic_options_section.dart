import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/collection_types.dart';
import 'package:jms/providers/control_panel/control_libraries_provider.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/util/localization_helper.dart';

class BasicOptionsSection extends ConsumerWidget {
  final VirtualFolderInfo selectedFolder;
  final LibraryOptions? currentOptions;

  const BasicOptionsSection({required this.selectedFolder, required this.currentOptions, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = currentOptions;
    if (options == null) return const SizedBox.shrink();
    final editor = ref.watch(libraryOptionEditorProvider);
    final local = context.localized;
    final type = ref.watch(controlLibrariesProvider.select((state) => state.currentCollectionType));
    return librarySection(context, local.library(1), [
      editor.toggle(local.enabled, options.enabled, (current, value) => current.copyWith(enabled: value)),
      editor.toggle(
        local.enabledRealtimeMonitoring,
        options.enableRealtimeMonitor,
        (current, value) => current.copyWith(enableRealtimeMonitor: value),
      ),
      if (type.photos == true)
        editor.toggle(
          local.enabledPhotos,
          options.enablePhotos,
          (current, value) => current.copyWith(enablePhotos: value),
        ),
      if (type.audio == true)
        editor.toggle(
          local.enabledLUFSScan,
          options.enableLUFSScan,
          (current, value) => current.copyWith(enableLUFSScan: value),
        ),
      if (type.videos == true) ...[
        editor.toggle(
          local.automaticallyAddToCollection,
          options.automaticallyAddToCollection,
          (current, value) => current.copyWith(automaticallyAddToCollection: value),
        ),
        editor.toggle(
          local.enabledEmbeddedTitles,
          options.enableEmbeddedTitles,
          (current, value) => current.copyWith(enableEmbeddedTitles: value),
        ),
        if (type.supportsExtras == true)
          editor.toggle(
            local.enabledEmbeddedExtrasTitles,
            options.enableEmbeddedExtrasTitles,
            (current, value) => current.copyWith(enableEmbeddedExtrasTitles: value),
          ),
      ],
    ]);
  }
}
