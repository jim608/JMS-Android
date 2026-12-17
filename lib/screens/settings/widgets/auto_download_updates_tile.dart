import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/providers/update_provider.dart';
import 'package:jms/util/localization_helper.dart';

class AutoDownloadUpdatesTile extends ConsumerWidget {
  const AutoDownloadUpdatesTile({super.key, required this.automatic});

  final bool automatic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(autoDownloadUpdatesProvider);
    final labels = context.localized;
    return SwitchListTile(
      key: const ValueKey('update-auto-download'),
      title: Text(labels.jmsAutoDownloadUpdates),
      subtitle: Text(labels.jmsAutoDownloadUpdatesHint),
      value: automatic && enabled,
      onChanged: automatic
          ? ref.read(autoDownloadUpdatesProvider.notifier).setEnabled
          : null,
    );
  }
}
