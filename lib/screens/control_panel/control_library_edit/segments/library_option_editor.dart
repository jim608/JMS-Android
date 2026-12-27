import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/control_panel/control_libraries_provider.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/screens/settings/widgets/settings_label_divider.dart';
import 'package:jms/screens/settings/widgets/settings_list_group.dart';

Object _target(ControlLibrariesModel state) => (
  state.selectedLibrary?.serverId,
  state.selectedLibrary?.id,
  state.newVirtualFolder != null,
  state.currentCollectionType,
);

// Different controls can fire before the page rebuilds. Apply each change to
// the latest draft, and discard callbacks that belong to a previous selection.
final libraryOptionEditorProvider = Provider.autoDispose((ref) {
  final editor = LibraryOptionEditor._(ref, ref.watch(controlLibrariesProvider.notifier));
  // Retire immediately, even if the user returns to this folder before
  // Riverpod has had a chance to rebuild the editor.
  ref.listen(controlLibrariesProvider.select(_target), (_, _) {
    editor._retired = true;
    ref.invalidateSelf();
  });
  return editor;
});

class LibraryOptionEditor {
  LibraryOptionEditor._(this._ref, this._controller);

  final Ref _ref;
  final ControlLibraries _controller;
  bool _retired = false;

  ControlLibrariesModel? get _draft => _retired || !_ref.mounted ? null : _ref.read(controlLibrariesProvider);

  void update(LibraryOptions Function(LibraryOptions) edit) {
    final options = _draft?.activeFolder?.libraryOptions;
    if (options != null) _controller.updateSelectedLibraryOptions(edit(options));
  }

  void rename(String name) {
    final folder = _draft?.newVirtualFolder;
    if (folder != null) _controller.updateNewFolder(folder.copyWith(name: name));
  }

  void changeType(CollectionTypeOptions type) {
    if (_draft?.newVirtualFolder != null) _controller.updateNewLibraryType(type);
  }

  void changeLocation(String path, {required bool add}) {
    final folder = _draft?.activeFolder;
    if (folder == null || path.isEmpty) return;
    final paths = folder.locations ?? const <String>[];
    if (paths.contains(path) == add) return;
    _controller.updateLibraryLocations(folder.itemId, add ? [...paths, path] : paths.where((p) => p != path).toList());
  }

  Future<LibrarySaveResult> save(BuildContext context) async {
    final folder = _draft?.activeFolder;
    if (folder == null) return LibrarySaveResult.stale;
    final changes = _controller.pathChanges;
    if (changes != null) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => Consumer(
          builder: (context, ref, _) {
            final selected = ref.watch(controlLibrariesProvider).activeFolder;
            if (!identical(selected, folder) || _retired) {
              final route = ModalRoute.of(context);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (route != null && route.isActive) route.navigator?.removeRoute(route);
              });
              return const SizedBox.shrink();
            }
            final local = context.localized;
            return AlertDialog(
              scrollable: true,
              title: Text(local.jmsLibraryPaths('review')),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Text(folder.name ?? '', style: Theme.of(context).textTheme.titleMedium),
                  for (final (label, paths) in [('add', changes.added), ('remove', changes.removed)])
                    if (paths.isNotEmpty) ...[
                      Text(local.jmsLibraryPaths(label), style: Theme.of(context).textTheme.labelLarge),
                      for (final path in paths) Text(path),
                    ],
                  if (changes.removed.isNotEmpty) Text(local.jmsLibraryPaths('warning')),
                ],
              ),
              actions: [
                TextButton(
                  autofocus: true,
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(local.cancel),
                ),
                FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(local.save)),
              ],
            );
          },
        ),
      );
      if (accepted != true || !context.mounted || !identical(_draft?.activeFolder, folder)) {
        return LibrarySaveResult.stale;
      }
    }
    return _controller.commitLibraryOptions(folder.itemId, folder.libraryOptions, confirmed: changes?.draft);
  }

  Widget toggle(
    String label,
    bool? enabled,
    LibraryOptions Function(LibraryOptions, bool?) edit, {
    String? description,
  }) => SettingsListTileCheckbox(
    label: Text(label),
    subLabel: description == null ? null : Text(description),
    value: enabled ?? false,
    onChanged: (value) => update((current) => edit(current, value)),
  );
}

Widget librarySection(BuildContext context, String title, List<Widget> items) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: settingsListGroup(context, SettingsLabelDivider(label: title), items),
);

Widget libraryOptionList(
  BuildContext context,
  String title,
  Widget list, {
  bool first = true,
  bool last = true,
  String? description,
}) => SettingsListChild(
  isFirst: first,
  isLast: last,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SettingsLabelDivider(label: title),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: list),
      if (description != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(
            description,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant.withAlpha(175)),
          ),
        ),
    ],
  ),
);
