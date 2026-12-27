import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/sortable_item_list.dart';

class SubtitleDownloadsSection extends ConsumerWidget {
  final LibraryOptions? currentOptions;
  final List<CultureDto> cultures;
  final LibraryOptionsResultDto? availableOptions;

  const SubtitleDownloadsSection({
    required this.currentOptions,
    required this.cultures,
    required this.availableOptions,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = currentOptions;
    if (options == null) return const SizedBox.shrink();
    final editor = ref.watch(libraryOptionEditorProvider);
    final local = context.localized;
    final available = <String>{
      ...?options.subtitleFetcherOrder,
      ...(availableOptions?.subtitleFetchers ?? []).map((e) => e.name).nonNulls,
    }.toList();

    return librarySection(context, local.subtitleDownloads, [
      libraryOptionList(
        context,
        local.downloadLanguages,
        SortableItemList<CultureDto>(
          items: cultures,
          included: cultures
              .where((item) => options.subtitleDownloadLanguages?.contains(item.threeLetterISOLanguageName) == true)
              .toList(),
          itemBuilder: (item) => Text(item.displayName ?? item.name ?? local.unknown),
          maxHeight: 250,
          onIncludeChange: (items) => editor.update(
            (current) => current.copyWith(
              subtitleDownloadLanguages: items.map((e) => e.threeLetterISOLanguageName).nonNulls.toList(),
            ),
          ),
        ),
      ),
      libraryOptionList(
        context,
        local.subtitleDownloaders,
        SortableItemList<String>(
          items: available,
          included: available.where((item) => options.disabledSubtitleFetchers?.contains(item) != true).toList(),
          itemBuilder: (item) => Text(item),
          onIncludeChange: (items) => editor.update(
            (current) => current.copyWith(
              disabledSubtitleFetchers: current.subtitleFetcherOrder?.where((name) => !items.contains(name)).toList(),
            ),
          ),
        ),
      ),
      editor.toggle(
        local.onlyPerfectSubtitleMatch,
        options.requirePerfectSubtitleMatch,
        (current, value) => current.copyWith(requirePerfectSubtitleMatch: value),
        description: local.perfectSubtitleMatchDescription,
      ),
      editor.toggle(
        local.skipSubtitlesIfAudioMatches,
        options.skipSubtitlesIfAudioTrackMatches,
        (current, value) => current.copyWith(skipSubtitlesIfAudioTrackMatches: value),
      ),
      editor.toggle(
        local.skipSubtitlesIfEmbedded,
        options.skipSubtitlesIfEmbeddedSubtitlesPresent,
        (current, value) => current.copyWith(skipSubtitlesIfEmbeddedSubtitlesPresent: value),
      ),
      editor.toggle(
        local.saveSubtitlesNextToMedia,
        options.saveSubtitlesWithMedia,
        (current, value) => current.copyWith(saveSubtitlesWithMedia: value),
      ),
    ]);
  }
}
