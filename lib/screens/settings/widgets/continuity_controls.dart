import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/continuity_provider.dart';
import 'package:jms/providers/scene_provider.dart';
import 'package:jms/services/scene_store.dart';

class ContinuityControls extends ConsumerWidget {
  const ContinuityControls({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final seconds = ref.watch(rewindSettingProvider);
    final sync = ref.watch(continuityProvider);
    final on = sync != SyncStatus.disabled && sync != SyncStatus.unavailable;
    final message = switch (sync) {
      SyncStatus.syncing => zh ? '同步中' : 'Syncing',
      SyncStatus.confirmed => zh ? '上次同步已確認' : 'Last sync confirmed',
      SyncStatus.waiting =>
        zh ? '連線後在未播放時同步' : 'Waiting for network and idle playback',
      SyncStatus.error => zh ? '同步未確認，稍後重試' : 'Sync unconfirmed. Will retry.',
      _ => '',
    };
    return Column(
      children: [
        ListTile(
          title: Text(zh ? '繼續播放時回放' : 'Rewind on resume'),
          subtitle: Text(
            zh ? '離上次播放至少 6 小時後生效' : 'After a break of at least six hours',
          ),
          trailing: DropdownButton<int>(
            value: seconds,
            items: [
              for (final value in rewindOptions)
                DropdownMenuItem(
                  value: value,
                  child: Text(
                    value == 0
                        ? (zh ? '關閉' : 'Off')
                        : (zh ? '$value 秒' : '$value s'),
                  ),
                ),
            ],
            onChanged: (v) {
              if (v != null) ref.read(rewindSettingProvider.notifier).save(v);
            },
          ),
        ),
        if (sync != SyncStatus.unavailable)
          SwitchListTile(
            title: Text(zh ? '跨裝置同步' : 'Sync across devices'),
            subtitle: Text(
              zh
                  ? '透過 Jellyfin 同步追番、重看進度和已啟用的影集音軌與字幕偏好。每台裝置需分別開啟。'
                  : 'Sync follows, rewatch progress and enabled series track preferences through Jellyfin. Enable on each device.',
            ),
            value: on,
            onChanged: (v) => ref.read(continuityProvider.notifier).enable(v),
          ),
        if (on)
          ListTile(
            title: Text(message),
            trailing: IconButton(
              tooltip: zh ? '立即同步' : 'Sync now',
              icon: const Icon(Icons.sync),
              onPressed: sync == SyncStatus.syncing
                  ? null
                  : ref.read(continuityProvider.notifier).sync,
            ),
          ),
      ],
    );
  }
}
