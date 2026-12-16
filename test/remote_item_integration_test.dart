@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/services/jellyfin_session_socket.dart';
import 'package:jms/services/remote_control/remote_control_controller.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/services/remote_control/remote_control_protocol.dart';
import 'package:jms/services/remote_control/remote_control_transport.dart';
import 'package:jms/services/remote_control/remote_receiver.dart';

const movie = '11111111111111111111111111111111';
const episode = '22222222222222222222222222222222';
const session = '33333333333333333333333333333333';
const account = '44444444444444444444444444444444';

class _Player implements RemotePlaybackPort {
  @override
  bool blockedBySyncPlay = false;
  String? item;
  int occurrence = 0;
  int ticks = 0;
  bool paused = false;
  @override
  RemotePlaybackSnapshot? get snapshot => item == null
      ? null
      : RemotePlaybackSnapshot(
          binding: RemotePlaybackBinding(
            itemId: item!,
            mediaSourceId: 'main',
            playbackId: 'jms-remote-$occurrence',
          ),
          positionTicks: ticks,
          durationTicks: 6000000000,
          paused: paused,
          canSeek: true,
        );

  @override
  Future<void> pause(RemotePlaybackBinding binding) async => paused = true;
  @override
  Future<void> play(RemotePlaybackBinding binding) async => paused = false;
  @override
  Future<void> seek(Duration position, RemotePlaybackBinding binding) async =>
      ticks = position.inMicroseconds * 10;
  @override
  Future<void> setSubtitle(int index, RemotePlaybackBinding binding) async =>
      fail('Native receiver does not advertise subtitles');
}

class _ReceiverApi implements RemoteReceiverApi {
  _ReceiverApi(this.api);
  final RemoteControlTransport api;
  @override
  Future<String?> ownSessionId() => api.ownSessionId();
  @override
  Future<void> capabilities(bool enabled) => api.capabilities(enabled);
  @override
  Future<void> report(dto.PlaybackProgressInfo report) => api.report(report);
}

/// Real HTTP + WebSocket clients, simulated Jellyfin session and renderer.
class _Pair {
  final player = _Player();
  final commands = <Map<String, dynamic>>[];
  final tv = <String, dynamic>{
    'Id': session,
    'DeviceId': 'tv',
    'UserId': account,
    'ServerId': 'server',
    'DeviceName': 'TV',
    'Client': 'JMS',
    'IsActive': true,
  };
  final firstLoad = Completer<void>();
  late final HttpServer server;
  late final WebSocket socket;
  late final RemoteControlTransport phoneApi;
  late final RemoteControlTransport tvApi;
  late final RemoteControlController sender;
  late final RemoteReceiverController receiver;
  late final StreamSubscription<HttpRequest> requests;
  bool active = true;
  int received = 0;
  int announcements = 0;
  bool foreground = true;
  bool deliver = true;

  Future<void> start({
    Duration timeout = const Duration(seconds: 8),
    Duration tick = const Duration(seconds: 2),
  }) async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    requests = server.listen(_handle);
    final uri = Uri.parse('http://127.0.0.1:${server.port}');
    RemoteControlTransport api(String device) => RemoteControlTransport(
      api: dto.JellyfinOpenApi.create(baseUrl: uri),
      deviceId: device,
      userId: account,
      client: 'JMS',
      serverId: 'server',
      canOpenItems: device == 'tv',
      supportsSubtitles: false,
    );
    phoneApi = api('phone');
    tvApi = api('tv');
    sender = RemoteControlController(
      api: phoneApi,
      openTimeout: timeout,
      pollInterval: const Duration(seconds: 30),
    );
    receiver = RemoteReceiverController(
      api: _ReceiverApi(tvApi),
      currentUserId: account,
      socketFactory: capturedJellyfinSessionSocketFactory(null),
      socketUri: uri.replace(scheme: 'ws', path: '/socket'),
      player: player,
      isCurrent: () => active,
      canOpenItem: () => foreground,
      progressInterval: tick,
      keepAliveInterval: tick * 2,
      onOpenItem: (id, position, current, canReplace) async {
        received++;
        await firstLoad.future;
        if (!current() || !canReplace()) return;
        player
          ..item = id
          ..ticks = position.inMicroseconds * 10
          ..paused = false;
        player.occurrence++;
      },
    );
    addTearDown(close);
    await receiver.enable();
    await until(() => tv['SupportsRemoteControl'] == true);
    await sender.start();
  }

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path == '/socket') {
      socket = await WebSocketTransformer.upgrade(request);
      unawaited(socket.drain<void>());
      return;
    }
    final response = request.response;
    if (request.method == 'GET' && request.uri.path == '/Sessions') {
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode([
          {...tv, 'LastActivityDate': DateTime.now().toUtc().toIso8601String()},
        ]),
      );
    } else {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      switch (request.uri.path) {
        case '/Sessions/Capabilities/Full':
          announcements++;
          tv.addAll(body);
          tv['SupportsRemoteControl'] = body['SupportsMediaControl'];
        case '/Sessions/$session/Command':
          commands.add(body);
          if (deliver) forward(body);
        case '/Sessions/Playing/Progress':
          tv.addAll({
            'NowPlayingItem': {
              'Id': body['ItemId'],
              'RunTimeTicks': 6000000000,
            },
            'PlaylistItemId': body['PlaylistItemId'],
            'PlayState': body,
            'LastPlaybackCheckIn': DateTime.now().toUtc().toIso8601String(),
          });
        default:
          fail('Unexpected API call ${request.uri.path}');
      }
      response.statusCode = 204;
    }
    await response.close();
  }

  void forward(Map<String, dynamic> body) =>
      socket.add(jsonEncode({'MessageType': 'GeneralCommand', 'Data': body}));

  Future<void> until(bool Function() done) async {
    final watch = Stopwatch()..start();
    while (!done() && watch.elapsed < const Duration(seconds: 3)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  Future<void> confirm() async {
    for (
      var n = 0;
      n < 60 && sender.state.status != RemoteCommandStatus.confirmed;
      n++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
      await sender.refresh();
    }
    expect(sender.state.status, RemoteCommandStatus.confirmed);
  }

  Future<void> close() async {
    if (!firstLoad.isCompleted) firstLoad.complete();
    await sender.close();
    await receiver.close();
    await phoneApi.close();
    await tvApi.close();
    await socket.close();
    await requests.cancel();
    await server.close(force: true);
  }
}

void main() {
  test(
    'idle opt-in stays discoverable and follows foreground and room state',
    () async {
      final p = _Pair();
      await p.start(tick: const Duration(milliseconds: 40));
      await p.until(() => p.announcements >= 2);
      expect(p.tv['SupportsRemoteControl'], isTrue);
      p.foreground = false;
      await p.until(() => p.tv['SupportsRemoteControl'] == false);
      p.player.blockedBySyncPlay = true;
      p.foreground = true;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await p.sender.refresh();
      expect(p.sender.state.targets, isEmpty);
      p.player.blockedBySyncPlay = false;
      await p.until(() => p.tv['SupportsRemoteControl'] == true);
      await p.sender.refresh();
      expect(p.sender.state.targets.single.canOpenItem, isTrue);
      expect(p.commands, isEmpty);
    },
  );

  test(
    'idle TV opens at offset, confirms a fresh binding, accepts control and swaps episode',
    () async {
      final p = _Pair();
      await p.start();
      final target = p.sender.state.targets.single;
      expect(target.canOpenItem, isTrue);
      expect(target.canControl, isFalse);
      expect(target.supportsSubtitles, isFalse);
      await p.sender.openItem(target, movie, const Duration(seconds: 25));
      await p.until(() => p.received == 1);
      expect(p.sender.state.status, RemoteCommandStatus.accepted);
      expect(p.sender.state.canControl, isFalse);
      await p.sender.dispatch(const RemoteAction.play());
      await p.sender.openItem(target, episode, Duration.zero);
      p.forward(p.commands.single);
      expect(p.commands, hasLength(1));
      p.firstLoad.complete();
      await p.confirm();
      expect(p.player.occurrence, 1);
      expect(p.sender.state.target!.binding!.itemId, movie);
      expect(p.sender.state.target!.positionTicks, 250000000);
      expect(p.sender.state.canControl, isTrue);
      await p.sender.dispatch(const RemoteAction.pause());
      await p.confirm();
      expect(p.player.paused, isTrue);
      await p.sender.dispatch(const RemoteAction.seek(Duration(seconds: 90)));
      await p.confirm();
      expect(p.player.ticks, 900000000);
      await p.sender.dispatch(const RemoteAction.play());
      await p.confirm();
      expect(p.player.paused, isFalse);
      await p.sender.openItem(p.sender.state.target!, episode, Duration.zero);
      await p.confirm();
      expect(p.player.item, episode);
      expect(p.player.ticks, 0);
      expect(p.player.occurrence, 2);
      expect(p.sender.state.target!.binding!.itemId, episode);
      expect(p.commands.map((c) => c['Name']), [
        'Play',
        'PlayState',
        'PlayState',
        'PlayState',
        'Play',
      ]);
    },
  );

  test(
    'server acceptance, old reports, wrong items and paused preload cannot transfer control',
    () async {
      final p = _Pair();
      await p.start(timeout: const Duration(seconds: 1));
      p.deliver = false;
      await p.sender.openItem(
        p.sender.state.targets.single,
        movie,
        Duration.zero,
      );
      await p.until(() => p.commands.isNotEmpty);
      for (final entry in [
        (movie, false, -60),
        (episode, false, 0),
        (movie, true, 0),
      ]) {
        p.tv.addAll({
          'NowPlayingItem': {'Id': entry.$1},
          'PlaylistItemId': 'jms-remote-other',
          'PlayState': {'MediaSourceId': 'main', 'IsPaused': entry.$2},
          'LastPlaybackCheckIn': DateTime.now()
              .toUtc()
              .add(Duration(seconds: entry.$3))
              .toIso8601String(),
        });
        await p.sender.refresh();
        expect(p.sender.state.canControl, isFalse);
      }
      await p.until(() => p.sender.state.status == RemoteCommandStatus.unknown);
      expect(p.sender.state.target, isNull);
      expect(p.commands, hasLength(1));
    },
  );

  test('reject new playback if target changed during the chooser', () async {
    final p = _Pair();
    await p.start();
    p.tv.addAll({
      'NowPlayingItem': {'Id': episode},
      'PlaylistItemId': 'jms-remote-existing',
      'PlayState': {'MediaSourceId': 'main', 'IsPaused': false},
    });
    await p.sender.openItem(
      p.sender.state.targets.single,
      movie,
      Duration.zero,
    );
    expect(p.sender.state.failure?.code, RemoteFailureCode.stale);
    expect(p.commands, isEmpty);
  });

  for (final event in ['opt out', 'sync', 'account', 'local playback']) {
    test('revoke pending item lookup on $event', () async {
      final p = _Pair();
      await p.start();
      await p.sender.openItem(
        p.sender.state.targets.single,
        movie,
        Duration.zero,
      );
      await p.until(() => p.received == 1);
      switch (event) {
        case 'opt out':
          await p.receiver.disable();
        case 'sync':
          p.player.blockedBySyncPlay = true;
        case 'account':
          p.active = false;
        case 'local playback':
          p.player.item = episode;
      }
      p.firstLoad.complete();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(p.player.occurrence, 0);
      expect(p.player.item, isNot(movie));
    });
  }

  test(
    'only accept ID, current target, owner, expiry and exact old binding',
    () {
      final now = DateTime.now().toUtc();
      final body = RemoteControlProtocol.encodeOpen(
        userId: account,
        sessionId: session,
        binding: null,
        itemId: movie,
        position: Duration.zero,
        controllerId: 'phone',
        requestId: 'one',
        sequence: 1,
        now: now,
      ).toJson();
      final args = body['Arguments'] as Map;
      RemoteOpenCommand? parse(Map input, {RemotePlaybackBinding? previous}) =>
          RemoteControlProtocol.parseOpen(
            input,
            userId: account,
            sessionId: session,
            binding: previous,
            now: now,
          );
      final accepted = parse(body)!;
      final guard = RemoteCommandGuard();
      expect(guard.accept(accepted), isTrue);
      expect(guard.accept(accepted), isFalse);
      expect(parse({...body, 'ControllingUserId': 'other'}), isNull);
      expect(
        parse(
          body,
          previous: const RemotePlaybackBinding(
            itemId: movie,
            mediaSourceId: 'main',
            playbackId: 'jms-remote-play',
          ),
        ),
        isNull,
      );
      for (final change in [
        {'JmsTargetSessionId': 'wrong'},
        {'StartPositionTicks': '-1'},
        {'JmsExpiresAt': now.toIso8601String()},
        {'JmsOpenItemId': 'https://invalid.example/'},
        {'Url': 'external'},
      ]) {
        expect(
          parse({
            ...body,
            'Arguments': {...args, ...change},
          }),
          isNull,
        );
      }
    },
  );
}
