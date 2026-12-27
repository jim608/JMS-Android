import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/syncing/widgets/download_options.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/size_formatting.dart';

final _usage = FutureProvider.autoDispose.family<int, String?>((ref, folder) {
  ref.watch(downloadSessionProvider);
  ref.watch(syncProvider.select((value) => value.items));
  ref.watch(activeDownloadTasksProvider.select((value) => value.length));
  return ref.watch(syncProvider.notifier).directorySize;
});

class OfflineStorageTile extends ConsumerStatefulWidget {
  const OfflineStorageTile({required this.folder, super.key});
  final String? folder;
  @override
  ConsumerState<OfflineStorageTile> createState() => _OfflineStorageTileState();
}

class _OfflineStorageTileState extends ConsumerState<OfflineStorageTile> {
  bool _busy = false;

  Future<void> _clear() async {
    if (_busy) return;
    final downloads = ref.read(syncProvider.notifier);
    final folder = widget.folder;
    final session = ref.read(downloadSessionProvider);
    final id = ref.read(userProvider)?.id ?? '';
    bool current() =>
        mounted &&
        session.owns(ref, id) &&
        identical(downloads, ref.read(syncProvider.notifier)) &&
        folder != null &&
        folder == widget.folder &&
        folder == downloads.savePath;

    if (!current()) return;
    setState(() => _busy = true);
    try {
      final l = context.localized;
      var includeOthers = false;
      final all = await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (_, update) => AlertDialog(
            scrollable: true,
            title: Text(l.downloadsClearTitle),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(includeOthers ? l.downloadsClearDesc : l.jmsClearMyDownloads),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(l.jmsClearOtherDownloads),
                  value: includeOthers,
                  onChanged: (value) => update(() => includeOthers = value == true),
                ),
              ],
            ),
            actions: [
              TextButton(autofocus: true, onPressed: () => Navigator.pop(dialog), child: Text(l.cancel)),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(dialog).colorScheme.error,
                  foregroundColor: Theme.of(dialog).colorScheme.onError,
                ),
                onPressed: () => Navigator.pop(dialog, includeOthers),
                child: Text(l.clear),
              ),
            ],
          ),
        ),
      );
      if (all == null || !current()) return;
      final ok = await downloads.removeAllSyncedData(allAccounts: all);
      if (!current()) return;
      ref.invalidate(_usage(folder));
      if (!ok && mounted) JmsSnack.show(l.syncRemoveUnableToDeleteItem, context: context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.localized;
    final usage = ref.watch(_usage(widget.folder));
    final text = usage.when(
      skipLoadingOnRefresh: true,
      data: (size) => size.byteFormat ?? '—',
      loading: () => l.loading,
      error: (_, _) => l.somethingWentWrong,
    );
    final clear = _busy || widget.folder == null ? null : _clear;
    final theme = Theme.of(context);
    return MergeSemantics(
      child: SettingsListTile(
        label: Text(l.downloadsSyncedData),
        subLabel: Text('${l.jmsCurrentDownloadAccount} · $text'),
        onTap: clear,
        trailing: Text(
          l.clear,
          style: theme.textTheme.labelLarge?.copyWith(
            color: clear == null ? theme.disabledColor : theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
