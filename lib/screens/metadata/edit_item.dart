import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/edit_item_provider.dart';
import 'package:jms/screens/metadata/edit_screens/edit_fields.dart';
import 'package:jms/screens/metadata/edit_screens/edit_image_content.dart';
import 'package:jms/screens/shared/adaptive_dialog.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/refresh_state.dart';

enum MetaEditOptions {
  general,
  primary,
  logo,
  backdrops,
  advanced;

  const MetaEditOptions();

  String label(BuildContext context) => switch (this) {
    MetaEditOptions.general => context.localized.general,
    MetaEditOptions.primary => context.localized.primary,
    MetaEditOptions.logo => context.localized.logo(1),
    MetaEditOptions.backdrops => context.localized.backdrop(1),
    MetaEditOptions.advanced => context.localized.advanced,
  };
}

Future<ItemBaseModel?> showEditItemPopup(
  BuildContext context,
  String itemId, {
  Set<MetaEditOptions> options = const {
    MetaEditOptions.general,
    MetaEditOptions.primary,
    MetaEditOptions.logo,
    MetaEditOptions.backdrops,
    MetaEditOptions.advanced,
  },
}) async {
  ItemBaseModel? updatedItem;
  var shouldRefresh = false;
  await showDialogAdaptive(
    context: context,
    builder: (context) {
      return EditDialogSwitcher(
        id: itemId,
        itemUpdated: (newItem) => updatedItem = newItem,
        refreshOnClose: (refresh) => shouldRefresh = refresh,
        options: options,
      );
    },
  );
  if (shouldRefresh && context.mounted) {
    context.refreshData();
  }
  return updatedItem;
}

class EditDialogSwitcher extends ConsumerStatefulWidget {
  final String id;
  final Function(ItemBaseModel? newItem) itemUpdated;
  final Function(bool refresh) refreshOnClose;
  final Set<MetaEditOptions> options;

  const EditDialogSwitcher({
    required this.id,
    required this.itemUpdated,
    required this.refreshOnClose,
    required this.options,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _EditDialogSwitcherState();
}

class _EditDialogSwitcherState extends ConsumerState<EditDialogSwitcher> {
  MetaEditOptions? _selected;
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) ref.read(editItemProvider.notifier).fetchInformation(widget.id);
    });
  }

  Future<void> _leave({bool refresh = false}) async {
    final draft = ref.read(editItemProvider);
    if (draft.saving || _confirming) return;
    if (draft.hasChanges) {
      _confirming = true;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.localized.editorDiscard),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.localized.cancel)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(context.localized.clearChanges)),
          ],
        ),
      );
      _confirming = false;
      if (!mounted || discard != true || !identical(draft.item, ref.read(editItemProvider).item)) return;
    }
    if (refresh) {
      await ref.read(editItemProvider.notifier).fetchInformation(widget.id);
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _save() async {
    final editor = ref.read(editItemProvider.notifier);
    final session = editor.session;
    final result = await editor.saveInformation(widget.options);
    if (!mounted || result == null || editor.session != session) return;
    final l = context.localized;
    if (!result.isSuccess) {
      JmsSnack.show(ref.read(editItemProvider).changedOnServer ? l.editorRetry : l.editorDraft, context: context);
      return;
    }
    final item = result.data!;
    widget.itemUpdated(item);
    if (!ref.read(editItemProvider).changedOnServer) widget.refreshOnClose(true);
    JmsSnack.show(l.metaDataSavedFor(item.detailedName(l) ?? item.name), context: context);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.localized;
    final (item, saving, failed, dirty, invalid) = ref.watch(
      editItemProvider.select((s) => (s.item, s.saving, s.loadFailed, s.hasChanges, s.invalidNumbers.isNotEmpty)),
    );
    ref.listen(editItemProvider.select((s) => s.changedOnServer), (_, changed) {
      if (changed) widget.refreshOnClose(true);
    });
    final choices = MetaEditOptions.values.where(widget.options.contains).toList();
    final tab = choices.contains(_selected) ? _selected : choices.firstOrNull;
    final title = item?.detailedName(l) ?? item?.name ?? '';
    final canSave = !saving && !invalid && item?.id == widget.id && tab != null;
    final body = failed || tab == null
        ? Center(
            child: TextButton.icon(
              onPressed: () => _leave(refresh: true),
              icon: const Icon(Icons.refresh),
              label: Text(l.retry),
            ),
          )
        : item?.id != widget.id
        ? const Center(child: CircularProgressIndicator.adaptive())
        : switch (tab) {
            MetaEditOptions.general ||
            MetaEditOptions.advanced => EditFields(advanced: tab == MetaEditOptions.advanced),
            MetaEditOptions.primary => const EditImageContent(type: ImageType.primary),
            MetaEditOptions.logo => const EditImageContent(type: ImageType.logo),
            MetaEditOptions.backdrops => const EditImageContent(type: ImageType.backdrop),
          };
    const progress = SizedBox.square(dimension: 20, child: CircularProgressIndicator.adaptive(strokeWidth: 2));
    return PopScope(
      canPop: !dirty && !saving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
          final compact = box.maxHeight < 400 * scale || box.maxWidth < 236 * scale;
          final tiny = box.maxHeight < 220;
          return Column(
            children: [
              Row(
                children: [
                  if (compact)
                    IconButton(
                      tooltip: l.close,
                      onPressed: saving ? null : () => _leave(),
                      icon: const Icon(Icons.close),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      overflow: TextOverflow.ellipsis,
                      maxLines: compact ? 1 : 2,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: l.refresh,
                    autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                    onPressed: saving ? null : () => _leave(refresh: true),
                    icon: const Icon(IconsaxPlusLinear.refresh),
                  ),
                  if (tiny && choices.length > 1)
                    PopupMenuButton<MetaEditOptions>(
                      initialValue: tab,
                      enabled: !saving,
                      onSelected: (option) => setState(() => _selected = option),
                      itemBuilder: (context) => [
                        for (final option in choices) PopupMenuItem(value: option, child: Text(option.label(context))),
                      ],
                    ),
                  if (compact)
                    IconButton.filled(
                      tooltip: l.save,
                      onPressed: canSave ? _save : null,
                      icon: saving ? progress : const Icon(Icons.check),
                    ),
                  const SizedBox(width: 8),
                ],
              ),
              if (choices.length > 1 && !tiny)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    spacing: 6,
                    children: [
                      for (final option in choices)
                        ChoiceChip(
                          label: Text(option.label(context)),
                          selected: option == tab,
                          showCheckmark: false,
                          onSelected: saving ? null : (_) => setState(() => _selected = option),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: ExcludeFocus(
                  excluding: saving,
                  child: AbsorbPointer(
                    absorbing: saving,
                    child: KeyedSubtree(
                      key: ValueKey((item?.id, tab, ref.read(editItemProvider.notifier).session)),
                      child: body,
                    ),
                  ),
                ),
              ),
              if (!compact)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                      spacing: 12,
                      children: [
                        TextButton(onPressed: saving ? null : () => _leave(), child: Text(l.close)),
                        FilledButton(onPressed: canSave ? _save : null, child: saving ? progress : Text(l.save)),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
