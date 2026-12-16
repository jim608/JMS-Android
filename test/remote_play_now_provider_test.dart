import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/models/video_stream_model.dart' show PlaybackType;
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart'
    show offlineStateProvider;
import 'package:jms/providers/remote_play_now_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/login/lock_screen.dart';
import 'package:jms/services/playback_diagnostics.dart';
import 'package:jms/services/playback_reporting_scope.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/wrappers/players/native_player.dart'
    show nativeActivityStarted;

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'fixture',
    id: 'user',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(
      token: 'test',
      url: 'https://fixture.invalid',
      serverId: 'server',
      deviceId: 'receiver',
    ),
  );
}

class _Api extends JellyApi {
  _Api(this.service);
  final _Service service;
  @override
  JellyService build() => service;
}

class _Service extends Fake implements JellyService {
  int status = 200;
  void Function()? onLookup;
  final requests = <String?>[];
  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({
    String? itemId,
  }) async {
    requests.add(itemId);
    onLookup?.call();
    final episode = itemId == 'episode';
    final data = BaseItemDto(
      id: itemId == 'mismatch' ? 'other' : itemId,
      locationType: LocationType.filesystem,
      mediaType: MediaType.video,
      type: episode ? BaseItemKind.episode : BaseItemKind.movie,
    );
    return Response(
      http.Response('', status),
      episode
          ? EpisodeModel.fromBaseDto(data, null)
          : MovieModel.fromBaseDto(data, null),
    );
  }
}

class _Scope extends Fake implements PlaybackReportingScope {
  @override
  bool isCurrent = false;
  @override
  bool get isOwned => true;
}

class _Models extends Fake implements PlaybackModelHelper {
  void Function()? negotiated;
  final requests = <(BuildContext?, String?, String?, Duration?)>[];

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
  }) async {
    requests.add((context, item?.id, libraryQueue?.single.id, startPosition));
    negotiated?.call();
    return DirectPlaybackModel(
      item: item!,
      media: const Media(url: 'https://fixture.invalid/media'),
      reportingScope: _Scope(),
      playbackInfo: PlaybackInfoResponse(playSessionId: 'session-${item.id}'),
      mediaStreams: MediaStreamsModel(
        versionStreams: [
          VersionStreamModel(
            name: 'stream',
            index: 0,
            id: 'source',
            defaultAudioStreamIndex: 1,
            defaultSubStreamIndex: -1,
            videoStreams: [
              VideoStreamModel.fromMediaStream(
                const MediaStream(index: 0, codec: 'avc'),
              ),
            ],
            audioStreams: [],
            subStreams: [],
          ),
        ],
      ),
    );
  }
}

class _Room extends SyncPlayNotifier {
  _Room(super.ref);
  bool joined = false;
  @override
  bool get active => joined;
  void preparing() => state = const SyncPlayViewState(preparingPlayback: true);
}

class _Backend extends Fake implements MediaControlsWrapper {
  @override
  bool syncPlayActive = false;
  @override
  PlayerOptions backend = PlayerOptions.libMPV;
  @override
  Future<void> dispose() async {}
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref, _Backend backend) {
    state = backend;
  }
  final loads = <(String, Duration, bool)>[];
  final closed = Completer<void>();
  int pushes = 0, cancelled = 0;
  void Function()? onLoad;
  PlaybackAttemptRef? attempt;
  bool accept = true;
  @override
  bool isPlaybackAttemptCurrent(PlaybackAttemptRef attempt) =>
      identical(attempt, this.attempt);
  @override
  Future<bool> loadPlaybackItem(
    PlaybackModel model,
    Duration startPosition, {
    bool playWhenReady = true,
    bool Function()? isCurrent,
    PlaybackAttemptRef? diagnosticAttempt,
  }) async {
    loads.add((model.item.id, startPosition, playWhenReady));
    attempt = diagnosticAttempt;
    ref.read(playBackModel.notifier).state = model;
    ref.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(
      state: VideoPlayerState.fullScreen,
    );
    (model.reportingScope as _Scope).isCurrent = accept;
    onLoad?.call();
    return accept && isCurrent!();
  }

  @override
  Future<void> openPlayer(BuildContext context) {
    pushes++;
    return closed.future;
  }

  @override
  Future<void> cancelPlaybackAttempt(
    PlaybackAttemptRef attempt,
    PlaybackModel model,
  ) async {
    cancelled++;
  }
}

class _Harness {
  final service = _Service();
  final backend = _Backend();
  final models = _Models();
  late final ProviderContainer c = ProviderContainer(
    overrides: [
      userProvider.overrideWith(_User.new),
      jellyApiProvider.overrideWith(() => _Api(service)),
      offlineStateProvider.overrideWithValue(false),
      playbackModelHelper.overrideWithValue(models),
      syncPlayProvider.overrideWith(_Room.new),
      videoPlayerProvider.overrideWith((ref) => _Player(ref, backend)),
    ],
  );
  late final port = c.read(remotePlayNowProvider);
  _Room get room => c.read(syncPlayProvider.notifier) as _Room;
  _Player get player => c.read(videoPlayerProvider.notifier) as _Player;
  final key = GlobalKey<NavigatorState>();
  bool current = true, replace = true;
  Future<void> mount(WidgetTester tester) async {
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(navigatorKey: key, home: const SizedBox()),
    );
    c.read(remotePlayNowNavigatorProvider).attach(key);
  }

  Future<void> open([String id = 'movie']) =>
      port.open(id, const Duration(seconds: 17), () => current, () => replace);
}

void main() {
  final rejected = throwsA(isA<RemoteControlFailure>());
  testWidgets(
    'a detached navigator or a new room revokes a pending selection',
    (tester) async {
      final h = _Harness();
      await h.mount(tester);
      final navigator = h.c.read(remotePlayNowNavigatorProvider);
      h.service.onLookup = () => navigator.detach(h.key);
      await expectLater(h.open(), rejected);
      expect(h.port.available, isFalse);
      navigator.attach(h.key);
      h.service.onLookup = null;
      h.models.negotiated = () => h.room.preparing();
      await expectLater(h.open(), rejected);
      expect(h.player.loads, isEmpty);
    },
  );
  testWidgets(
    'idle receiver opens movie at requested position and reuses full-screen route for episode',
    (tester) async {
      final h = _Harness();
      await h.mount(tester);
      expect(h.port.available, isTrue);
      expect(h.c.read(videoPlayerProvider.exists), isFalse);
      h.player.onLoad = () => h.replace = false;
      final opening = h.open();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await opening;
      expect(h.player.closed.isCompleted, isFalse);
      h.replace = true;
      await h.open('episode');
      const position = Duration(seconds: 17);
      expect(h.models.requests, [
        (null, 'movie', 'movie', position),
        (null, 'episode', 'episode', position),
      ]);
      expect(h.player.loads, [
        ('movie', position, true),
        ('episode', position, true),
      ]);
      expect(h.player.pushes, 1);
      expect(h.player.cancelled, 0);
    },
  );

  testWidgets(
    'TV reuses active native Activity instead of replacing its callback',
    (tester) async {
      final h = _Harness();
      await h.mount(tester);
      final before = nativeActivityStarted;
      addTearDown(() => nativeActivityStarted = before);
      nativeActivityStarted = true;
      h.backend.backend = PlayerOptions.nativePlayer;
      await h.open();
      expect(h.player.loads, hasLength(1));
      expect(h.player.pushes, 0);
    },
  );

  testWidgets(
    'locked, active group and pending home join refuse before lookup',
    (tester) async {
      final h = _Harness();
      await h.mount(tester);
      h.c.read(lockScreenActiveProvider.notifier).state = true;
      await expectLater(h.open(), rejected);
      h.c.read(lockScreenActiveProvider.notifier).state = false;
      h.room.joined = true;
      await expectLater(h.open(), rejected);
      h.room.joined = false;
      h.room.preparing();
      await expectLater(h.open(), rejected);
      expect(h.service.requests, isEmpty);
    },
  );

  testWidgets(
    'invalid IDs, wrong items and local fallback do not reach the player',
    (tester) async {
      final h = _Harness();
      await h.mount(tester);
      await expectLater(h.open('https://fixture.invalid/media'), rejected);
      await expectLater(h.open('mismatch'), rejected);
      h.service.status = 202;
      await expectLater(h.open(), rejected);
      expect(h.service.requests, ['mismatch', 'movie']);
      expect(h.models.requests, isEmpty);
    },
  );

  testWidgets(
    'lease revoked during lookup or binding replaced during negotiation prevents takeover',
    (tester) async {
      final h = _Harness();
      await h.mount(tester);
      h.service.onLookup = () => h.current = false;
      await expectLater(h.open(), rejected);
      expect(h.models.requests, isEmpty);
      h.current = true;
      h.service.onLookup = null;
      h.models.negotiated = () => h.replace = false;
      await expectLater(h.open(), rejected);
      expect(h.player.loads, isEmpty);
    },
  );

  testWidgets('failed or invalidated start cancels only the matching attempt', (
    tester,
  ) async {
    final h = _Harness();
    await h.mount(tester);
    h.player.accept = false;
    await expectLater(h.open(), rejected);
    h.player.accept = true;
    h.player.onLoad = () => h.current = false;
    await expectLater(h.open(), rejected);
    h.current = true;
    h.player.onLoad = () => h.player.attempt = null;
    await expectLater(h.open(), rejected);
    expect(h.player.cancelled, 2);
    expect(h.player.pushes, 0);
  });
}
