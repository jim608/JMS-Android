import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:jms/services/jellyfin_session_socket.dart';
import 'package:jms/services/remote_control/remote_control_controller.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/services/remote_control/remote_control_protocol.dart';
import 'package:jms/services/remote_control/remote_control_transport.dart';
import 'package:jms/util/bitrate_helper.dart';

import 'remote_control_transport_test.dart' as fixture;

const _binding = RemotePlaybackBinding(
  itemId: fixture.itemId,
  mediaSourceId: 'version-one',
  playbackId: 'jms-remote-occurrence-one',
);
const _phone = '44444444444444444444444444444444';
const _settings = RemoteSettings(
  audioIndex: 1,
  subtitleIndex: 8,
  offset: Duration(milliseconds: -100),
  audioSupported: true,
  quality: Bitrate.b8Mbps,
  options: [Bitrate.original, Bitrate.auto, Bitrate.b8Mbps],
);

class _Socket implements JellyfinSessionSocket {
  final events = StreamController<Object?>.broadcast(sync: true);
  @override
  Future<void> get ready async {}
  @override
  Stream<Object?> get messages => events.stream;
  @override
  void send(String message) {}
  @override
  Future<void> close() => events.close();
}

Map<String, dynamic> _message(RemoteAction action) =>
    RemoteControlProtocol.encode(
      userId: fixture.userId,
      sessionId: fixture.targetId,
      binding: _binding,
      action: action,
      controllerId: _phone,
      requestId: 'unique',
      sequence: 1,
      now: fixture.clock,
    ).toJson();

RemoteControlCommand? _parse(Map message) => RemoteControlProtocol.parse(
  message,
  userId: fixture.userId,
  sessionId: fixture.targetId,
  binding: _binding,
  now: fixture.clock,
);

void main() {
  test('audio, track-bound timing and fixed bitrate limits round trip', () {
    for (final action in const [
      RemoteAction.audio(1),
      RemoteAction.subtitleOffset(
        Duration(milliseconds: -100),
        subtitleIndex: 8,
      ),
      RemoteAction.quality(Bitrate.original),
      RemoteAction.quality(Bitrate.auto),
      RemoteAction.quality(Bitrate.b8Mbps),
    ]) {
      final msg = _message(action);
      expect(_parse(msg)?.action, action);
      expect(_parse({...msg, 'ControllingUserId': 'other'}), isNull);
      expect(
        _parse({
          ...msg,
          'Arguments': {
            ...msg['Arguments'] as Map,
            'JmsPlaybackId': 'jms-remote-repeat',
          },
        }),
        isNull,
      );
      expect(
        _parse({
          ...msg,
          'Arguments': {...msg['Arguments'] as Map, 'Extra': 'bad'},
        }),
        isNull,
      );
    }
    for (final action in const [
      RemoteAction.audio(-1),
      RemoteAction.subtitleOffset(Duration.zero),
      RemoteAction.subtitleOffset(
        Duration(milliseconds: -60001),
        subtitleIndex: 8,
      ),
    ]) {
      expect(() => _message(action), throwsArgumentError);
    }
    final msg = _message(const RemoteAction.quality(Bitrate.auto));
    expect(
      _parse({
        ...msg,
        'Arguments': {...msg['Arguments'] as Map, 'Bitrate': '123'},
      }),
      isNull,
    );
  });

  test(
    'specific session, account, challenge, occurrence and TTL required for a readback',
    () {
      final msg = RemoteControlProtocol.settingsMessage(
        userId: fixture.userId,
        sessionId: _phone,
        binding: _binding,
        originSessionId: fixture.targetId,
        sequence: 1,
        requestId: 'abc',
        now: fixture.clock,
        response: _settings,
      ).toJson();
      RemoteSettings? read({
        String id = 'abc',
        String sender = fixture.targetId,
        int elapsed = 0,
        String user = fixture.userId,
        RemotePlaybackBinding binding = _binding,
      }) => RemoteControlProtocol.parseSettings(
        jsonEncode({'MessageType': 'GeneralCommand', 'Data': msg}),
        userId: user,
        sessionId: _phone,
        binding: binding,
        originSessionId: sender,
        sequence: 1,
        requestId: id,
        now: fixture.clock.add(Duration(seconds: elapsed)),
      );
      expect(read()?.quality, Bitrate.b8Mbps);
      expect(read()?.offset, _settings.offset);
      expect(read(id: 'replayed'), isNull);
      expect(read(sender: 'other'), isNull);
      expect(read(user: 'other'), isNull);
      expect(read(elapsed: 5), isNull);
      expect(
        read(
          binding: const RemotePlaybackBinding(
            itemId: fixture.itemId,
            mediaSourceId: 'version-one',
            playbackId: 'jms-remote-another',
          ),
        ),
        isNull,
      );
    },
  );

  test(
    'readback request is never redirected to another account or ambiguous device',
    () async {
      var user = 'not-mine';
      final server = fixture.Fixture(
        handler: (r) async => r.method == 'GET'
            ? fixture.jsonBody([
                fixture.session({'Id': _phone, 'DeviceId': 'phone'}),
                fixture.session({'UserId': user}),
              ])
            : http.Response('', 204),
      );
      final api = server.transport;
      addTearDown(api.close);
      final request = RemoteSettingsRequest(
        fixture.targetId,
        'q',
        1,
        fixture.clock.add(const Duration(seconds: 3)),
      );
      await api.replySettings(
        request,
        _binding,
        () async => _settings,
        () => true,
      );
      expect(server.posts, isEmpty);
      user = fixture.userId;
      await api.replySettings(
        request,
        _binding,
        () async => _settings,
        () => false,
      );
      expect(server.posts, isEmpty);
      await api.replySettings(
        request,
        _binding,
        () async => _settings,
        () => true,
      );
      expect(server.posts, hasLength(1));
    },
  );

  test(
    'fresh progress and matching settings needed to confirm commands',
    () async {
      final socket = _Socket();
      var tick = 0;
      var report = const RemoteSettings(
        audioIndex: 2,
        subtitleIndex: 8,
        audioSupported: true,
        options: [Bitrate.original, Bitrate.b8Mbps],
        quality: Bitrate.original,
        offset: Duration.zero,
      );
      final server = fixture.Fixture(
        handler: (r) async {
          if (r.url.path.endsWith('/Sessions')) {
            return fixture.jsonBody([
              fixture.session({'Id': _phone, 'DeviceId': 'phone'}),
              fixture.session({
                'SupportedCommands': [
                  'PlayState',
                  'SetSubtitleStreamIndex',
                  'SetAudioStreamIndex',
                  'SetMaxStreamingBitrate',
                ],
                'LastPlaybackCheckIn': fixture.clock
                    .add(Duration(seconds: tick))
                    .toIso8601String(),
              }),
            ]);
          }
          if (r.url.path.endsWith('/Items')) {
            return fixture.jsonBody(fixture.metadata());
          }
          final query = RemoteControlProtocol.parseSettingsRequest(
            jsonDecode(r.body),
            userId: fixture.userId,
            sessionId: fixture.targetId,
            binding: _binding,
            now: fixture.clock,
          );
          if (query != null) {
            socket.events.add(
              RemoteControlProtocol.settingsMessage(
                userId: fixture.userId,
                sessionId: _phone,
                binding: _binding,
                originSessionId: fixture.targetId,
                requestId: query.requestId,
                sequence: query.sequence,
                now: fixture.clock,
                response: report,
              ).toJson(),
            );
          }
          return http.Response('', 204);
        },
      );
      final transport = RemoteControlTransport(
        api: server.api,
        userId: fixture.userId,
        deviceId: 'phone',
        serverId: 'server-one',
        client: 'JMS',
        openStatusSocket: () => socket,
        now: () => fixture.clock,
      );
      final controller = RemoteControlController(
        api: transport,
        now: () => fixture.clock,
      );
      addTearDown(() async {
        await controller.close();
        await transport.close();
      });
      await controller.start();
      await controller.select(controller.state.targets.single);
      await fixture.flushWrites();
      expect(controller.state.audioTracks.single.index, 1);
      expect(controller.state.target?.supportsQuality, isTrue);
      expect(controller.state.target?.supportsSubtitleOffset, isTrue);
      await expectLater(
        transport.send(controller.state.target!, const RemoteAction.audio(16)),
        throwsA(fixture.failure(RemoteFailureCode.invalidAction)),
      );
      for (final action in const [
        RemoteAction.audio(1),
        RemoteAction.quality(Bitrate.b8Mbps),
        RemoteAction.subtitleOffset(Duration(milliseconds: -100)),
      ]) {
        await controller.dispatch(action);
        await fixture.flushWrites();
        expect(controller.state.status, RemoteCommandStatus.accepted);
        tick++;
        await controller.refresh();
        await fixture.flushWrites();
        expect(controller.state.status, RemoteCommandStatus.accepted);
        final old = report;
        report = _settings;
        await controller.refresh();
        await fixture.flushWrites();
        expect(controller.state.status, RemoteCommandStatus.confirmed);
        report = old;
        await controller.refresh();
        await fixture.flushWrites();
      }
      await transport.close();
      expect(socket.events.isClosed, isTrue);
    },
  );
}
