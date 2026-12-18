import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/services/syncplay/syncplay_room_activity.dart';

bool _zh(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh';

class SyncPlayReactionOverlay extends ConsumerWidget {
  const SyncPlayReactionOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reaction = ref.watch(
      syncPlayProvider.select((v) => v.activity.reaction),
    );
    if (reaction == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: const Alignment(.9, -.62),
          child: Semantics(
            liveRegion: true,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Text(
                  '${reaction.from}  ${reaction.reaction.icon}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 18),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SyncPlayActivityPanel extends ConsumerWidget {
  const SyncPlayActivityPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(syncPlayProvider);
    final notifier = ref.read(syncPlayProvider.notifier);
    final state = view.activity;
    if (!view.room.isJoined || view.leavePending || state.self.isEmpty) {
      return const SizedBox.shrink();
    }
    final group = view.room.group!;
    final host = notifier.isRoomHost;
    final zh = _zh(context);
    final enabled =
        view.room.connected &&
        !view.busy &&
        state.delivery != RoomDelivery.sending;
    final them = group.participants.where((member) => member != state.self);
    final total = them.length + 1;
    final count =
        state.members.values.where((m) => m.ready == true).length +
        (state.ready == true ? 1 : 0);
    final delivery = switch (state.delivery) {
      RoomDelivery.idle =>
        zh ? '準備狀態由每位成員自行標記。' : 'Each member can mark themselves ready.',
      RoomDelivery.sending => zh ? '正在傳送…' : 'Sending…',
      RoomDelivery.local =>
        zh
            ? '僅本機。找不到同一段播放中的 JMS 成員。'
            : 'Local only. No matching JMS member session.',
      RoomDelivery.sent =>
        zh
            ? '伺服器已接收，成員回覆另行顯示。'
            : 'Sent to server. Member responses appear separately.',
      RoomDelivery.partial =>
        zh ? '部分成員的訊息無法送出。' : 'Some members could not be reached.',
      RoomDelivery.unavailable =>
        zh
            ? '無法傳送。請確認伺服器權限和連線。'
            : 'Could not send. Check server permissions and connection.',
    };
    String label(RoomPermission p) => switch (p) {
      RoomPermission.playback => zh ? '播放與暫停' : 'Play and pause',
      RoomPermission.seek => zh ? '跳轉' : 'Seek',
      RoomPermission.reactions => zh ? '表情' : 'Reactions',
    };
    String limited(RoomRules rules) => RoomPermission.values
        .where((p) => !rules.allows(p))
        .map(label)
        .join(' · ');
    final reaction = state.reaction;
    final selected = state.following;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 24),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(zh ? '分享本片的同步狀態' : 'Share sync status for this video'),
          subtitle: Text(
            zh
                ? '每 15 秒分享來回延遲、時間差和緩衝狀態。換片後自動關閉。'
                : 'Share round-trip time, drift and buffering every 15 seconds. Resets on video change.',
          ),
          value: state.shareVitals,
          onChanged: enabled ? notifier.shareVitals : null,
        ),
        Text(
          zh ? '成員準備狀態  $count / $total' : 'Ready  $count / $total',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterChip(
              key: const Key('syncplay-ready'),
              label: Text(
                state.ready == true
                    ? (zh ? '我已準備好' : 'Ready')
                    : (zh ? '我準備好了' : 'I’m ready'),
              ),
              selected: state.ready == true,
              onSelected: enabled ? notifier.markReady : null,
            ),
            if (host) Text(zh ? '你是房主' : 'You are hosting'),
            for (final entry in RoomReaction.values)
              IconButton(
                key: ValueKey('syncplay-react-${entry.name}'),
                tooltip: switch (entry) {
                  RoomReaction.like => zh ? '讚' : 'Like',
                  RoomReaction.heart => zh ? '喜歡' : 'Love',
                  RoomReaction.laugh => zh ? '大笑' : 'Laugh',
                  RoomReaction.wow => zh ? '驚訝' : 'Wow',
                  RoomReaction.sad => zh ? '難過' : 'Sad',
                },
                onPressed:
                    enabled && state.limits.allows(RoomPermission.reactions)
                    ? () => notifier.react(entry)
                    : null,
                icon: Text(entry.icon, style: const TextStyle(fontSize: 20)),
              ),
          ],
        ),
        if (reaction != null)
          Semantics(
            liveRegion: true,
            child: Text(
              '${reaction.from}  ${reaction.reaction.icon}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        Text(delivery, style: Theme.of(context).textTheme.bodySmall),
        if (host && them.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              zh ? '房主權限管理' : 'Member permissions',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        if (them.isNotEmpty)
          Text(
            zh
                ? '限制只在同意跟隨的 JMS 裝置生效。離開房間或換片後會重設。'
                : 'Limits apply to JMS devices that agree to follow. They reset on leave or video change.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        for (final name in them)
          Builder(
            builder: (context) {
              final member = state.members[name];
              final ready = member?.ready;
              final status = ready == null
                  ? (zh ? '尚未回報' : 'No report')
                  : ready
                  ? (zh ? '已準備' : 'Ready')
                  : (zh ? '未準備' : 'Not ready');
              final mask = state.policies[name];
              final offered = member?.policy;
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          ready == null
                              ? Icons.more_horiz
                              : ready
                              ? Icons.check_circle_outline
                              : Icons.schedule,
                          color: ready == true
                              ? Theme.of(context).colorScheme.primary
                              : null,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          status,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ],
                    ),
                    if (state.vitals[name] case final sample?)
                      Text(
                        [
                          if (sample.rtt != null) 'RTT ${sample.rtt} ms',
                          if (sample.buffering) zh ? '緩衝中' : 'Buffering',
                          if (sample.drift case final d?)
                            zh
                                ? '${d < 0 ? "超前" : "落後"} ${d.abs()} ms'
                                : '${d.abs()} ms ${d < 0 ? "ahead" : "behind"}',
                          if (!sample.buffering && sample.drift == null)
                            zh ? '等待取樣' : 'Measuring',
                        ].join(' · '),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (host) ...[
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final permission in RoomPermission.values)
                            FilterChip(
                              selected: (mask ?? const RoomRules()).allows(
                                permission,
                              ),
                              label: Text(label(permission)),
                              onSelected: enabled
                                  ? (_) => notifier.setMemberRules(
                                      name,
                                      (mask ?? const RoomRules()).toggle(
                                        permission,
                                      ),
                                    )
                                  : null,
                            ),
                        ],
                      ),
                      if (mask != null)
                        Text(
                          mask.value == member?.following
                              ? (zh ? '成員已套用' : 'Member applied these limits')
                              : (zh
                                    ? '等待成員確認'
                                    : 'Awaiting member confirmation'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ] else if (offered != null) ...[
                      Text(
                        offered.value == 7
                            ? (zh ? '全部允許' : 'All controls allowed')
                            : (zh
                                  ? '限制功能  ${limited(offered)}'
                                  : 'Limited controls  ${limited(offered)}'),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          zh ? '跟隨此成員的房間規則' : 'Follow this member’s room rules',
                        ),
                        subtitle: Text(
                          zh
                              ? '請先確認對方是房主。'
                              : 'Confirm this is your host first.',
                        ),
                        value: selected == name,
                        onChanged: enabled
                            ? (value) =>
                                  notifier.followRules(value ? name : null)
                            : null,
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}
