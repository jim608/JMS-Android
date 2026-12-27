import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/util/localization_helper.dart';

class TrickplaySection extends ConsumerWidget {
  final LibraryOptions? currentOptions;

  const TrickplaySection({required this.currentOptions, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = currentOptions;
    if (options == null) return const SizedBox.shrink();
    final editor = ref.watch(libraryOptionEditorProvider);
    final local = context.localized;
    return librarySection(context, local.trickplay, [
      editor.toggle(
        local.enableTrickplayImageExtraction,
        options.enableTrickplayImageExtraction,
        (current, value) => current.copyWith(enableTrickplayImageExtraction: value),
      ),
      editor.toggle(
        local.extractTrickplayImagesDuringLibraryScan,
        options.extractTrickplayImagesDuringLibraryScan,
        (current, value) => current.copyWith(extractTrickplayImagesDuringLibraryScan: value),
      ),
      editor.toggle(
        local.saveTrickplayImagesNextToMedia,
        options.saveTrickplayWithMedia,
        (current, value) => current.copyWith(saveTrickplayWithMedia: value),
      ),
    ]);
  }
}
