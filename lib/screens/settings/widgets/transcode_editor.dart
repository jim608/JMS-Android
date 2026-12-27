import 'package:material_ui/material_ui.dart';

import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/util/bitrate_helper.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/item_actions.dart';

Future<void> showTranscodeEditor(BuildContext context, Widget editor) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(insetPadding: const EdgeInsets.all(12), clipBehavior: Clip.antiAlias, child: editor),
);

abstract class TranscodeEditor<T> extends StatefulWidget {
  const TranscodeEditor({required this.current, required this.onChanged, this.onClosed, super.key});
  final T current;
  final ValueChanged<T> onChanged;
  final VoidCallback? onClosed;

  List<Widget> fields(BuildContext context, T draft, ValueChanged<T> change);

  Widget bitRate(BuildContext context, Bitrate current, ValueChanged<Bitrate> change) => choice(
    context.localized.bitrateLabel,
    current,
    Bitrate.values.where((rate) => rate != Bitrate.auto),
    (rate) => rate.label(context),
    change,
  );

  Widget choice<E>(String label, E current, Iterable<E> options, String Function(E) name, ValueChanged<E> change) {
    final items = [
      for (final option in options)
        ItemActionButton(label: Text(name(option)), selected: option == current, action: () => change(option)),
    ];
    return SettingsListTileEnum(label: Text(label), current: name(current), itemBuilder: (_) => items);
  }

  @override
  State<TranscodeEditor<T>> createState() => _TranscodeEditorState<T>();
}

class _TranscodeEditorState<T> extends State<TranscodeEditor<T>> {
  late T draft = widget.current;
  bool closed = false;

  void finish(bool save) {
    if (closed || !mounted || ModalRoute.isCurrentOf(context) == false) return;
    closed = true;
    if (save) {
      widget.onChanged(draft);
    } else {
      widget.onClosed?.call();
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final local = context.localized;
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(header: true, child: Text(local.transcodeInfoTitle, style: theme.textTheme.titleLarge)),
                  const Divider(),
                  ...widget.fields(context, draft, (value) => setState(() => draft = value)),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(onPressed: () => finish(false), child: Text(local.cancel)),
                FilledButton(onPressed: () => finish(true), child: Text(local.set)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
