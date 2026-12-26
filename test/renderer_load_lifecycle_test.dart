import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:smtc_windows/src/rust/api/api.dart';
import 'package:smtc_windows/src/rust/frb_generated.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart'
    show PlaybackProgressInfo, PlaybackStopInfo;
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/video_stream_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/services/playback_diagnostics.dart';
import 'package:jms/services/playback_reporting_scope.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/models/settings/subtitle_settings_model.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/sleep_timer_provider.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/wrappers/players/base_player.dart';
import 'package:jms/wrappers/players/player_states.dart';

class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref, MediaControlsWrapper wrapper) {
    state = wrapper;
  }
}

class _Smtc extends Fake implements SmtcInternal {}

class _SmtcApi extends Fake implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #crateApiApiSmtcNew:
        return _Smtc();
      case #crateApiApiSmtcButtonPressEvent:
      case #crateApiApiSmtcRepeatModeRequestEvent:
        return const Stream<String>.empty();
      case #crateApiApiSmtcShuffleRequestEvent:
        return const Stream<bool>.empty();
      case #crateApiApiSmtcUpdateConfig:
      case #crateApiApiSmtcUpdateTimeline:
      case #crateApiApiSmtcUpdatePlaybackStatus:
      case #crateApiApiSmtcClearMetadata:
      case #crateApiApiSmtcDisableSmtc:
        return Future<void>.value();
      default:
        return super.noSuchMethod(invocation);
    }
  }
}

class _Item extends Fake implements ItemBaseModel {
  @override
  bool get playAble => true;
  @override
  String get id => 'synthetic-item';
  @override
  FladderItemType get type => FladderItemType.movie;
}

class _Playback extends Fake implements PlaybackModel {
  Duration? stoppedPosition;
  Duration? stoppedDuration;

  @override
  PlaybackReportingScope? get reportingScope => null;
  @override
  bool get serverManagedQueue => false;
  @override
  bool get ownsPlaybackResources => false;
  @override
  ItemBaseModel get item => _Item();
  @override
  Media? get media => const Media(url: 'https://fixture.invalid/synthetic');
  @override
  MediaStreamsModel? get mediaStreams => null;
  @override
  Future<Duration> startDuration() async => Duration.zero;
  @override
  Future<Duration> resolvedStartPosition(
          [Duration? requestedStartPosition]) async =>
      requestedStartPosition ?? Duration.zero;
  @override
  Future<PlaybackModel?> playbackStopped(
      Duration position, Duration? duration, Ref ref) async {
    stoppedPosition = position;
    stoppedDuration = duration;
    return null;
  }

  @override
  void dispose() {}
}

class _PreparedMedia extends Fake implements PlaybackModelHelper {
  final model = _Playback();
  @override
  Future<PlaybackModel?> createPlaybackModel(
          BuildContext? context, ItemBaseModel? item,
          {PlaybackModel? oldModel,
          List<ItemBaseModel>? libraryQueue,
          PlaybackQueueSource? queueSource,
          bool showPlaybackOptions = false,
          PlaybackType? forcedPlaybackType,
          Duration? startPosition,
          PlaybackAttemptRef? diagnosticAttempt}) async =>
      model;
}

class _ReportApi extends Fake implements PlaybackReportApi {
  int stops = 0;
  @override
  Future<void> progress(PlaybackProgressInfo info) async {}
  @override
  Future<void> stop(PlaybackStopInfo info) async {
    stops++;
  }
  @override
  void close() {}
}

class _ScopedPlayback extends _Playback {
  _ScopedPlayback(this.reportingScope);
  @override
  final PlaybackReportingScope reportingScope;
  @override
  Future<PlaybackModel?> playbackStopped(
      Duration position, Duration? duration, Ref ref) async {
    await reportingScope.stop(PlaybackStopInfo(itemId: item.id));
    return null;
  }
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref});
  final initQueue = <Future<void>>[];
  final initFailures = <Object>[];
  Future<void>? openGate;
  Future<void>? stopGate;
  final events = <String>[];
  bool available = true;
  bool usingSyncRenderer = false;
  @override
  bool get supportsSyncPlay => usingSyncRenderer;
  @override
  bool get hasPlayer => available;
  Future<void> requestUserStop() => super.stop(preserveSleepTimer: true);
  @override
  Future<void> init({PlayerOptions? overridePlayer}) async {
    available = false;
    usingSyncRenderer = overridePlayer == PlayerOptions.libMPV;
    events.add('init');
    if (initQueue.isNotEmpty) await initQueue.removeAt(0);
    if (initFailures.isNotEmpty) throw initFailures.removeAt(0);
    available = true;
  }

  @override
  Future<void> dispose() async {
    available = false;
  }

  @override
  Stream<PlayerState> get stateStream => const Stream.empty();
  @override
  Future<void> stop({bool preserveSleepTimer = false}) async {
    events.add('stop-start');
    await stopGate;
    events.add('stop-end');
  }

  @override
  Future<void> loadVideo(PlaybackModel model, Duration position, bool play,
      {bool Function()? isCurrent}) async {
    events.add('open');
    await openGate;
  }

  @override
  Future<void> setVolume(double value) async {
    events.add('volume');
  }

  @override
  Future<int> setAudioTrack(
      AudioStreamModel? model, PlaybackModel playback) async {
    events.add('audio');
    return 0;
  }

  @override
  Future<int> setSubtitleTrack(
      SubStreamModel? model, PlaybackModel playback) async {
    events.add('subtitle');
    return 0;
  }

  @override
  Future<void> play({bool userInitiated = true}) async {
    events.add('play');
  }

  @override
  Future<void> openPlayer(BuildContext context) async {
    events.add('route');
  }
}

class _Subscription extends Fake implements StreamSubscription<PlayerState> {
  @override
  Future<void> cancel() async {}
}

/// Delivers a captured callback even after cancellation, like an already queued
/// event from a replaced native player. It never emits actual native traffic.
class _CapturedStream extends Stream<PlayerState> {
  void Function(PlayerState)? callback;
  @override
  StreamSubscription<PlayerState> listen(void Function(PlayerState)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    callback = onData;
    return _Subscription();
  }
}

class _StatePlayer extends Fake implements BasePlayer {
  final stream = _CapturedStream();
  final stopped = Completer<void>();
  final stopQueue = <Future<void>>[];
  Future<void>? openGate;
  int stops = 0;
  int opens = 0;
  @override
  PlayerState lastState = PlayerState();
  @override
  Future<void> stop() {
    stops++;
    return stopQueue.isNotEmpty ? stopQueue.removeAt(0) : stopped.future;
  }

  @override
  Future<void> loadVideo(String url, bool play,
      {Duration startPosition = Duration.zero}) async {
    opens++;
    await openGate;
  }
  @override
  void applySubtitleSettings(SubtitleSettingsModel settings) {}
  @override
  Future<void> init(VideoPlayerSettingsModel settings,
      {bool lowResourceMode = false}) async {}
  @override
  Future<void> dispose() async {}
  @override
  Stream<PlayerState> get stateStream => stream;
}

class _OpeningPlayer extends _StatePlayer {
  final String pendingStage;
  final pending = Completer<void>();
  final events = <String>[];
  bool playing = false;
  _OpeningPlayer(this.pendingStage);

  @override
  set diagnosticAttempt(PlaybackAttemptRef? value) {}
  @override
  Future<void> loadVideo(String url, bool play,
      {Duration startPosition = Duration.zero}) async {
    events.add('open');
    if (pendingStage == 'open') await pending.future;
    playing = play;
  }

  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<int> setAudioTrack(
      AudioStreamModel? model, PlaybackModel playback) async {
    events.add('audio');
    if (pendingStage == 'audio') await pending.future;
    return 0;
  }

  @override
  Future<int> setSubtitleTrack(
          SubStreamModel? model, PlaybackModel playback) async =>
      0;
  @override
  Future<void> play() async => events.add('play');
  @override
  Future<void> open(BuildContext context) async => events.add('route');
  @override
  Future<void> stop() async {
    stops++;
    playing = false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const wakelockChannel =
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
  var screenChanges = 0;
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(wakelockChannel, (_) async {
          screenChanges++;
          return const StandardMessageCodec().encodeMessage(<Object?>[null]);
        });
  });
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(wakelockChannel, null);
  });
  setUpAll(() => RustLib.initMock(api: _SmtcApi()));
  tearDownAll(RustLib.dispose);
  late ProviderContainer container;
  late _Wrapper wrapper;
  late _Notifier notifier;
  setUp(() {
    container = ProviderContainer();
    wrapper = container.read(Provider((ref) => _Wrapper(ref: ref)));
    notifier = container.read(Provider((ref) => _Notifier(ref, wrapper)));
    PlaybackDiagnostics.instance.clear();
  });
  tearDown(() {
    notifier.dispose();
    container.dispose();
  });

  test('reinitialization during open invalidates late track and play actions',
      () async {
    final open = Completer<void>();
    wrapper.openGate = open.future;
    final attempt = PlaybackDiagnostics.instance.startAttempt();
    final loading = notifier.loadPlaybackItem(_Playback(), Duration.zero,
        diagnosticAttempt: attempt);
    await Future<void>.delayed(Duration.zero);
    expect(wrapper.events, contains('open'));
    await notifier.init();
    open.complete();
    expect(await loading, isFalse);
    expect(wrapper.events, isNot(contains('volume')));
    expect(wrapper.events, isNot(contains('audio')));
    expect(wrapper.events, isNot(contains('subtitle')));
    expect(wrapper.events, isNot(contains('play')));
    expect(notifier.isPlaybackAttemptCurrent(attempt), isFalse);
  });

  test('rapid replacement ignores the older open completion', () async {
    final oldOpen = Completer<void>();
    wrapper.openGate = oldOpen.future;
    final firstAttempt = PlaybackDiagnostics.instance.startAttempt();
    final first = notifier.loadPlaybackItem(_Playback(), Duration.zero,
        diagnosticAttempt: firstAttempt);
    await Future<void>.delayed(Duration.zero);
    wrapper.openGate = null;
    final nextAttempt = PlaybackDiagnostics.instance.startAttempt();
    expect(
        await notifier.loadPlaybackItem(_Playback(), Duration.zero,
            diagnosticAttempt: nextAttempt),
        isTrue);
    final plays = wrapper.events.where((e) => e == 'play').length;
    oldOpen.complete();
    expect(await first, isFalse);
    expect(wrapper.events.where((e) => e == 'play').length, plays);
    expect(notifier.isPlaybackAttemptCurrent(firstAttempt), isFalse);
    expect(notifier.isPlaybackAttemptCurrent(nextAttempt), isTrue);
  });

  test('cancelled pending open cannot apply tracks or start playback',
      () async {
    final open = Completer<void>();
    wrapper.openGate = open.future;
    var current = true;
    final loading = notifier.loadPlaybackItem(_Playback(), Duration.zero,
        isCurrent: () => current);
    await Future<void>.delayed(Duration.zero);
    current = false;
    open.completeError(StateError('synthetic stale open'));
    expect(await loading, isFalse);
    expect(wrapper.events, isNot(contains('audio')));
    expect(wrapper.events, isNot(contains('play')));
    expect(PlaybackDiagnostics.instance.exportText(),
        contains('request_invalidated'));
    expect(PlaybackDiagnostics.instance.exportText(),
        isNot(contains('synthetic stale open')));
  });

  for (final stage in ['open', 'audio']) {
    testWidgets(
        'closing the loader during $stage cancels its renderer and navigation',
        (tester) async {
      final media = _PreparedMedia();
      final player = _OpeningPlayer(stage);
      final scope = ProviderContainer(
        overrides: [
          playbackModelHelper.overrideWithValue(media),
          videoPlayerProvider.overrideWith((ref) => VideoPlayerNotifier(ref)),
        ],
      );
      addTearDown(scope.dispose);
      await scope.read(videoPlayerProvider).setup(player);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          builder: (_, child) => AdaptiveLayout(
            data: const AdaptiveLayoutModel(
              viewSize: ViewSize.desktop,
              layoutMode: LayoutMode.dual,
              inputDevice: InputDevice.pointer,
              platform: TargetPlatform.linux,
              isDesktop: true,
              posterDefaults: PosterDefaults(size: 180, ratio: 0.7),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: child!,
          ),
          home: Scaffold(
              body: Consumer(
                  builder: (context, ref, _) => TextButton(
                        onPressed: () => <ItemBaseModel>[_Item()]
                            .playLibraryItems(context, ref),
                        child: const Text('Play video'),
                      ))),
        ),
      ));

      await tester.tap(find.text('Play video'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(player.events.last, stage);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      player.pending.complete();
      await tester.pumpAndSettle();
      expect(player.stops, 1);
      expect(player.playing, isFalse);
      expect(player.events, isNot(contains('play')));
      expect(player.events, isNot(contains('route')));
      expect(scope.read(playBackModel), isNull);
      expect(scope.read(mediaPlaybackProvider).buffering, isFalse);
      expect(scope.read(mediaPlaybackProvider).fullScreen, isFalse);
      expect(media.model.stoppedPosition, isNull);
    });
  }

  test('pending stop prevents the next media open', () async {
    final stopped = Completer<void>();
    wrapper.stopGate = stopped.future;
    final loading = notifier.loadPlaybackItem(_Playback(), Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(wrapper.events, contains('stop-start'));
    expect(wrapper.events, isNot(contains('open')));
    stopped.complete();
    expect(await loading, isTrue);
    expect(wrapper.events.indexOf('stop-end'),
        lessThan(wrapper.events.indexOf('open')));
  });

  test('load waits for the latest queued renderer and cancels old request',
      () async {
    final firstReady = Completer<void>();
    final latestReady = Completer<void>();
    wrapper.initQueue.addAll([firstReady.future, latestReady.future]);
    final firstInit = notifier.init();
    final loading = notifier.loadPlaybackItem(_Playback(), Duration.zero);
    final latestInit = notifier.init();
    var completed = false;
    loading.then((_) => completed = true);
    firstReady.complete();
    await firstInit;
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
    expect(wrapper.events, isNot(contains('open')));
    latestReady.complete();
    await latestInit;
    expect(await loading, isFalse);
    expect(await notifier.waitUntilReady(), isTrue);
  });

  test('explicit play recovers one failed early renderer setup', () async {
    wrapper.initFailures.add(StateError('synthetic startup failure'));
    await expectLater(notifier.init(), throwsA(isA<StateError>()));
    expect(await notifier.waitUntilReady(), isFalse);

    final attempt = PlaybackDiagnostics.instance.startAttempt();
    expect(
        await notifier.loadPlaybackItem(_Playback(), Duration.zero,
            diagnosticAttempt: attempt),
        isTrue);
    expect(wrapper.events.where((event) => event == 'init'), hasLength(2));
    expect(wrapper.events.where((event) => event == 'open'), hasLength(1));
    expect(wrapper.events, contains('play'));
    final log = PlaybackDiagnostics.instance.exportText();
    expect(log, contains('renderer_retry'));
    expect(log, isNot(contains('synthetic startup failure')));
  });

  test('failed renderer retry is bounded to one setup per play', () async {
    wrapper.initFailures.addAll([
      StateError('synthetic startup failure'),
      TimeoutException('synthetic retry failure'),
    ]);
    await expectLater(notifier.init(), throwsA(isA<StateError>()));

    expect(
        await notifier.loadPlaybackItem(_Playback(), Duration.zero), isFalse);
    expect(wrapper.events.where((event) => event == 'init'), hasLength(2));
    expect(wrapper.events, isNot(contains('open')));
    expect(wrapper.events, isNot(contains('play')));
    final log = PlaybackDiagnostics.instance.exportText();
    expect(log, contains('error=StateError'));
    expect(log, contains('error=TimeoutException'));
    expect(log, contains('renderer_unavailable'));
    expect(log, isNot(contains('synthetic startup failure')));
    expect(log, isNot(contains('synthetic retry failure')));
  });

  test('concurrent loads share renderer recovery and only latest opens',
      () async {
    wrapper.initFailures.add(StateError('synthetic startup failure'));
    await expectLater(notifier.init(), throwsA(isA<StateError>()));
    final ready = Completer<void>();
    wrapper.initQueue.add(ready.future);

    final first = notifier.loadPlaybackItem(_Playback(), Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final second = notifier.loadPlaybackItem(_Playback(), Duration.zero);
    ready.complete();

    expect(await first, isFalse);
    expect(await second, isTrue);
    expect(wrapper.events.where((event) => event == 'init'), hasLength(2));
    expect(wrapper.events.where((event) => event == 'open'), hasLength(1));
    expect(wrapper.events.where((event) => event == 'play'), hasLength(1));
  });

  test('user stop during renderer retry revokes the pending play', () async {
    wrapper.initFailures.add(StateError('synthetic startup failure'));
    await expectLater(notifier.init(), throwsA(isA<StateError>()));
    final ready = Completer<void>();
    wrapper.initQueue.add(ready.future);

    final loading = notifier.loadPlaybackItem(_Playback(), Duration.zero);
    await Future<void>.delayed(Duration.zero);
    await wrapper.requestUserStop();
    ready.complete();

    expect(await loading, isFalse);
    expect(wrapper.events, isNot(contains('open')));
    expect(wrapper.events, isNot(contains('play')));
  });

  testWidgets('reinit after successful load prevents stale route opening',
      (tester) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (value) {
      context = value;
      return const SizedBox();
    })));
    await tester.runAsync(() async {
      final attempt = PlaybackDiagnostics.instance.startAttempt();
      expect(
          await notifier.loadPlaybackItem(_Playback(), Duration.zero,
              diagnosticAttempt: attempt),
          isTrue);
      await notifier.init();
      await notifier.openPlaybackAttempt(context, attempt,
          isCurrent: () => notifier.isPlaybackAttemptCurrent(attempt));
    });
    expect(wrapper.events, isNot(contains('route')));
  });

  test(
    'renderer reset, pause and paused buffering only toggle the active video lock',
    () async {
      final actual = container.read(
        Provider((ref) => MediaControlsWrapper(ref: ref)),
      );
      addTearDown(actual.dispose);
      // The notifier disposes the old renderer before initializing the same wrapper.
      await actual.dispose();
      final player = _StatePlayer();
      await actual.setup(player);
      container.read(playBackModel.notifier).state = _Playback();
      screenChanges = 0;
      Future<void> emit({bool playing = false, bool buffering = false}) async {
        player.lastState = PlayerState(playing: playing, buffering: buffering);
        player.stream.callback!(player.lastState);
        await Future<void>.delayed(Duration.zero);
      }

      await emit(buffering: true);
      expect(screenChanges, 0);
      await emit(playing: true);
      await emit(buffering: true);
      await emit(playing: true);
      expect(screenChanges, 1);
      await emit();
      await emit(buffering: true);
      expect(screenChanges, 2);
      await emit(playing: true);
      await actual.dispose();
      expect(screenChanges, 4);

      final replacement = _StatePlayer();
      await actual.setup(replacement);
      replacement.stream.callback!(
        PlayerState(playing: true, buffering: false),
      );
      await Future<void>.delayed(Duration.zero);
      expect(screenChanges, 5);
      container.read(playBackModel.notifier).state = null;
      await Future<void>.delayed(Duration.zero);
      expect(screenChanges, 6);
    },
  );

  test('queued state callback from replaced player is ignored', () async {
    final actual =
        container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final first = _StatePlayer();
    final next = _StatePlayer();
    final observed = <PlayerState>[];
    final subscription = actual.stateStream.listen(observed.add);
    await actual.setup(first);
    final oldCallback = first.stream.callback!;
    await actual.setup(next);
    oldCallback(PlayerState(duration: const Duration(seconds: 99)));
    next.stream.callback!(PlayerState(duration: const Duration(seconds: 2)));
    await Future<void>.delayed(Duration.zero);
    expect(
        observed.map((event) => event.duration), [const Duration(seconds: 2)]);
    await subscription.cancel();
    await actual.dispose();
  });
  test('wrapper stop stays pending until the native stop actually completes',
      () async {
    final actual =
        container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final player = _StatePlayer();
    await actual.setup(player);
    container.read(playBackModel.notifier).state = _Playback();
    var completed = false;
    final stopping = actual.stopFromSyncPlay().then((_) => completed = true);
    var replacementCompleted = false;
    final replacementStop =
        actual.stopFromSyncPlay().then((_) => replacementCompleted = true);
    // The old implementation returned after its 1s reporting delay despite
    // a still-pending native stop. Keep this gate unresolved past that delay.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(completed, isFalse);
    expect(replacementCompleted, isFalse);
    player.stopped.complete();
    await Future.wait([stopping, replacementStop])
        .timeout(const Duration(seconds: 4));
    expect(completed, isTrue);
    expect(replacementCompleted, isTrue);
    await actual.dispose();
  });
  test('stop reports the position and duration from before the renderer reset',
      () async {
    final actual =
        container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final player = _StatePlayer();
    await actual.setup(player);
    addTearDown(actual.dispose);
    final model = _Playback();
    container.read(playBackModel.notifier).state = model;
    const position = Duration(minutes: 15);
    const duration = Duration(hours: 1);
    player.lastState.update(position: position, duration: duration);

    final stopping = actual.stopFromSyncPlay();
    expect(player.stops, 1);
    player.lastState.update(position: Duration.zero, duration: Duration.zero);
    player.stopped.complete();
    await stopping;

    expect(model.stoppedPosition, position);
    expect(model.stoppedDuration, duration);
  });

  test('cancelled current backend open stops only its own player', () async {
    final actual =
        container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final player = _StatePlayer()..stopped.complete();
    final pending = Completer<void>();
    player.openGate = pending.future;
    await actual.setup(player);
    var current = true;
    final loading = actual.loadVideo(_Playback(), Duration.zero, true,
        isCurrent: () => current);
    await Future<void>.delayed(Duration.zero);
    current = false;
    pending.complete();
    await loading;
    expect(player.stops, 1);
    await actual.dispose();
  });

  for (final reported in [false, true]) {
    test(
        'cancelling open retires the reporting scope (prior progress: $reported)',
        () async {
      final actual =
          container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
      await actual.setup(_StatePlayer()..stopped.complete());
      addTearDown(actual.dispose);
      final api = _ReportApi();
      final capture = PlaybackReportingCapture(
        api: api,
        isCurrent: () => true,
        isPlaybackCurrent: (scope) =>
            identical(container.read(playBackModel)?.reportingScope, scope),
      );
      addTearDown(capture.close);
      final scope = capture.bind(
          itemId: _Item().id,
          mediaSourceId: null,
          playSessionId: null,
          playlistItemId: null);
      final model = _ScopedPlayback(scope);
      container.read(playBackModel.notifier).state = model;
      await actual.loadVideo(model, Duration.zero, false);
      if (reported) {
        await scope.progress(PlaybackProgressInfo(itemId: model.item.id));
      }
      await actual.cancelPendingVideo();
      expect(scope.isOwned, isFalse);
      expect(api.stops, reported ? 1 : 0);
      expect(container.read(playBackModel), isNull);
    });
  }

  test('late cancelled open cannot stop a replacement on the same player',
      () async {
    final actual =
        container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final player = _StatePlayer()..stopped.complete();
    final pending = Completer<void>();
    player.openGate = pending.future;
    await actual.setup(player);
    var current = true;
    final first = actual.loadVideo(_Playback(), Duration.zero, true,
        isCurrent: () => current);
    await Future<void>.delayed(Duration.zero);
    current = false;
    player.openGate = null;
    await actual.loadVideo(_Playback(), Duration.zero, true);
    pending.complete();
    await first;
    expect(player.stops, 0);
    await actual.dispose();
  });

  test('late open stops its native media without clearing a replacement model',
      () async {
    final actual =
        container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final player = _StatePlayer()..stopped.complete();
    final open = Completer<void>();
    player.openGate = open.future;
    await actual.setup(player);
    addTearDown(actual.dispose);
    final original = _Playback();
    final replacement = _Playback();
    container.read(playBackModel.notifier).state = original;
    var current = true;
    final loading = actual.loadVideo(original, Duration.zero, true,
        isCurrent: () => current);
    current = false;
    container.read(playBackModel.notifier).state = replacement;
    open.complete();
    await loading;
    expect(player.stops, 1);
    expect(container.read(playBackModel), same(replacement));
    expect(replacement.stoppedPosition, isNull);
  });

  test('replacement open waits for its renderer to finish stopping cancelled media',
      () async {
    final actual =
        container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final player = _StatePlayer();
    final open = Completer<void>();
    player.openGate = open.future;
    await actual.setup(player);
    addTearDown(actual.dispose);
    var current = true;
    final original = actual.loadVideo(_Playback(), Duration.zero, true,
        isCurrent: () => current);
    current = false;
    open.complete();
    await Future<void>.delayed(Duration.zero);
    expect(player.stops, 1);
    player.openGate = null;
    final replacement = actual.loadVideo(_Playback(), Duration.zero, true);
    await Future<void>.delayed(Duration.zero);
    final opensBeforeStopFinished = player.opens;
    player.stopped.complete();
    await Future.wait([original, replacement]);
    expect(opensBeforeStopFinished, 1);
    expect(player.opens, 2);
  });
  test('coalesced stop preserves a later caller intent to end sleep timer',
      () async {
    final actual =
        container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final player = _StatePlayer();
    await actual.setup(player);
    container.read(playBackModel.notifier).state = _Playback();
    final timer = container.read(sleepTimerProvider);
    timer.countdown(const Duration(minutes: 1));
    final first = actual.stopFromSyncPlay();
    expect(timer.deadline, isNotNull);
    var secondDone = false;
    final second =
        actual.stop(preserveSleepTimer: false).then((_) => secondDone = true);
    expect(timer.deadline, isNull);
    expect(secondDone, isFalse);
    expect(player.stops, 1);
    player.stopped.complete();
    await Future.wait([first, second]);
    expect(secondDone, isTrue);
    await actual.dispose();
  });
  test('failed native stop keeps owned cleanup retryable and propagates error',
      () async {
    final actual =
        container.read(Provider((ref) => MediaControlsWrapper(ref: ref)));
    final player = _StatePlayer();
    final failed = Completer<void>();
    player.stopQueue.addAll([failed.future, Future<void>.value()]);
    await actual.setup(player);
    final model = _Playback();
    container.read(playBackModel.notifier).state = model;
    final error = StateError('synthetic native stop failure');
    final stopping = actual.stopFromSyncPlay();
    final checked = expectLater(stopping, throwsA(same(error)));
    failed.completeError(error);
    await checked;
    expect(container.read(playBackModel), same(model));
    expect(player.stops, 1);
    await actual.stopFromSyncPlay();
    expect(player.stops, 2);
    expect(container.read(playBackModel), isNull);
    await actual.dispose();
  });
  testWidgets('user stop during pending open revokes tracks play and route',
      (tester) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (value) {
      context = value;
      return const SizedBox();
    })));
    await tester.runAsync(() async {
      final open = Completer<void>();
      wrapper.openGate = open.future;
      final attempt = PlaybackDiagnostics.instance.startAttempt();
      final loading = notifier.loadPlaybackItem(_Playback(), Duration.zero,
          diagnosticAttempt: attempt);
      await Future<void>.delayed(Duration.zero);
      expect(wrapper.events, contains('open'));
      await wrapper.requestUserStop();
      open.complete();
      expect(await loading, isFalse);
      await notifier.openPlaybackAttempt(context, attempt);
      expect(wrapper.events, isNot(contains('audio')));
      expect(wrapper.events, isNot(contains('subtitle')));
      expect(wrapper.events, isNot(contains('play')));
      expect(wrapper.events, isNot(contains('route')));
    });
  });

  testWidgets('internal SyncPlay renderer replacement revokes accepted route',
      (tester) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (value) {
      context = value;
      return const SizedBox();
    })));
    await tester.runAsync(() async {
      final attempt = PlaybackDiagnostics.instance.startAttempt();
      expect(
          await notifier.loadPlaybackItem(_Playback(), Duration.zero,
              diagnosticAttempt: attempt),
          isTrue);
      expect(notifier.isPlaybackAttemptCurrent(attempt), isTrue);
      expect(await notifier.prepareSyncPlayPlayback(isCurrent: () => true),
          isTrue);
      expect(wrapper.usingSyncRenderer, isTrue);
      expect(notifier.isPlaybackAttemptCurrent(attempt), isFalse);
      await notifier.openPlaybackAttempt(context, attempt);
      expect(wrapper.events, isNot(contains('route')));
    });
  });
  testWidgets(
      'user stop during pending initialization cannot be adopted by load',
      (tester) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (value) {
      context = value;
      return const SizedBox();
    })));
    await tester.runAsync(() async {
      final ready = Completer<void>();
      wrapper.initQueue.add(ready.future);
      final initialization = notifier.init();
      final attempt = PlaybackDiagnostics.instance.startAttempt();
      final loading = notifier.loadPlaybackItem(_Playback(), Duration.zero,
          diagnosticAttempt: attempt);
      await Future<void>.delayed(Duration.zero);
      expect(wrapper.events, contains('init'));
      expect(wrapper.events, isNot(contains('open')));
      await wrapper.requestUserStop();
      ready.complete();
      await initialization;
      expect(await loading, isFalse);
      await notifier.openPlaybackAttempt(context, attempt);
      expect(wrapper.events, isNot(contains('open')));
      expect(wrapper.events, isNot(contains('play')));
      expect(wrapper.events, isNot(contains('route')));
    });
  });
}
