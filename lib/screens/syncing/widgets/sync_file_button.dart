import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/screens/syncing/widgets/download_options.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/icon_button_await.dart';

class SyncFileButton extends ConsumerWidget {
  final SyncedItem syncedItem;
  const SyncFileButton({required this.syncedItem, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(downloadSessionProvider);
    bool current() => session.owns(ref, syncedItem.userId);
    final isAudioItem = syncedItem.itemModel is AudioModel;
    final transcodeEnabled = ref.watch(
      clientSettingsProvider.select(
        (value) => isAudioItem ? value.transcodeMusicDownloadModel.enabled : value.transcodeDownloadModel.enabled,
      ),
    );

    return Tooltip(
      message: transcodeEnabled ? context.localized.downloadTranscoded : context.localized.downloadOriginal,
      child: IconButtonAwait(
        onPressed: () async {
          if (current()) await ref.read(syncProvider.notifier).syncSyncedItem(syncedItem);
        },
        onLongPress: () async {
          if (!current()) return;
          final options = await chooseDownloadOptions(context, ref, music: isAudioItem);
          if (options == null || !current()) return;
          await ref
              .read(syncProvider.notifier)
              .syncSyncedItem(syncedItem, transcodeModel: options.video, musicTranscodeModel: options.music);
        },
        icon: Icon(transcodeEnabled ? IconsaxPlusLinear.cloud_change : IconsaxPlusLinear.import_3),
      ),
    );
  }
}
