import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/tv_playback_model.dart';
import 'package:jms/models/settings/arguments_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/models/video_stream_model.dart';
import 'package:jms/profiles/default_profile.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/playback_diagnostics.dart';
import 'package:jms/services/playback_reporting_scope.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';

import 'support/playback_test_ref.dart';

class _PausedPlayer extends Fake implements MediaControlsWrapper {
  var pauses = 0;
  @override
  int playbackStopEpoch = 0;
  final opened = <String>[];
  bool Function()? latest;
  bool accept = true;

  @override
  bool get syncPlayActive => false;

  @override
  Future<void> dispose() async {}

  @override
  Future<void> pause() async {
    pauses++;
  }
}

class _PausedPlayerNotifier extends VideoPlayerNotifier {
  _PausedPlayerNotifier(super.ref, _PausedPlayer player) {
    state = player;
  }

  @override
  Future<bool> loadPlaybackItem(
    PlaybackModel model,
    Duration startPosition, {
    bool playWhenReady = true,
    bool Function()? isCurrent,
    PlaybackAttemptRef? diagnosticAttempt,
  }) async {
    final player = state as _PausedPlayer;
    player.latest = isCurrent;
    if (isCurrent?.call() == false || !player.accept) return false;
    player.opened.add(model.item.id);
    return true;
  }
}

class _NoOfflineItem extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoOfflineItem() : super(SyncSettingsModel());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;
}

class _Channel extends Fake implements ChannelModel {
  @override
  String get id => 'synthetic-channel';
}

class _TvModel extends Fake implements TvPlaybackModel {
  _TvModel({this.native = true});

  final bool native;

  @override
  PlaybackReportingScope? get reportingScope => null;

  @override
  bool get serverManagedQueue => false;

  @override
  bool get isNativePlayerBackend => native;

  @override
  ItemBaseModel get item => throw StateError('Generic VOD reload path entered');
}

class _RejectedPlaybackRequest extends PlaybackModelHelper {
  const _RejectedPlaybackRequest({required super.ref, this.prepare});
  final Future<PlaybackModel?> Function(ItemBaseModel)? prepare;

  @override
  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
    PlaybackAttemptRef? diagnosticAttempt,
  }) async => prepare?.call(item!);
}

ProfileCondition? rangeCondition(DeviceProfile profile) {
  final ranges = (profile.codecProfiles ?? const <CodecProfile>[])
      .where((codec) => codec.type == CodecType.video)
      .expand((codec) => codec.conditions ?? const <ProfileCondition>[])
      .where((condition) => condition.property == ProfileConditionValue.videorangetype);
  return ranges.isEmpty ? null : ranges.single;
}

void main() {
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    leanBackMode = false;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    leanBackMode = false;
  });

  test('Native advertises required SDR range while MPV and MDK keep their profiles', () {
    final native = rangeCondition(defaultProfile(PlayerOptions.nativePlayer));
    expect(native?.value, 'SDR');
    expect(native?.isRequired, isTrue);
    expect(rangeCondition(defaultProfile(PlayerOptions.libMPV)), isNull);
    expect(rangeCondition(defaultProfile(PlayerOptions.libMDK)), isNull);
  });

  test('Native profile is selected before any backend initialization', () {
    final container = ProviderContainer(overrides: [
      videoPlayerProvider.overrideWith((ref) => throw StateError('Profile lookup must not initialize a backend')),
    ]);
    addTearDown(container.dispose);
    container.read(videoPlayerSettingsProvider.notifier).applyRestoredSettings(
          VideoPlayerSettingsModel(playerOptions: PlayerOptions.nativePlayer),
        );
    expect(rangeCondition(container.read(videoProfileProvider))?.value, 'SDR');
  });

  test('profile follows a switch from Native back to MPV without constructing a player', () async {
    final container = ProviderContainer(overrides: [
      videoPlayerProvider.overrideWith((ref) => throw StateError('Profile lookup must not initialize a backend')),
    ]);
    addTearDown(container.dispose);
    final settings = container.read(videoPlayerSettingsProvider.notifier);
    settings.applyRestoredSettings(VideoPlayerSettingsModel(playerOptions: PlayerOptions.nativePlayer));
    final subscription = container.listen(videoProfileProvider, (_, _) {});
    addTearDown(subscription.close);
    expect(rangeCondition(container.read(videoProfileProvider))?.value, 'SDR');
    settings.applyRestoredSettings(VideoPlayerSettingsModel(playerOptions: PlayerOptions.libMPV));
    await container.pump();
    expect(rangeCondition(container.read(videoProfileProvider)), isNull);
  });

  test('Native TV sends its negotiated profile; MPV TV retains the existing null profile', () {
    final native = defaultProfile(PlayerOptions.nativePlayer);
    final request = PlaybackInfoDto(
      deviceProfile: playbackDeviceProfile(profile: native, player: PlayerOptions.nativePlayer, liveTv: true),
    );
    expect(rangeCondition(request.deviceProfile!)?.value, 'SDR');
    expect(
      playbackDeviceProfile(profile: defaultProfile(PlayerOptions.libMPV), player: PlayerOptions.libMPV, liveTv: true),
      isNull,
    );
    expect(
      playbackDeviceProfile(profile: native, player: PlayerOptions.nativePlayer, liveTv: false),
      same(native),
    );
  });

  test('Native TV fails closed when server rejects direct playback even with a transcode URL', () {
    const source = MediaSourceInfo(
      supportsDirectPlay: false,
      supportsDirectStream: false,
      supportsTranscoding: true,
      transcodingUrl: 'Videos/synthetic/master.m3u8',
      mediaStreams: [MediaStream(type: MediaStreamType.video, videoRangeType: VideoRangeType.hdr10)],
    );
    expect(nativeTvServerAllowsDirectPlayback(nativePlayer: true, liveTv: true, source: source), isFalse);
    expect(source.mediaStreams!.single.videoRangeType, VideoRangeType.hdr10);
    expect(source.transcodingUrl, 'Videos/synthetic/master.m3u8');
  });

  test('Native TV also rejects unknown server direct permission', () {
    expect(
      nativeTvServerAllowsDirectPlayback(nativePlayer: true, liveTv: true, source: const MediaSourceInfo()),
      isFalse,
    );
  });

  test('either server direct permission allows the existing Native TV path', () {
    for (final source in [
      const MediaSourceInfo(supportsDirectPlay: true),
      const MediaSourceInfo(supportsDirectStream: true),
    ]) {
      expect(nativeTvServerAllowsDirectPlayback(nativePlayer: true, liveTv: true, source: source), isTrue);
    }
  });

  test('MPV TV and non-TV negotiation are unaffected by the Native TV guard', () {
    const source = MediaSourceInfo(supportsDirectPlay: false, supportsDirectStream: false);
    expect(nativeTvServerAllowsDirectPlayback(nativePlayer: false, liveTv: true, source: source), isTrue);
    expect(nativeTvServerAllowsDirectPlayback(nativePlayer: true, liveTv: false, source: source), isTrue);
  });

  group('manual playback preparation', () {
    late _PausedPlayer player;
    late ProviderContainer scope;
    late _RejectedPlaybackRequest helper;
    final pending = <String, Completer<PlaybackModel?>>{};
    ChannelModel station(String id) => ChannelModel.fromBaseDto(BaseItemDto(id: id), null);
    PlaybackModel ready(String id) => TvPlaybackModel(channel: station(id), item: station(id));

    setUp(() {
      player = _PausedPlayer();
      scope = ProviderContainer.test(
        overrides: [
          videoPlayerProvider.overrideWith((ref) => _PausedPlayerNotifier(ref, player)),
          syncProvider.overrideWith((ref) => _NoOfflineItem()),
        ],
      );
      pending.clear();
      helper = _RejectedPlaybackRequest(
        ref: playbackTestRef(scope),
        prepare: (item) {
          final gate = Completer<PlaybackModel?>();
          pending[item.id] = gate;
          return gate.future;
        },
      );
    });

    for (final nextIsQueue in [false, true]) {
      test('latest choice wins even when the earlier server answers last, queue=$nextIsQueue', () async {
        final first = helper.loadTVChannel(station('a'));
        final Future<void> last = nextIsQueue ? helper.loadNewVideo(station('b')) : helper.loadTVChannel(station('b'));
        pending['b']!.complete(ready('b'));
        await last;
        pending['a']!.complete(ready('a'));
        await first;
        expect(player.opened, ['b']);
      });
    }

    test('a cancelled selection never clears the next selection spinner', () async {
      final first = helper.loadTVChannel(station('lost'));
      final next = helper.loadTVChannel(station('fresh'));
      pending['lost']!.complete(null);
      await first;
      expect(scope.read(mediaPlaybackProvider).buffering, isTrue);
      pending['fresh']!.complete(ready('fresh'));
      await next;
      expect(player.opened, ['fresh']);
    });

    test('stop during preparation cannot reopen a channel', () async {
      final job = helper.loadTVChannel(station('old'));
      player.playbackStopEpoch++;
      pending['old']!.complete(ready('old'));
      await job;
      expect(player.opened, isEmpty);
    });

    test('a new choice invalidates a tune already passed to the renderer', () async {
      final job = helper.loadTVChannel(station('old'));
      pending['old']!.complete(ready('old'));
      await job;
      final guard = player.latest;
      final next = helper.loadTVChannel(station('fresh'));
      pending['fresh']!.complete(ready('fresh'));
      await next;
      expect(guard?.call(), isFalse);
      expect(player.latest?.call(), isTrue);
    });

    test('renderer rejection clears buffering for its own selection', () async {
      player.accept = false;
      final job = helper.loadTVChannel(station('rejected'));
      pending['rejected']!.complete(ready('rejected'));
      await job;
      expect(scope.read(mediaPlaybackProvider).buffering, isFalse);
    });
  });

  test('rejected TV request clears buffering without loading another player', () async {
    final player = _PausedPlayer();
    final container = ProviderContainer.test(overrides: [
      videoPlayerProvider.overrideWith((ref) => _PausedPlayerNotifier(ref, player)),
      syncProvider.overrideWith((ref) => _NoOfflineItem()),
    ]);

    await _RejectedPlaybackRequest(ref: playbackTestRef(container)).loadTVChannel(_Channel());

    expect(player.pauses, 1);
    expect(container.read(mediaPlaybackProvider).buffering, isFalse);
  });

  test('unavailable queue item clears buffering without loading another player', () async {
    final player = _PausedPlayer();
    final container = ProviderContainer.test(overrides: [
      videoPlayerProvider.overrideWith((ref) => _PausedPlayerNotifier(ref, player)),
      syncProvider.overrideWith((ref) => _NoOfflineItem()),
    ]);

    final model = await _RejectedPlaybackRequest(ref: playbackTestRef(container)).loadNewVideo(_Channel());

    expect(model, isNull);
    expect(player.pauses, 1);
    expect(container.read(mediaPlaybackProvider).buffering, isFalse);
  });

  test('Native TV local track changes do not enter generic VOD renegotiation', () async {
    final container = ProviderContainer.test(overrides: [
      videoPlayerSettingsProvider.overrideWith((ref) =>
          VideoPlayerSettingsProviderNotifier(ref)..applyRestoredSettings(
              VideoPlayerSettingsModel(playerOptions: PlayerOptions.libMPV))),
    ]);

    await PlaybackModelHelper(ref: playbackTestRef(container)).shouldReload(_TvModel());
  });

  test('MPV TV keeps its existing reload path even after settings change to Native', () async {
    final container = ProviderContainer.test(overrides: [
      videoPlayerSettingsProvider.overrideWith((ref) =>
          VideoPlayerSettingsProviderNotifier(ref)..applyRestoredSettings(
              VideoPlayerSettingsModel(playerOptions: PlayerOptions.nativePlayer))),
    ]);

    await expectLater(
      PlaybackModelHelper(ref: playbackTestRef(container)).shouldReload(_TvModel(native: false)),
      throwsA(isA<StateError>().having((error) => error.message, 'message', 'Generic VOD reload path entered')),
    );
  });
}
