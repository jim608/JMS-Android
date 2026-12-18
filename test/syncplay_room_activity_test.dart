import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as jf;
import 'package:jms/models/account_model.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/video_player/components/syncplay_room_panel.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:jms/services/syncplay/syncplay_room_activity.dart';
import 'package:material_ui/material_ui.dart';

final _now = DateTime.utc(2026, 11, 1);
const _item = '11111111111111111111111111111111';
const _entry = '22222222222222222222222222222222';
const _group = '33333333333333333333333333333333';

SyncPlayControllerState _room({
  String entry = _entry,
  List<String> names = const ['Host', 'Guest'],
}) => SyncPlayControllerState(
  status: SyncPlayStatus.joined,
  clockSynchronized: true,
  group: SyncPlayGroup(
    groupId: _group,
    groupName: 'JMS-123456',
    participants: names,
    lastUpdatedAt: _now,
  ),
  queue: SyncPlayQueue(
    lastUpdate: _now,
    items: [SyncPlayQueueItem(mediaId: _item, playlistItemId: entry)],
    playingIndex: 0,
    position: Duration.zero,
    isPlaying: true,
    reason: 'NewPlaylist',
  ),
);

jf.SessionInfoDto _session(
  String name, {
  String? id,
  String server = 'one',
  String entry = _entry,
}) => jf.SessionInfoDto(
  id: id ?? 'session-$name',
  deviceId: 'device-$name',
  userId: 'user-$name',
  userName: name,
  serverId: server,
  isActive: true,
  lastActivityDate: _now,
  $Client: 'JMS',
  playlistItemId: entry,
  nowPlayingItem: const jf.BaseItemDto(id: _item),
);

class _Network implements RoomActivityApi {
  List<jf.SessionInfoDto> sessions = [_session('Host'), _session('Guest')];
  final sent = <Map<String, dynamic>>[];
  final participants = <String, SyncPlayRoomActivity>{};
  bool deny = false;
  bool forward = true;
  DateTime time = _now;
  Completer<void>? hold;
  SyncPlayRoomActivity add(String name) {
    final node = SyncPlayRoomActivity(
      api: this,
      userId: 'user-$name',
      deviceId: 'device-$name',
      serverId: 'one',
      name: name,
      isCurrent: () => true,
      isHost: () => name == 'Host',
      changed: () {},
      readVitals: () => RoomVitals.encode(
        const SyncPlayDiagnostics(
          networkRoundTrip: Duration(milliseconds: 42),
          playbackDrift: Duration(milliseconds: -80),
        ),
        false,
      ),
      now: () => time,
    );
    participants['session-$name'] = node;
    addTearDown(node.dispose);
    node.update(_room());
    return node;
  }

  @override
  Future<List<jf.SessionInfoDto>> roomSessions() async {
    await hold?.future;
    return sessions;
  }

  @override
  Future<void> sendRoomMessage(
    String destination,
    jf.GeneralCommand command,
  ) async {
    if (deny) throw const SyncPlayFailure(SyncPlayFailureCode.denied);
    final msg = command.toJson();
    sent.add(msg);
    if (forward) await participants[destination]?.receive(msg);
  }
}

class _User extends User {
  @override
  AccountModel? build() => null;
}

class _UI extends SyncPlayNotifier {
  _UI(super.ref, this.isRoomHost) {
    state = SyncPlayViewState(
      room: _room(),
      activity: RoomActivityState(self: isRoomHost ? 'Host' : 'Guest'),
    );
  }
  @override
  final bool isRoomHost;
  bool? marked;
  RoomReaction? reaction;
  RoomRules? rules;
  @override
  Future<void> markReady(bool value) async {
    marked = value;
  }

  @override
  Future<void> react(RoomReaction value) async {
    reaction = value;
  }

  @override
  Future<void> setMemberRules(String member, RoomRules value) async {
    rules = value;
  }
}

void main() {
  test(
    'metrics are voluntary, independent of readiness and scoped to one video',
    () async {
      final network = _Network();
      final host = network.add('Host'), guest = network.add('Guest');
      await guest.setReady(true);
      expect(network.sent, hasLength(1));
      expect(host.state.vitals, isEmpty);
      await guest.shareVitals(true);
      expect(host.state.members['Guest']?.ready, isTrue);
      final sample = host.state.vitals['Guest']!;
      expect(sample.rtt, 42);
      expect(sample.drift, -80);
      final old = network.sent.last;
      await guest.shareVitals(false);
      await host.receive(old);
      expect(host.state.vitals, isEmpty);
      await guest.shareVitals(true);
      guest.update(_room(entry: 'new'));
      host.update(_room(entry: 'new'));
      expect(guest.state.shareVitals, isFalse);
      expect(host.state.vitals, isEmpty);
    },
  );
  test(
    'never publish drift during stalls, after correction or outside numeric bounds',
    () {
      const d = SyncPlayDiagnostics(playbackDrift: Duration(milliseconds: 310));
      expect(RoomVitals.encode(d, true), ',,1');
      expect(
        RoomVitals.encode(
          const SyncPlayDiagnostics(
            playbackDrift: Duration(seconds: 1),
            driftBeforeCorrection: true,
          ),
          false,
        ),
        ',,0',
      );
      for (final raw in [
        '123,456,1',
        '-1,,1',
        '99999,,0',
        '4,9,2',
        'bad',
        '1,60001,0',
      ]) {
        expect(RoomVitals.parse(raw, _now), isNull);
      }
    },
  );
  test(
    'guest decisions and room-scoped reactions are authenticated and reported',
    () async {
      final network = _Network();
      final host = network.add('Host');
      final guest = network.add('Guest');
      expect(network.sent, isEmpty);
      await guest.setReady(true);
      expect(host.state.members['Guest']?.ready, isTrue);
      await guest.react(RoomReaction.laugh);
      expect(host.state.reaction?.reaction, RoomReaction.laugh);
      expect(host.state.reaction?.from, 'Guest');
      await guest.react(RoomReaction.wow);
      expect(host.state.reaction?.reaction, RoomReaction.laugh);
      await guest.setReady(false);
      expect(host.state.members['Guest']?.ready, isFalse);
      host.update(_room(entry: 'replacement'));
      expect(host.state.members, isEmpty);
      expect(host.state.reaction, isNull);
      await host.receive(network.sent.last);
      expect(host.state.members, isEmpty);
    },
  );

  test(
    'host limits require opt-in and never grant host status or server permissions',
    () async {
      final network = _Network();
      final host = network.add('Host');
      final guest = network.add('Guest');
      await guest.setRules('Host', const RoomRules(0));
      expect(network.sent, isEmpty);
      await host.setRules('Guest', const RoomRules(1));
      expect(guest.allows(RoomPermission.seek), isTrue);
      expect(host.state.members['Guest']?.following, isNull);
      await guest.follow('Host');
      expect(host.state.members['Guest']?.following, 1);
      expect(guest.allows(RoomPermission.playback), isTrue);
      expect(guest.allows(RoomPermission.seek), isFalse);
      expect(guest.allows(RoomPermission.reactions), isFalse);
      await guest.react(RoomReaction.heart);
      expect(host.state.reaction, isNull);
      await host.setRules('Guest', const RoomRules(0));
      expect(guest.allows(RoomPermission.playback), isFalse);
      await guest.follow(null);
      expect(guest.allows(RoomPermission.seek), isTrue);
      guest.update(_room(names: ['Guest']));
      expect(guest.state.members, isEmpty);
    },
  );

  test(
    'denials, repeated sessions and mismatched occurrences do not infer delivery',
    () async {
      final network = _Network();
      final host = network.add('Host');
      final guest = network.add('Guest');
      for (final sessions in [
        [_session('Host'), _session('Guest', id: 'other'), _session('Guest')],
        [_session('Host'), _session('Guest', server: 'other')],
        [_session('Host'), _session('Guest', entry: 'other')],
      ]) {
        network.sessions = sessions;
        await host.setReady(true);
        expect(host.state.delivery, RoomDelivery.local);
        expect(guest.state.members, isEmpty);
      }
      network.sessions = [_session('Host'), _session('Guest')];
      network.deny = true;
      await host.setReady(true);
      expect(host.state.delivery, RoomDelivery.unavailable);
      expect(guest.state.members, isEmpty);
      expect(network.sent, isEmpty);
    },
  );

  test(
    'wrong sender, wrong address, replay, stale time and data outside allowlist are ignored',
    () async {
      final network = _Network()..forward = false;
      final host = network.add('Host');
      final guest = network.add('Guest');
      await host.react(RoomReaction.like);
      final event = network.sent.single;
      await guest.receive({...event, 'ControllingUserId': 'mismatch'});
      for (final item in [
        {'Group': 'wrong'},
        {'Entry': 'wrong'},
        {'From': 'other'},
        {'To': 'other'},
        {'Sent': '1'},
        {'Reaction': 'arbitrary text'},
        {'Policy': '8'},
        {'Ready': 'arbitrary'},
      ]) {
        await guest.receive({
          ...event,
          'Arguments': {...event['Arguments'] as Map, ...item},
        });
      }
      expect(guest.state.members, isEmpty);
      await guest.receive(event);
      final reaction = guest.state.reaction;
      expect(reaction?.from, 'Host');
      await guest.receive(event);
      expect(guest.state.reaction, reaction);
      network.time = _now.add(const Duration(seconds: 20));
      await guest.receive({
        ...event,
        'Arguments': {
          ...event['Arguments'] as Map,
          'Sent': (_now.microsecondsSinceEpoch + 1).toString(),
          'Reaction': 'wow',
        },
      });
      expect(guest.state.reaction, reaction);
    },
  );

  test(
    'leave during session lookup suppresses old delivery and clears room data',
    () async {
      final network = _Network()..hold = Completer();
      final guest = network.add('Guest');
      final outgoing = guest.setReady(true);
      guest.update(const SyncPlayControllerState());
      network.hold!.complete();
      await outgoing;
      expect(network.sent, isEmpty);
      expect(guest.state.ready, isNull);
      expect(guest.state.members, isEmpty);
    },
  );

  for (final isHost in [true, false]) {
    testWidgets('compact room panel provides member actions, host=$isHost', (
      tester,
    ) async {
      late _UI notifier;
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            userProvider.overrideWith(_User.new),
            syncPlayProvider.overrideWith((ref) => notifier = _UI(ref, isHost)),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: SyncPlayActivityPanel()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('syncplay-ready')));
      expect(notifier.marked, isTrue);
      await tester.tap(find.byKey(const ValueKey('syncplay-react-heart')));
      expect(notifier.reaction, RoomReaction.heart);
      expect(
        find.text('Member permissions'),
        isHost ? findsOneWidget : findsNothing,
      );
      if (isHost) {
        await tester.ensureVisible(find.text('Seek'));
        await tester.tap(find.text('Seek'));
        expect(notifier.rules?.allows(RoomPermission.seek), isFalse);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
