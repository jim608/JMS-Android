import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/models/settings/arguments_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/src/video_player_helper.g.dart';
import 'package:jms/wrappers/players/native_player.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const video = 'dev.flutter.pigeon.nl_jknaapen_fladder.video';
  final calls = <(String, Object?)>[];
  Completer<void>? opening;
  late NativePlayer player;

  Future<void> callback(String method, Object value) async {
    const codec = VideoPlayerListenerCallback.pigeonChannelCodec;
    await messenger.handlePlatformMessage(
      '$video.VideoPlayerListenerCallback.$method',
      codec.encodeMessage([value]),
      (data) => expect(codec.decodeMessage(data), isEmpty),
    );
  }

  Future<void> state({
    bool? wanted = true,
    bool playing = true,
    bool failed = false,
    bool completed = false,
    int position = 7654,
    int duration = 40000,
  }) => callback(
    'onPlaybackStateChanged',
    PlaybackState(
      position: position,
      buffered: 18000,
      duration: duration,
      playing: playing && wanted == true,
      buffering: !playing,
      completed: completed,
      failed: failed,
      playWhenReady: wanted,
    ),
  );

  setUp(() async {
    final previous = leanBackMode;
    final started = nativeActivityStarted;
    addTearDown(() {
      leanBackMode = previous;
      nativeActivityStarted = started;
      VideoPlayerListenerCallback.setUp(null);
    });
    leanBackMode = false;
    nativeActivityStarted = true;
    calls.clear();
    opening = null;
    for (final action in ['open', 'play', 'pause', 'seekTo', 'stop']) {
      final channel = BasicMessageChannel<Object?>(
        '$video.VideoPlayerApi.$action',
        VideoPlayerApi.pigeonChannelCodec,
      );
      messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
        calls.add((action, message));
        if (action == 'open') await opening?.future;
        return [action == 'open' ? true : null];
      });
      addTearDown(
        () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
      );
    }
    player = NativePlayer();
    await player.init(VideoPlayerSettingsModel());
  });

  test(
    'play intent while buffering cannot confirm a new Android title or resume',
    () async {
      await callback('onActivityForegroundChanged', true);
      await player.loadVideo('fixture', true);
      await state(playing: false);
      expect(player.remoteState, isNull);
      await state();
      expect(player.remoteState?.paused, isFalse);
      await state(playing: false);
      expect(player.remoteState?.paused, isFalse);
      await state(playing: false, wanted: false);
      expect(player.remoteState?.paused, isTrue);
      await state(playing: false);
      expect(player.remoteState?.paused, isTrue);
      await state();
      expect(player.remoteState?.paused, isFalse);
      await player.loadVideo('next', true);
      await state(playing: false);
      expect(player.remoteState, isNull);
    },
  );

  test('a late open reply cannot resume a stopped Android stream', () async {
    await callback('onActivityForegroundChanged', true);
    opening = Completer<void>();
    final pending = player.loadVideo('cancelled', true);
    await player.stop();
    opening!.complete();
    await pending;
    await state();
    expect(player.remoteState, isNull);
  });

  test(
    'Pigeon foreground and Media3 intent gate a native Android transport session',
    () async {
      await player.loadVideo('fixture', true);
      await state();
      expect(player.remoteState, isNull);
      await callback('onActivityForegroundChanged', true);
      expect(player.foreground, isTrue);
      expect(player.remoteState, (
        paused: false,
        position: const Duration(milliseconds: 7654),
        duration: const Duration(seconds: 40),
      ));
      await player.pause();
      expect(
        player.remoteState?.paused,
        isFalse,
        reason: 'A method return alone is not Media3 confirmation.',
      );
      await state(wanted: false);
      expect(player.remoteState?.paused, isTrue);
      await player.play();
      await player.seek(const Duration(milliseconds: 14230));
      expect(calls.map((call) => call.$1), ['open', 'pause', 'play', 'seekTo']);
      expect(calls.last.$2, [14230]);
      await state(position: 14230, duration: -1);
      expect(player.remoteState?.position, const Duration(milliseconds: 14230));
      expect(player.remoteState?.duration, Duration.zero);
      await callback('onActivityForegroundChanged', false);
      expect(player.remoteState, isNull);
      await callback('onActivityForegroundChanged', true);
      expect(player.remoteState, isNotNull);
      nativeActivityStarted = false;
      expect(player.remoteState, isNull);
    },
  );

  test(
    'stopped, invalid, completed and replacing streams cannot impersonate the new Android title',
    () async {
      await callback('onActivityForegroundChanged', true);
      await player.loadVideo('first', true);
      await state();
      expect(player.remoteState, isNotNull);
      for (final invalid in [
        () => state(wanted: null),
        () => state(position: -1),
        () => state(failed: true),
        () => state(completed: true),
      ]) {
        await invalid();
        expect(player.remoteState, isNull);
      }
      await player.stop();
      expect(player.foreground, isTrue);
      await state();
      expect(player.remoteState, isNull);
      opening = Completer<void>();
      final next = player.loadVideo('second', true);
      await state(position: 34000);
      opening!.complete();
      await next;
      expect(player.remoteState, isNull);
      await state(position: 900);
      expect(player.remoteState?.position, const Duration(milliseconds: 900));
    },
  );
}
