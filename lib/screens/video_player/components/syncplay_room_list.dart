import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jms/providers/syncplay_room_list_provider.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:material_ui/material_ui.dart';

class SyncPlayRoomList extends ConsumerStatefulWidget {
  const SyncPlayRoomList({super.key, required this.onJoin});

  final Future<void> Function(SyncPlayRoomChoice room) onJoin;

  @override
  ConsumerState<SyncPlayRoomList> createState() => _SyncPlayRoomListState();
}

class _SyncPlayRoomListState extends ConsumerState<SyncPlayRoomList> {
  static const _pageSize = 4;
  int _visible = _pageSize;

  String _detail(SyncPlayRoomChoice room, bool zh) {
    final state = switch (room.state) {
      'Playing' => zh ? '播放中' : 'Playing',
      'Paused' => zh ? '已暫停' : 'Paused',
      'Waiting' => zh ? '等待中' : 'Waiting',
      _ => zh ? '準備中' : 'Getting ready',
    };
    return [
      state,
      if (room.people > 0)
        zh
            ? '${room.people} 人'
            : room.people == 1
            ? '1 participant'
            : '${room.people} participants',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final rooms = ref.watch(syncPlayRoomListProvider);
    final style = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                zh ? '可加入的房間' : 'Available rooms',
                style: style.titleSmall,
              ),
            ),
            IconButton(
              tooltip: zh ? '重新整理房間' : 'Refresh rooms',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: rooms.isLoading
                  ? null
                  : () {
                      setState(() => _visible = _pageSize);
                      ref.invalidate(syncPlayRoomListProvider);
                    },
            ),
          ],
        ),
        if (rooms.isLoading)
          Text(zh ? '正在搜尋房間…' : 'Looking for rooms…')
        else if (rooms.hasError)
          Text(
            rooms.error is SyncPlayFailure &&
                    (rooms.error as SyncPlayFailure).code ==
                        SyncPlayFailureCode.denied
                ? (zh
                      ? '無權查看房間，請確認帳號權限。'
                      : 'Check your account permissions to view rooms.')
                : (zh
                      ? '暫時無法載入房間。請重新整理或輸入房間碼。'
                      : 'Could not load rooms. Refresh or enter a code.'),
          )
        else if (rooms.requireValue.isEmpty)
          Text(zh ? '目前沒有可加入的房間。' : 'No rooms available yet.')
        else ...[
          for (final room in rooms.requireValue.take(_visible))
            Padding(
              key: ValueKey((room.groupId, room.code)),
              padding: const EdgeInsets.only(bottom: 6),
              child: FilledButton.tonal(
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                ),
                onPressed: () {
                  if (!mounted) return;
                  final current = ref.read(syncPlayRoomListProvider);
                  // During a refresh Riverpod can keep the previous data
                  // while also marking it as loading. Reject its old actions.
                  if (identical(current, rooms) &&
                      !current.isLoading &&
                      !current.hasError) {
                    widget.onJoin(room);
                  }
                },
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(zh ? '加入 ${room.code}' : 'Join ${room.code}'),
                          Text(_detail(room, zh), style: style.bodySmall),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
            ),
          if (rooms.requireValue.length > _visible)
            TextButton(
              onPressed: () => setState(() => _visible += _pageSize),
              child: Text(zh ? '顯示更多房間' : 'Show more rooms'),
            ),
        ],
      ],
    );
  }
}
