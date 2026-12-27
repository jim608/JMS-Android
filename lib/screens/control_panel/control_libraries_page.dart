import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/collection_types.dart';
import 'package:jms/providers/control_panel/control_libraries_provider.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/basic_options_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/chapter_images_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/fetchers_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/location_editor_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/metadata_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/new_library_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/save_metadata_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/segment_providers_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/subtitle_downloads_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/trickplay_section.dart';
import 'package:jms/screens/library/library_screen.dart';
import 'package:jms/screens/metadata/edit_item.dart';
import 'package:jms/screens/settings/settings_scaffold.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/filled_button_await.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/pull_to_refresh.dart';

@RoutePage()
class ControlLibrariesPage extends ConsumerWidget {
  const ControlLibrariesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final libraries = ref.watch(controlLibrariesProvider);
    final provider = ref.read(controlLibrariesProvider.notifier);
    final selectedFolder = libraries.activeFolder;
    final editor = ref.watch(libraryOptionEditorProvider);

    final collectionType = libraries.currentCollectionType;

    final currentOptions = selectedFolder?.libraryOptions;
    final availableOptions = libraries.availableOptions;

    final isNewFolder = libraries.newVirtualFolder != null;

    return ClipRect(
      clipBehavior: Clip.hardEdge,
      child: PullToRefresh(
        onRefresh: () => provider.fetchInfo(),
        child: (context) => SettingsScaffold(
          bottomActions: [
            if (selectedFolder == null)
              FilledButtonAwait(
                onPressed: () {
                  provider.createNewLibrary();
                },
                child: Row(
                  spacing: 8,
                  children: [
                    const Icon(IconsaxPlusLinear.add),
                    Text(context.localized.create),
                  ],
                ),
              )
            else ...[
              FilledButtonAwait.tonal(
                onPressed: () => provider.fetchInfo(clearSelected: true),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(context.localized.cancel),
                  ],
                ),
              ),
              FilledButtonAwait(
                onPressed: libraries.isSaveAble
                    ? () async {
                        final result = await editor.save(context);
                        if (!context.mounted || result == LibrarySaveResult.stale) return;
                        final message = switch (result) {
                          LibrarySaveResult.saved => context.localized.saved,
                          LibrarySaveResult.unverified => context.localized.jmsLibraryPaths('unverified'),
                          _ => context.localized.somethingWentWrong,
                        };
                        JmsSnack.show(message, context: context);
                      }
                    : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(IconsaxPlusLinear.book_saved),
                    const SizedBox(width: 8),
                    Text(context.localized.save),
                  ],
                ),
              ),
            ],
          ],
          label: context.localized.library(2),
          items: [
            LibraryRow(
              views: libraries.availableLibraries,
              selectedView: libraries.selectedLibrary,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              onSelected: (view) async {
                final selected = await provider.selectLibrary(view);
                if (context.mounted && selected == false) {
                  JmsSnack.show(context.localized.somethingWentWrong,context:context);
                }
              },
              enableImageCache: false,
              onLongPress: (view) {},
              viewActions: (view) => [
                ItemActionButton(
                  label: Text(context.localized.editMetadata),
                  icon: const Icon(IconsaxPlusLinear.gallery_edit),
                  action: () async {
                    if (!provider.ownsView(view)) return;
                    await showEditItemPopup(
                      context,
                      view.id,
                      options: {MetaEditOptions.primary},
                    );
                  },
                ),
                ItemActionButton(
                  label: Text(context.localized.jmsLibraryPaths('deleteTitle')),
                  icon: const Icon(Icons.info_outline_rounded),
                  action: () async {
                    if (!provider.ownsView(view)) return;
                    await showDialog<void>(
                      context:context,
                      builder:(context)=>AlertDialog(
                        scrollable:true,
                        title:Text(context.localized.jmsLibraryPaths('deleteTitle')),
                        content:Text(context.localized.jmsLibraryPaths('deleteHelp')),
                        actions:[TextButton(
                          autofocus:true,
                          onPressed:()=>Navigator.of(context).pop(),
                          child:Text(MaterialLocalizations.of(context).closeButtonLabel),
                        )],
                      ),
                    );
                  },
                ),
              ],
            ),
            if (selectedFolder == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: Text(context.localized.noLibrarySelected),
                ),
              )
            else
              ...[
                if (isNewFolder)
                  NewLibrarySection(
                    selectedFolder: selectedFolder,
                  ),
                LocationEditorSection(selectedFolder: selectedFolder),
                if (collectionType != null) ...[
                  BasicOptionsSection(
                    selectedFolder: selectedFolder,
                    currentOptions: currentOptions,
                  ),
                  MetadataSection(
                    currentOptions: currentOptions,
                    cultures: libraries.cultures,
                    countries: libraries.countries,
                  ),
                  if (currentOptions?.localMetadataReaderOrder?.isEmpty == false)
                    SaveMetadataSection(currentOptions: currentOptions),
                  FetchersSection(currentOptions: currentOptions),
                  if (collectionType.videos == true) ...[
                    SegmentProvidersSection(
                      currentOptions: currentOptions,
                      availableOptions: availableOptions,
                    ),
                    TrickplaySection(currentOptions: currentOptions),
                    ChapterImagesSection(currentOptions: currentOptions),
                  ],
                  if (collectionType.hasSubtitles == true)
                    SubtitleDownloadsSection(
                      currentOptions: currentOptions,
                      cultures: libraries.cultures,
                      availableOptions: availableOptions,
                    ),
                ],
              ].addInBetween(const SizedBox(height: 16)),
          ],
        ),
      ),
    );
  }
}
