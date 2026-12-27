import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/util/localization_helper.dart';

class ChapterImagesSection extends ConsumerWidget {
  final LibraryOptions? currentOptions;

  const ChapterImagesSection({required this.currentOptions, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = currentOptions;
    if (options == null) return const SizedBox.shrink();
    final editor = ref.watch(libraryOptionEditorProvider);
    final local = context.localized;
    return librarySection(context, local.chapterImages, [
      editor.toggle(
        local.enableChapterImageExtraction,
        options.enableChapterImageExtraction,
        (current, value) => current.copyWith(enableChapterImageExtraction: value),
      ),
      editor.toggle(
        local.extractChapterImagesDuringLibraryScan,
        options.extractChapterImagesDuringLibraryScan,
        (current, value) => current.copyWith(extractChapterImagesDuringLibraryScan: value),
      ),
    ]);
  }
}
