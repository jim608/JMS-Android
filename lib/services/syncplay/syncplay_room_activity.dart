import 'dart:async';
import 'dart:convert';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as jellyfin;
import 'package:jms/services/jellyfin_session_socket.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:jms/util/brand.dart';

enum RoomPermission { playback, seek, reactions }

enum RoomReaction {
  like('👍'),
  heart('❤️'),
  laugh('😂'),
  wow('😮'),
  sad('😢');

  const RoomReaction(this.icon);
  final String icon;
}

enum RoomDelivery { idle, local, sending, sent, partial, unavailable }

/// Cooperative limits can only remove local controls. They never authorize
/// server requests or promote a guest to host.
class RoomRules {
  const RoomRules([this.value = 7]);
  final int value;
  bool allows(RoomPermission permission) =>
      (value & (1 << permission.index)) != 0;
  RoomRules toggle(RoomPermission permission) =>
      RoomRules(value ^ (1 << permission.index));
}

/// A voluntary, bounded report relative to the room timeline. No playback
/// positions, absolute clocks or media identifiers are included in this sample.
class RoomVitals {
  const RoomVitals(this.rtt, this.drift, this.buffering, this.received);
  final int? rtt, drift;
  final bool buffering;
  final DateTime received;
  static String encode(SyncPlayDiagnostics d, bool buffering) {
    final rtt = d.networkRoundTrip?.inMilliseconds;
    final drift = buffering || d.driftBeforeCorrection
        ? null
        : d.playbackDrift?.inMilliseconds;
    return '${rtt == null || rtt < 0 || rtt > 60000 ? '' : rtt},${drift == null || drift.abs() > 60000 ? '' : drift},${buffering ? 1 : 0}';
  }

  static RoomVitals? parse(String raw, DateTime now) {
    final m = RegExp(r'^(\d{0,5}),(-?\d{1,5}|),([01])$').firstMatch(raw);
    if (m == null) return null;
    final r = int.tryParse(m[1]!);
    final d = int.tryParse(m[2]!);
    final stalled = m[3] == '1';
    if ((r ?? 0) > 60000 || (d ?? 0).abs() > 60000 || (stalled && d != null)) {
      return null;
    }
    return RoomVitals(r, d, stalled, now);
  }
}

class RoomMember {
  const RoomMember(
    this.userId,
    this.name,
    this.ready,
    this.policy,
    this.following,
    this.receivedAt,
  );
  final String userId;
  final String name;
  final bool? ready;
  final RoomRules? policy;
  final int? following;
  final DateTime receivedAt;
}

typedef RoomReactionEvent = ({String from, RoomReaction reaction, int serial});

class RoomActivityState {
  const RoomActivityState({
    this.self = '',
    this.ready,
    this.reaction,
    this.members = const {},
    this.policies = const {},
    this.following,
    this.shareVitals = false,
    this.vitals = const {},
    this.delivery = RoomDelivery.idle,
  });
  final String self;
  final bool? ready;
  final RoomReactionEvent? reaction;
  final Map<String, RoomMember> members;
  final Map<String, RoomRules> policies;
  final String? following;
  final bool shareVitals;
  final Map<String, RoomVitals> vitals;
  final RoomDelivery delivery;
  RoomRules get limits => members[following]?.policy ?? const RoomRules();
}

abstract interface class RoomActivityApi {
  Future<List<jellyfin.SessionInfoDto>> roomSessions();
  Future<void> sendRoomMessage(
    String destination,
    jellyfin.GeneralCommand command,
  );
}

typedef _Scope = ({String groupId, String itemId, String occurrence});

/// A room uses Jellyfin's server-authenticated ControllingUserId and the
/// playing session's exact server queue entry. Participant names alone are
/// insufficient, especially when one account is open on several devices.
class SyncPlayRoomActivity {
  SyncPlayRoomActivity({
    required this.api,
    required this.userId,
    required this.deviceId,
    required this.serverId,
    required this.name,
    required this.isCurrent,
    required this.isHost,
    required this.changed,
    this.readVitals,
    this.openPlaybackSocket,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  final RoomActivityApi api;
  final String userId;
  final String deviceId;
  final String serverId;
  final String name;
  final bool Function() isCurrent;
  final bool Function() isHost;
  final void Function() changed;
  final DateTime Function() now;
  final String Function()? readVitals;
  bool _shareVitals = false;
  final _vitals = <String, RoomVitals>{};
  final _seenVitals = <String, int>{};
  Future<void> shareVitals(bool value) async {
    if (!_valid(_epoch) || _sending || readVitals == null) return;
    _shareVitals = value;
    changed();
    await _publish(sendVitals: true);
  }

  final JellyfinSessionSocket Function()? openPlaybackSocket;
  JellyfinSessionSocket? _socket;
  // Released whenever the group, item or account changes.
  // ignore: cancel_subscriptions
  StreamSubscription<Object?>? _listener;
  Timer? _heartbeat;
  Timer? _hideReaction;
  _Scope? _scope;
  Set<String> _names = const {};
  int _epoch = 0;
  int _serial = 0;
  int _lastSent = 0;
  DateTime? _lastReaction;
  final _seen = <String, int>{};
  final _members = <String, RoomMember>{};
  final _policies = <String, RoomRules>{};
  bool? _ready;
  String? _following;
  RoomReactionEvent? _reaction;
  RoomDelivery _delivery = RoomDelivery.idle;
  bool _disposed = false;
  bool _sending = false;
  Future<List<jellyfin.SessionInfoDto>>? _resolving;
  RoomActivityState get state => _scope == null
      ? const RoomActivityState()
      : RoomActivityState(
          self: name,
          ready: _ready,
          shareVitals: _shareVitals,
          vitals: Map.unmodifiable(_vitals),
          reaction: _reaction,
          members: Map.unmodifiable(_members),
          policies: Map.unmodifiable(_policies),
          following: _following,
          delivery: _delivery,
        );
  bool _valid(int epoch) =>
      !_disposed && _scope != null && epoch == _epoch && isCurrent();
  bool allows(RoomPermission p) =>
      !_valid(_epoch) || isHost() || state.limits.allows(p);

  void update(SyncPlayControllerState room) {
    if (_disposed) return;
    final group = room.group;
    final item = room.queue?.current;
    final names = group?.participants.toSet() ?? <String>{};
    if (!room.isJoined ||
        !room.connected ||
        group == null ||
        item == null ||
        !names.contains(name) ||
        name.isEmpty ||
        room.membershipFreshness == SyncPlayMembershipFreshness.uncertain) {
      if (_scope != null) _clear();
      return;
    }
    final next = (
      groupId: group.groupId,
      itemId: item.mediaId,
      occurrence: item.playlistItemId,
    );
    if (next != _scope) {
      _clear();
      _scope = next;
      _heartbeat = Timer.periodic(const Duration(seconds: 15), (_) => _tick());
    }
    _names = names;
    _members.removeWhere((user, _) => !names.contains(user));
    _vitals.removeWhere((user, _) => !names.contains(user));
    _policies.removeWhere((user, _) => !names.contains(user));
    if (!names.contains(_following)) _following = null;
    if (names.length > 1 && _socket == null && openPlaybackSocket != null) {
      unawaited(_listen(_epoch));
    }
  }

  // Windows uses a dedicated control DeviceId. Messages addressed to the
  // session reporting playback arrive on its shared, normal account socket.
  Future<void> _listen(int epoch) async {
    try {
      final socket = openPlaybackSocket!();
      _socket = socket;
      _listener = socket.messages.listen(
        (event) {
          if (!_valid(epoch) || event is! String || event.length > 8192) return;
          try {
            final envelope = jsonDecode(event);
            if (envelope is Map &&
                envelope['MessageType'] == 'GeneralCommand') {
              unawaited(receive(envelope['Data']));
            }
          } on FormatException {
            return;
          }
        },
        onDone: () => _disconnected(epoch),
        onError: (Object _) => _disconnected(epoch),
      );
      await socket.ready;
    } catch (_) {
      _disconnected(epoch);
    }
  }

  void _disconnected(int epoch) {
    if (!_valid(epoch)) return;
    _closeSocket();
    _delivery = RoomDelivery.unavailable;
    changed();
  }

  void _closeSocket() {
    final socket = _socket;
    _socket = null;
    unawaited(_listener?.cancel().catchError((Object _) {}));
    _listener = null;
    unawaited(socket?.close().catchError((Object _) {}));
  }

  void _clear() {
    _epoch++;
    _scope = null;
    _closeSocket();
    _heartbeat?.cancel();
    _hideReaction?.cancel();
    _names = const {};
    _members.clear();
    _policies.clear();
    _seen.clear();
    _shareVitals = false;
    _vitals.clear();
    _seenVitals.clear();
    _lastReaction = null;
    _reaction = null;
    _following = null;
    _ready = null;
    _resolving = null;
    _sending = false;
    _delivery = RoomDelivery.idle;
  }

  void dispose() {
    _disposed = true;
    _clear();
  }

  void _tick() {
    if (!_valid(_epoch)) return;
    final length = _members.length + _vitals.length;
    _vitals.removeWhere(
      (_, sample) =>
          now().difference(sample.received) >= const Duration(seconds: 30),
    );
    _members.removeWhere(
      (_, m) => now().difference(m.receivedAt) > const Duration(seconds: 40),
    );
    if (!_members.containsKey(_following)) _following = null;
    if (length != _members.length + _vitals.length) changed();
    if (!_sending &&
        _names.length > 1 &&
        (_ready != null ||
            _policies.isNotEmpty ||
            _following != null ||
            _shareVitals)) {
      unawaited(_publish(sendVitals: _shareVitals));
    }
  }

  void _show(String from, RoomReaction reaction) {
    _reaction = (from: from, reaction: reaction, serial: ++_serial);
    _hideReaction?.cancel();
    final epoch = _epoch;
    _hideReaction = Timer(const Duration(seconds: 4), () {
      if (!_valid(epoch)) return;
      _reaction = null;
      changed();
    });
  }

  Future<void> setReady(bool value) async {
    if (!_valid(_epoch) || _sending) return;
    _ready = value;
    await _publish();
  }

  Future<void> react(RoomReaction reaction) async {
    if (!_valid(_epoch) || _sending || !allows(RoomPermission.reactions)) {
      return;
    }
    final time = now();
    if (_lastReaction != null &&
        time.difference(_lastReaction!) < const Duration(seconds: 1)) {
      return;
    }
    _lastReaction = time;
    _show(name, reaction);
    await _publish(reaction: reaction);
  }

  Future<void> setRules(String member, RoomRules rules) async {
    if (!_valid(_epoch) ||
        _sending ||
        !isHost() ||
        !_names.contains(member) ||
        member == name ||
        rules.value < 0 ||
        rules.value > 7) {
      return;
    }
    _policies[member] = rules;
    await _publish();
  }

  Future<void> follow(String? member) async {
    if (!_valid(_epoch) ||
        _sending ||
        isHost() ||
        (member != null && _members[member]?.policy == null)) {
      return;
    }
    _following = member;
    await _publish();
  }

  Future<Map<String, jellyfin.SessionInfoDto>> _sessions(int epoch) async {
    final scope = _scope!;
    final pending = _resolving ??= api.roomSessions();
    late final List<jellyfin.SessionInfoDto> sessions;
    try {
      sessions = await pending;
    } finally {
      if (identical(_resolving, pending)) _resolving = null;
    }
    if (!_valid(epoch) || sessions.length > 10000) return {};
    final byName = <String, jellyfin.SessionInfoDto>{};
    final ambiguous = <String>{};
    final seen = <String>{};
    final time = now().toUtc();
    for (final session in sessions) {
      final user = session.userName;
      final last = session.lastActivityDate;
      if (user == null ||
          !_names.contains(user) ||
          session.$Client != Brand.name ||
          session.isActive != true ||
          last == null ||
          last.isBefore(time.subtract(const Duration(seconds: 45))) ||
          last.isAfter(time.add(const Duration(seconds: 5))) ||
          (session.serverId?.isNotEmpty == true &&
              session.serverId != serverId) ||
          session.userId?.isNotEmpty != true ||
          session.id?.isNotEmpty != true ||
          session.deviceId?.isNotEmpty != true ||
          session.playlistItemId != scope.occurrence ||
          session.nowPlayingItem?.id != scope.itemId) {
        continue;
      }
      if (!seen.add(session.id!)) return {};
      if (byName.containsKey(user)) ambiguous.add(user);
      byName[user] = session;
    }
    for (final user in ambiguous) {
      byName.remove(user);
    }
    final self = byName[name];
    if (self?.userId != userId || self?.deviceId != deviceId) return {};
    return byName;
  }

  Future<void> _publish({
    RoomReaction? reaction,
    bool sendVitals = false,
  }) async {
    final epoch = _epoch;
    if (!_valid(epoch) || _sending) return;
    if (_names.length < 2) {
      _delivery = RoomDelivery.local;
      changed();
      return;
    }
    _sending = true;
    _delivery = RoomDelivery.sending;
    changed();
    try {
      final sessions = await _sessions(epoch);
      if (!_valid(epoch)) return;
      final local = sessions[name];
      final scope = _scope!;
      final peers = sessions.entries
          .where((entry) => entry.key != name && entry.value.userId != userId)
          .take(16);
      if (local == null || peers.isEmpty) {
        _delivery = RoomDelivery.local;
        return;
      }
      final timestamp = now().toUtc().microsecondsSinceEpoch;
      _lastSent = timestamp > _lastSent ? timestamp : _lastSent + 1;
      final sample = sendVitals && _shareVitals ? readVitals?.call() : '';
      final results = await Future.wait(
        peers.map((entry) async {
          if (!_valid(epoch) || !_names.contains(entry.key)) return false;
          final rules = isHost() ? _policies[entry.key]?.value : null;
          final follow = _following == entry.key
              ? _members[entry.key]?.policy?.value
              : null;
          final command = jellyfin.GeneralCommand(
            name: jellyfin.GeneralCommandType.playstate,
            controllingUserId: userId,
            arguments: {
              'Command': 'JmsRoomV1',
              'Group': scope.groupId,
              'Entry': scope.occurrence,
              'From': local.id!,
              'To': entry.value.id!,
              'Sent': _lastSent.toString(),
              'Ready': _ready?.toString() ?? '',
              'Reaction': reaction?.name ?? '',
              'Policy': rules?.toString() ?? '',
              'Following': follow?.toString() ?? '',
            },
          );
          try {
            await api.sendRoomMessage(entry.value.id!, command);
            // Send separately so older clients still understand the V1 packet.
            if (sendVitals && _valid(epoch) && _names.contains(entry.key)) {
              await api.sendRoomMessage(
                entry.value.id!,
                jellyfin.GeneralCommand(
                  name: jellyfin.GeneralCommandType.playstate,
                  controllingUserId: userId,
                  arguments: {
                    'Command': 'JmsVitalsV1',
                    'Group': scope.groupId,
                    'Entry': scope.occurrence,
                    'From': local.id!,
                    'To': entry.value.id!,
                    'Sent': _lastSent.toString(),
                    'Sample': sample ?? '',
                  },
                ),
              );
            }
            return true;
          } catch (_) {
            return false;
          }
        }),
      );
      if (!_valid(epoch)) return;
      final sent = results.where((r) => r).length;
      _delivery = sent == 0
          ? RoomDelivery.unavailable
          : sent == _names.length - 1
          ? RoomDelivery.sent
          : RoomDelivery.partial;
    } catch (_) {
      if (_valid(epoch)) _delivery = RoomDelivery.unavailable;
    } finally {
      if (_valid(epoch)) {
        _sending = false;
        changed();
      }
    }
  }

  Future<void> receive(Object? data) async {
    final epoch = _epoch;
    if (!_valid(epoch) || data is! Map || data['Name'] != 'PlayState') return;
    final args = data['Arguments'];
    final sender = data['ControllingUserId'];
    final health = args is Map && args['Command'] == 'JmsVitalsV1';
    if (sender is! String ||
        sender == userId ||
        args is! Map ||
        args.length != (health ? 7 : 10) ||
        args.values.any((v) => v is! String || v.length > 128) ||
        (!health && args['Command'] != 'JmsRoomV1') ||
        args['Group'] != _scope!.groupId ||
        args['Entry'] != _scope!.occurrence ||
        (!health && !const {'', 'true', 'false'}.contains(args['Ready'])) ||
        args['From'] == args['To']) {
      return;
    }
    final sample = health
        ? RoomVitals.parse(args['Sample'] ?? '', now())
        : null;
    if (health && args['Sample'] != '' && sample == null) return;
    final seen = health ? _seenVitals : _seen;
    final sent = int.tryParse(args['Sent'] ?? '');
    final reaction = RoomReaction.values
        .where((e) => e.name == args['Reaction'])
        .firstOrNull;
    bool validMask(Object? mask) =>
        mask is String && (mask.isEmpty || RegExp(r'^[0-7]$').hasMatch(mask));
    if (sent == null ||
        sent.toString() != args['Sent'] ||
        (!health &&
            ((reaction == null && args['Reaction'] != '') ||
                !validMask(args['Policy']) ||
                !validMask(args['Following']) ||
                (args['Policy'] != '' && args['Following'] != '')))) {
      return;
    }
    bool timely() =>
        sent <= now().microsecondsSinceEpoch + 5000000 &&
        sent >= now().microsecondsSinceEpoch - 10000000 &&
        sent > (seen[sender] ?? 0);
    if (!timely()) return;
    try {
      final sessions = await _sessions(epoch);
      if (!_valid(epoch) || !timely() || sessions[name]?.id != args['To']) {
        return;
      }
      final candidates = sessions.values.where(
        (entry) => entry.userId == sender && entry.id == args['From'],
      );
      if (candidates.length != 1) return;
      final from = candidates.single.userName!;
      if (!_names.contains(from) || from == name) return;
      if (health) {
        seen[sender] = sent;
        if (sample == null) {
          _vitals.remove(from);
        } else {
          _vitals[from] = sample;
        }
        changed();
        return;
      }
      final value = int.tryParse(args['Policy']);
      if (value != null && isHost()) return;
      _seen[sender] = sent;
      final rules = value == null ? null : RoomRules(value);
      final previous = _members[from];
      if (_following == from && (rules == null || previous?.userId != sender)) {
        _following = null;
      }
      _members[from] = RoomMember(
        sender,
        from,
        bool.tryParse(args['Ready']),
        rules,
        int.tryParse(args['Following']),
        now(),
      );
      if (reaction != null &&
          (!isHost() ||
              (_policies[from]?.allows(RoomPermission.reactions) ?? true))) {
        _show(from, reaction);
      }
      changed();
    } catch (_) {
      // Unsupported discovery and malformed packets do not affect SyncPlay.
    }
  }
}
