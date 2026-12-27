import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync/background_download_provider.dart';
import 'package:jms/providers/sync/smart_download_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/widgets/settings_label_divider.dart';
import 'package:jms/screens/settings/widgets/settings_list_group.dart';
import 'package:jms/screens/settings/widgets/transcode_music_settings_popup.dart';
import 'package:jms/screens/settings/widgets/transcode_settings_popup.dart';
import 'package:jms/screens/shared/default_alert_dialog.dart';
import 'package:jms/screens/shared/input_fields.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/size_formatting.dart';

List<Widget> buildClientSettingsDownload(BuildContext context, WidgetRef ref, Function setState) {
  final clientSettings = ref.watch(clientSettingsProvider);
  final currentFolder = ref.watch(syncProvider.notifier).savePath;
  final canSync = ref.watch(userProvider.select((value) => value?.canDownload ?? false));
  final smart = ref.watch(smartDownloadProvider);
  final options = ref.read(smartDownloadProvider.notifier);
  final zh = Localizations.localeOf(context).languageCode == 'zh';

  return [
    if (canSync && !kIsWeb) ...[
      ...settingsListGroup(
        context,
        SettingsLabelDivider(label: context.localized.downloadsTitle),
        [
          SettingsListTile(
            label: Text(zh ? '智慧離線下載' : 'Smart downloads'),
            subLabel: Text(zh
                ? '看完一集就下載下一集，沿用下載與網路設定。離線時等連線後再下載。無痕模式會暫停。'
                : 'Download the next episode after watching. Uses your download and network settings, waits for a connection and pauses in private mode.'),
            onTap: currentFolder == null ? null : () => options.configure(enabled: !smart.enabled),
            trailing: Switch(
              value: smart.enabled,
              onChanged: currentFolder == null ? null : (value) => options.configure(enabled: value),
            ),
          ),
          if (smart.enabled) ...[
            SettingsListTile(
              label: Text(zh ? '預先下載集數' : 'Episodes ahead'),
              subLabel: Text(zh ? '重看時依本輪進度預載，單季重看會停在季末。'
                  : 'Follow your rewatch progress and stop at the end of a selected season.'),
              trailing: DropdownButton<int>(
                value: smart.ahead,
                items: [for (final count in [1, 2, 3]) DropdownMenuItem(value: count, child: Text('$count'))],
                onChanged: (value) => options.configure(ahead: value),
              ),
            ),
            SettingsListTile(
              label: Text(zh ? '離線空間上限' : 'Offline storage limit'),
              subLabel: Text(zh ? '若總量會超限或影片大小未知，暫停智慧下載。手動下載不受限制。'
                  : 'Pause smart downloads if the total would exceed this limit or size is unknown. Manual downloads are unrestricted.'),
              trailing: DropdownButton<int>(
                value: smart.capGiB,
                items: [for (final cap in smartStorageCaps)
                  DropdownMenuItem(value: cap, child: Text(cap == 0 ? (zh ? '不限' : 'Unlimited') : '$cap GiB'))],
                onChanged: (value) => options.configure(capGiB: value),
              ),
            ),
            SettingsListTile(
              label: Text(zh ? '清除已看完的自動下載影片' : 'Remove watched smart downloads'),
              subLabel: Text(zh
                  ? '下一集下載成功後，才移除上一集的影片檔。手動下載的影片會保留。'
                  : 'Remove the previous video only after the next download succeeds. Keep manual downloads.'),
              onTap: () => options.configure(cleanup: !smart.cleanup),
              trailing: Switch(value: smart.cleanup, onChanged: (value) => options.configure(cleanup: value)),
            ),
          ],
          if (AdaptiveLayout.of(context).isDesktop) ...[
            SettingsListTile(
              label: Text(context.localized.downloadsPath),
              subLabel: Text(currentFolder ?? "-"),
              onTap: currentFolder != null
                  ? () async => await showDialog(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(context.localized.pathEditTitle),
                          content: Text(context.localized.pathEditDesc),
                          actions: [
                            ElevatedButton(
                              onPressed: () async {
                                final selectedDirectory = await pickSyncDirectory(
                                    dialogTitle: context.localized.pathEditSelect, initialDirectory: currentFolder);
                                if (selectedDirectory != null) {
                                  await ref.read(clientSettingsProvider.notifier).setSyncPath(selectedDirectory);
                                }
                                Navigator.of(context).pop();
                              },
                              child: Text(context.localized.change),
                            )
                          ],
                        ),
                      )
                  : () async {
                      final selectedDirectory = await pickSyncDirectory(
                          dialogTitle: context.localized.pathEditSelect, initialDirectory: currentFolder);
                      if (selectedDirectory != null) {
                        ref.read(clientSettingsProvider.notifier).setSyncPath(selectedDirectory);
                      }
                    },
              trailing: currentFolder?.isNotEmpty == true
                  ? IconButton(
                      color: Theme.of(context).colorScheme.error,
                      onPressed: () async => await showDialog(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(context.localized.pathClearTitle),
                          content: Text(context.localized.pathEditDesc),
                          actions: [
                            ElevatedButton(
                              onPressed: () {
                                ref.read(clientSettingsProvider.notifier).setSyncPath(null);
                                Navigator.of(context).pop();
                              },
                              child: Text(context.localized.clear),
                            )
                          ],
                        ),
                      ),
                      icon: const Icon(IconsaxPlusLinear.folder_minus),
                    )
                  : null,
            ),
          ],
          FutureBuilder(
            future: ref.watch(syncProvider.notifier).directorySize,
            builder: (context, snapshot) {
              final data = snapshot.data ?? 0;
              return SettingsListTile(
                label: Text(context.localized.downloadsSyncedData),
                subLabel: Text(data.byteFormat ?? ""),
                onTap: () {
                  showDefaultAlertDialog(
                    context,
                    context.localized.downloadsClearTitle,
                    context.localized.downloadsClearDesc,
                    (context) async {
                      await ref.read(syncProvider.notifier).removeAllSyncedData();
                      setState(() {});
                      Navigator.of(context).pop();
                    },
                    context.localized.clear,
                    (context) => Navigator.of(context).pop(),
                    context.localized.cancel,
                  );
                },
                trailing: FilledButton(
                  onPressed: () {
                    showDefaultAlertDialog(
                      context,
                      context.localized.downloadsClearTitle,
                      context.localized.downloadsClearDesc,
                      (context) async {
                        await ref.read(syncProvider.notifier).removeAllSyncedData();
                        setState(() {});
                        Navigator.of(context).pop();
                      },
                      context.localized.clear,
                      (context) => Navigator.of(context).pop(),
                      context.localized.cancel,
                    );
                  },
                  child: Text(context.localized.clear),
                ),
              );
            },
          ),
          SettingsListTile(
            label: Text(context.localized.clientSettingsRequireWifiTitle),
            subLabel: Text(context.localized.clientSettingsRequireWifiDesc),
            onTap: () => ref.read(clientSettingsProvider.notifier).setRequireWifi(!clientSettings.requireWifi),
            trailing: Switch(
              value: clientSettings.requireWifi,
              onChanged: (value) => ref.read(clientSettingsProvider.notifier).setRequireWifi(value),
            ),
          ),
          SettingsListTile(
            label: Text('${context.localized.video(1)} · ${context.localized.qualityOptionsTitle}'),
            subLabel: Text(clientSettings.transcodeDownloadModel.label(context)),
            onTap: () => showTranscodeSettingsPopup(
              context: context,
              current: clientSettings.transcodeDownloadModel,
              onChanged: (value) {
                ref.read(clientSettingsProvider.notifier).update(
                      (current) => current.copyWith(transcodeDownloadModel: value),
                    );
              },
            ),
          ),
          SettingsListTile(
            label: Text('${context.localized.audio(1)} · ${context.localized.qualityOptionsTitle}'),
            subLabel: Text(clientSettings.transcodeMusicDownloadModel.label(context)),
            onTap: () => showTranscodeMusicSettingsPopup(
              context: context,
              current: clientSettings.transcodeMusicDownloadModel,
              onChanged: (value) {
                ref.read(clientSettingsProvider.notifier).update(
                      (current) => current.copyWith(transcodeMusicDownloadModel: value),
                    );
              },
            ),
          ),
          SettingsListTile(
            label: Text(context.localized.maxConcurrentDownloadsTitle),
            subLabel: Text(context.localized.maxConcurrentDownloadsDesc),
            trailing: SizedBox(
              width: 150,
              child: IntInputField(
                controller: TextEditingController(text: clientSettings.maxConcurrentDownloads.toString()),
                onSubmitted: (value) {
                  if (value != null) {
                    ref.read(clientSettingsProvider.notifier).update(
                          (current) => current.copyWith(
                            maxConcurrentDownloads: value,
                          ),
                        );

                    ref.read(backgroundDownloaderProvider.notifier).setMaxConcurrent(value);
                  }
                },
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
    ],
  ];
}
