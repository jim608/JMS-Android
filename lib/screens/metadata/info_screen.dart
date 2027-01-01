import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/information_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/items/information_provider.dart';
import 'package:jms/screens/shared/adaptive_dialog.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/util/clipboard_helper.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/clickable_text.dart';

Future<void> showInfoScreen(BuildContext context, ItemBaseModel item) async {
  return showDialogAdaptive(
    context: context,
    builder: (context) => ItemInfoScreen(
      item: item,
    ),
  );
}

class ItemInfoScreen extends ConsumerStatefulWidget {
  final ItemBaseModel item;
  const ItemInfoScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => ItemInfoScreenState();
}

class ItemInfoScreenState extends ConsumerState<ItemInfoScreen> {
  StateNotifierProvider<InformationNotifier, InformationProviderModel> get provider =>
      informationProvider(widget.item.id);

  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    try {
      final response = await ref.read(provider.notifier).getItemInformation(widget.item);
      if (mounted && !response.isSuccessful) JmsSnack.show(context.localized.somethingWentWrong, context: context);
    } catch (_) {
      if (mounted) JmsSnack.show(context.localized.somethingWentWrong, context: context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(provider);
    final videoStreams = (info.model?.videoStreams.map((map) => streamModel("Video", map)) ?? []).toList();
    final audioStreams = (info.model?.audioStreams.map((map) => streamModel("Audio", map)) ?? []).toList();
    final subStreams = (info.model?.subStreams.map((map) => streamModel("Subtitle", map)) ?? []).toList();
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Focus(
        autofocus: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.max,
                  spacing: 12,
                  children: [
                    Expanded(
                      child: Tooltip(
                        message: widget.item.name,
                        excludeFromSemantics: true,
                        child: Text(
                          widget.item.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                    ),
                    IconButton(
                        onPressed: info.model == null ? null : () => context.copyToClipboard(info.model.toString()),
                        icon: const Icon(Icons.copy_all_rounded)),
                    IconButton(
                      onPressed: info.loading ? null : _refresh,
                      tooltip: context.localized.refresh,
                      icon: const Icon(IconsaxPlusLinear.refresh),
                    ),
                  ],
                ),
                const Opacity(opacity: 0.3, child: Divider()),
              ],
            ),
            const SizedBox(height: 6),
            Flexible(
              fit: FlexFit.loose,
              child: ListView(
                shrinkWrap: true,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      if (info.model != null) ...{
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: double.infinity, child: streamModel("Info", info.model!.baseInformation)),
                            if ([...videoStreams, ...audioStreams, ...subStreams].isNotEmpty) ...{
                              const Divider(),
                              Wrap(
                                alignment: WrapAlignment.start,
                                runAlignment: WrapAlignment.start,
                                crossAxisAlignment: WrapCrossAlignment.start,
                                runSpacing: 16,
                                spacing: 16,
                                children: [
                                  ...videoStreams,
                                  ...audioStreams,
                                  ...subStreams,
                                ],
                              ),
                            },
                          ],
                        ),
                      },
                      if (info.loading)
                        Center(
                          child: MediaQuery.disableAnimationsOf(context)
                              ? const Icon(Icons.hourglass_empty)
                              : const CircularProgressIndicator(strokeCap: StrokeCap.round),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.localized.close))
              ],
            )
          ],
        ),
      ),
    );
  }

  Widget tileRow(String title, String value) {
    final label = ClickableText(
      text: title,
      onTap: () => context.copyToClipboard(value),
      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
      overflow: TextOverflow.visible,
    );
    final data = SelectableText(value, style: Theme.of(context).textTheme.titleMedium);
    if (MediaQuery.sizeOf(context).width < 480 || MediaQuery.textScalerOf(context).scale(16) > 22) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label, data]),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        Flexible(child: label),
        Text(
          ":  ",
          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        Flexible(flex: 3, child: data),
      ],
    );
  }

  Card streamModel(String title, Map<String, dynamic> map) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: ClickableText(
                    text: title,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                    onPressed: () => context.copyToClipboard(InformationModel.mapToString(map)),
                    icon: const Icon(Icons.copy_all_rounded))
              ],
            ),
            const SizedBox(height: 6),
            ...map.entries
                .where((element) => element.value != null)
                .map((mapEntry) => tileRow(mapEntry.key, mapEntry.value.toString()))
          ],
        ),
      ),
    );
  }
}
