import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:jms/services/syncplay/syncplay_transport.dart';

/// The dialog never needs names of participants or arbitrary server room names.
typedef SyncPlayRoomChoice = ({
  String code,
  String groupId,
  int people,
  String state,
});

List<SyncPlayRoomChoice> syncPlayRoomChoices(List<SyncPlayGroup> groups) {
  // The regular code lookup rejects collisions. Do not show either choice.
  final byCode = <String, SyncPlayGroup?>{};
  for (final group in groups) {
    final code = group.code;
    if (code != null) {
      byCode.update(code, (_) => null, ifAbsent: () => group);
    }
  }
  // LastUpdatedAt is a state change, not a heartbeat. A long paused session
  // may still be live. Membership is revalidated by group ID on activation.
  final unique = byCode.values.whereType<SyncPlayGroup>().toList()
    ..sort((a, b) {
      final order = b.lastUpdatedAt.compareTo(a.lastUpdatedAt);
      return order == 0 ? a.groupName.compareTo(b.groupName) : order;
    });
  return List.unmodifiable([
    for (final group in unique)
      (
        code: group.code!,
        groupId: group.groupId,
        people: group.participants.length,
        state: group.state,
      ),
  ]);
}

/// Read only. Listing visible rooms must not open a socket, attach a player,
/// or move credentials to the next account if the user switches servers.
final syncPlayRoomListProvider =
    FutureProvider.autoDispose<List<SyncPlayRoomChoice>>((ref) async {
      final account = ref.watch(
        userProvider.select(
          (user) => user == null
              ? null
              : (
                  id: user.id,
                  credentials: user.credentials,
                  access: effectiveSyncPlayAccess(user),
                ),
        ),
      );
      if (account == null ||
          !ref.read(syncPlayProvider.notifier).canJoinFromHome) {
        throw const SyncPlayFailure(SyncPlayFailureCode.denied);
      }
      final credentials = account.credentials;
      final base = Uri.tryParse(credentials.url);
      if (base == null ||
          !const {'http', 'https'}.contains(base.scheme) ||
          base.host.isEmpty ||
          base.userInfo.isNotEmpty ||
          base.hasQuery ||
          base.hasFragment) {
        throw const SyncPlayFailure(SyncPlayFailureCode.protocol);
      }
      final transport = SyncPlayTransport(
        api: createJellyfinApiForAccount(
          ref,
          credentials.url,
          Map.unmodifiable(credentials.header(ref)),
          privateLink: true,
        ),
        baseUri: base,
        token: credentials.token,
        deviceId: credentials.deviceId,
        isCurrent: () => ref.mounted,
        requestTimeout: const Duration(seconds: 10),
      );
      ref.onDispose(() => unawaited(transport.close()));
      try {
        return syncPlayRoomChoices(await transport.listGroups());
      } finally {
        await transport.close();
      }
    }, retry: (_, _) => null);
