import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/localization_delegates.dart';
import 'package:jms/screens/video_player/components/audio_player_queue_dialog.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';
import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/models/settings/subtitle_settings_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/audio_lyrics_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sleep_timer_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/util/jms_test_profile_policy.dart';
import 'package:jms/util/sleep_timer.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/wrappers/players/base_player.dart';
import 'package:jms/wrappers/players/lib_mpv.dart';
import 'package:jms/wrappers/players/player_states.dart';

import 'support/playback_test_ref.dart';

AudioModel _song(String id, [String? entry]) =>
    AudioModel.fromBaseDto(BaseItemDto(id: id, name: id, playlistItemId: entry, type: BaseItemKind.audio), null);
Future<void> _flush() => Future<void>.delayed(Duration.zero);

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'Fixture',
    id: 'one',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(),
  );
  void change(String id) => state = state?.copyWith(id: id);
}

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads() : super(SyncSettingsModel());
  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;
  @override
  Stream<SyncedItem?> watchItem(String id) => Stream.value(null);
  @override
  dynamic noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

class _Lyrics extends AudioLyricsNotifier {
  _Lyrics(super.ref);
  @override
  Future<void> loadForTrack(String? itemId) async {}
}

class _Source extends PlaybackQueueSource {
  _Source() : super(limit: 2);
  final reads = <String?>[];
  final offsets = <int?>[];
  final pages = <Completer<List<ItemBaseModel>>>[];
  @override
  bool get supportsRefill => true;
  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    reads.add(read(userProvider)?.id);
    offsets.add(startIndex);
    final gate = Completer<List<ItemBaseModel>>();
    pages.add(gate);
    final rows = await gate.future;
    reads.add(read(userProvider)?.id);
    return rows;
  }
}

class _Playlist extends _Source implements PlaylistAudioQueueSource {
  @override
  String get playlistId => 'playlist';
  @override
  bool get shuffle => false;
}

class _Model extends PlaybackModel {
  _Model(ItemBaseModel song, PlaybackQueueState queue, PlaybackQueueSource? source)
    : super(
        item: song,
        playbackQueue: queue,
        queueSource: source,
        playbackInfo: null,
        media: Media(url: 'https://synthetic.invalid/Audio/${song.id}/stream'),
      );
  @override
  PlaybackModel updatePlaybackQueue(PlaybackQueueState newQueue) => _Model(item, newQueue, queueSource);
  @override
  Future<PlaybackModel?> playbackStarted(Duration position, Ref ref) async => null;
  @override
  Future<PlaybackModel?> playbackStopped(Duration position, Duration? duration, Ref ref) async => null;
}

class _Helper extends Fake implements PlaybackModelHelper {
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #createPlaybackModel) return super.noSuchMethod(call);
    final previous = call.namedArguments[#oldModel] as PlaybackModel;
    return Future<PlaybackModel?>.value(
      _Model(call.positionalArguments[1] as ItemBaseModel, previous.playbackQueue, previous.queueSource),
    );
  }
}

class _Player extends Fake implements LibMPV {
  final states = StreamController<PlayerState>.broadcast();
  final indices = StreamController<int>.broadcast();
  final loaded = <String>[];
  final next = <String>[];
  int plays = 0, stops = 0;
  Completer<void>? holdStop, holdLoad, holdNext, holdVolume, holdPlay;
  @override
  int playlistIndex = 0;
  @override
  int pauseCount = 0;
  @override
  PlayerState lastState = PlayerState();
  @override
  Stream<PlayerState> get stateStream => states.stream;
  @override
  Stream<int> get playlistIndexStream => indices.stream;
  @override
  Future<void> init(VideoPlayerSettingsModel settings, {bool lowResourceMode = false}) async {}
  @override
  Future<void> dispose() async {
    await states.close();
    await indices.close();
  }

  @override
  void setMusicPlaybackMode(bool enabled) {}
  @override
  void applySubtitleSettings(SubtitleSettingsModel settings) {}
  @override
  Future<void> applyReplayGainForItem(ItemBaseModel? item) async {}
  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    await holdLoad?.future;
    loaded.add(url);
    playlistIndex = 0;
    next.clear();
  }

  @override
  Future<void> play() async {
    plays++;
    if (holdPlay != null) await holdPlay!.future;
  }

  @override
  Future<void> setVolume(double volume) async {
    await holdVolume?.future;
  }

  @override
  Future<void> crossfadeToUrl(String url, Duration startPosition, {double? replayGainDb}) =>
      loadVideo(url, true, startPosition: startPosition);
  @override
  Future<void> stop() async {
    stops++;
    await holdStop?.future;
  }

  @override
  Future<void> setLoopFile(bool enabled) async {}
  @override
  Future<void> addToPlaylist(String url) async {
    next.add(Uri.parse(url).pathSegments[1]);
  }

  @override
  Future<void> removeFromPlaylist(int index) async {
    next.clear();
  }

  @override
  Future<void> playerNext() async {
    await holdNext?.future;
    playlistIndex++;
    next.clear();
  }

  @override
  void finishCrossfade() {}
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper(Ref ref) : super(ref: ref);
  final player = _Player();
  @override
  Future<void> setup(BasePlayer newPlayer) => super.setup(player);
}

class _Video extends VideoPlayerNotifier {
  _Video(super.ref, MediaControlsWrapper wrapper) {
    state = wrapper;
  }
}

class _Harness {
  late final ProviderContainer scope = ProviderContainer.test(
    overrides: [
      videoPlayerProvider.overrideWith((r) => _Video(r, wrapper)),
      userProvider.overrideWith(_User.new),
      serverUrlProvider.overrideWith((ref) => 'https://synthetic.invalid'),
      syncProvider.overrideWith((ref) => _Downloads()),
      audioLyricsProvider.overrideWith(_Lyrics.new),
      playbackModelHelper.overrideWithValue(_Helper()),
      sleepTimerProvider.overrideWith((ref) => SleepTimerController(pause: () async {})),
      clientSettingsProvider.overrideWith(
        (ref) =>
            ClientSettingsNotifier(ref)
              ..applyRestoredSettings(ClientSettingsModel.defaultModel().copyWith(enableMediaKeys: false)),
      ),
    ],
  );
  late final wrapper = _Wrapper(playbackTestRef(scope));
  _Player get player => wrapper.player;
  PlaybackModel? get model => scope.read(playBackModel);
  bool get loading => scope.read(mediaPlaybackProvider).queueRefilling;
  Iterable<String>? get ids => model?.queue.map((item) => item.id);
  void replace(_Source source, List<ItemBaseModel> items) {
    scope.read(playBackModel.notifier).state = _Model(
      items.first,
      PlaybackQueueState.fromQueue(items, initialItemId: items.first.id),
      source,
    );
  }

  Future<bool> open(_Source source, List<ItemBaseModel> items, {bool Function()? check}) {
    replace(source, items);
    return wrapper.loadAudioQueue(items, 0, Duration.zero, true, isCurrent: check ?? () => true, preparedUrl: 'first');
  }

  _Harness() {
    addTearDown(wrapper.dispose);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const wakelock = 'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
  setUpAll(() {
    JmsTestProfilePolicy.enableRuntimeIsolation();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      wakelock,
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
  });
  tearDownAll(() {
    JmsTestProfilePolicy.resetRuntimeIsolationForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(wakelock, null);
  });

  test('an accepted library queue keeps refilling after its launching page is gone', () async {
    final h = _Harness(), source = _Source();
    final songs = [_song('a')];
    var inLibrary = true, checks = 0;
    final model = _Model(songs.first, PlaybackQueueState.fromQueue(songs), source);
    await h.wrapper.setup(h.player);
    final controls = h.scope.read(videoPlayerProvider.notifier);
    expect(
      await controls.loadAudioPlaybackItem(
        model,
        songs,
        0,
        Duration.zero,
        isCurrent: () {
          checks++;
          return inLibrary;
        },
      ),
      isTrue,
    );
    await _flush();
    expect(source.offsets, [1]);
    inLibrary = false;
    final atExit = checks;
    source.pages.single.complete([_song('b')]);
    await _flush();
    expect(h.ids, ['a', 'b']);
    expect(h.player.next, ['b']);
    await h.wrapper.skipToNext();
    await _flush();
    expect(source.offsets, [1, 2]);
    source.pages.last.complete([_song('c')]);
    await _flush();
    expect(h.ids, ['a', 'b', 'c']);
    expect(h.player.next, ['c']);
    expect(checks, atExit);
  });

  for (final reason in ['cancel', 'account', 'ABA', 'clear', 'play failure', 'stop']) {
    test('an interrupted first play cannot leave a hidden track running ($reason)', () async {
      final h = _Harness(), source = _Source();
      final songs = [_song('a')];
      final model = _Model(songs.first, PlaybackQueueState.fromQueue(songs), source);
      await h.wrapper.setup(h.player);
      final controls = h.scope.read(videoPlayerProvider.notifier);
      final blocked = h.player.holdPlay = Completer<void>();
      var selected = true;
      final operation = controls.loadAudioPlaybackItem(model, songs, 0, Duration.zero, isCurrent: () => selected);
      await _flush();
      expect(h.player.plays, 1);
      final stopped = h.player.stops;
      Future<void>? stopping;
      switch (reason) {
        case 'cancel':
          selected = false;
        case 'account':
        case 'ABA':
          final user = h.scope.read(userProvider.notifier) as _User;
          user.change('two');
          if (reason == 'ABA') user.change('one');
        case 'clear':
          h.scope.read(playBackModel.notifier).state = null;
        case 'stop':
          stopping = h.wrapper.cancelPendingVideo();
      }
      if (reason == 'play failure') {
        blocked.completeError(StateError('private backend detail'));
      } else {
        blocked.complete();
      }
      expect(await operation, isFalse);
      await stopping;
      await _flush();
      expect(h.player.stops, stopped + 1);
      expect(h.model, isNull);
      expect(h.scope.read(mediaPlaybackProvider).playing, isFalse);
      expect(h.scope.read(mediaPlaybackProvider).buffering, isFalse);
      expect(source.pages, isEmpty);
    });
  }

  test('the first play returning late cannot stop another occurrence of the same song', () async {
    final h = _Harness();
    await h.wrapper.setup(h.player);
    final controls = h.scope.read(videoPlayerProvider.notifier);
    Future<bool> play(String occurrence) {
      final items = [_song('a', occurrence)];
      return controls.loadAudioPlaybackItem(
        _Model(items.first, PlaybackQueueState.fromQueue(items), null),
        items,
        0,
        Duration.zero,
      );
    }

    final blocked = h.player.holdPlay = Completer<void>();
    final old = play('old');
    await _flush();
    expect(h.player.plays, 1);
    final stopped = h.player.stops;
    h.player.holdPlay = null;
    final replacement = play('new');
    await _flush();
    expect(h.model!.item.playlistId, 'new');
    blocked.complete();
    expect(await old, isFalse);
    expect(await replacement, isTrue);
    expect(h.player.stops, stopped);
    expect(h.player.plays, 2);
    expect(h.model!.item.playlistId, 'new');
    expect(h.scope.read(mediaPlaybackProvider).playing, isTrue);
  });

  for (final change in ['cancel', 'volumeError', 'accepted']) {
    test('a refill during the initial volume command respects $change', () async {
      final h = _Harness(), source = _Source();
      final songs = [_song('a')];
      final model = _Model(songs.first, PlaybackQueueState.fromQueue(songs), source);
      await h.wrapper.setup(h.player);
      final controls = h.scope.read(videoPlayerProvider.notifier);
      final blocked = h.player.holdVolume = Completer<void>();
      var selected = true;
      final operation = controls.loadAudioPlaybackItem(model, songs, 0, Duration.zero, isCurrent: () => selected);
      await _flush();
      expect(h.player.plays, 1);
      final stopped = h.player.stops;
      source.pages.single.complete([_song('b')]);
      await _flush();
      expect(h.ids, ['a', 'b']);
      if (change == 'cancel') selected = false;
      if (change == 'volumeError') {
        blocked.completeError(StateError('private volume detail'));
      } else {
        blocked.complete();
      }
      expect(await operation, change == 'accepted');
      await _flush();
      expect(h.loading, isFalse);
      if (change == 'accepted') {
        expect(h.ids, ['a', 'b']);
        expect(h.player.stops, stopped);
        expect(h.scope.read(mediaPlaybackProvider).playing, isTrue);
      } else {
        expect(h.player.stops, stopped + 1);
        expect(h.model, isNull);
        expect(h.scope.read(mediaPlaybackProvider).playing, isFalse);
        expect(h.scope.read(mediaPlaybackProvider).buffering, isFalse);
      }
    });
  }

  test('an old volume failure cannot silence the same track in a new queue', () async {
    final h = _Harness();
    await h.wrapper.setup(h.player);
    final controls = h.scope.read(videoPlayerProvider.notifier);
    Future<bool> play(String occurrence) {
      final items = [_song('a', occurrence)];
      return controls.loadAudioPlaybackItem(
        _Model(items.first, PlaybackQueueState.fromQueue(items), null),
        items,
        0,
        Duration.zero,
      );
    }

    final blocked = h.player.holdVolume = Completer<void>();
    final old = play('old');
    await _flush();
    expect(h.player.plays, 1);
    h.player.holdVolume = null;
    expect(await play('new'), isTrue);
    final stopped = h.player.stops;
    blocked.completeError(StateError('old volume error'));
    expect(await old, isFalse);
    await _flush();
    expect(h.player.stops, stopped);
    expect(h.model!.item.playlistId, 'new');
    expect(h.scope.read(mediaPlaybackProvider).playing, isTrue);
    expect(h.scope.read(mediaPlaybackProvider).buffering, isFalse);
  });

  for (final change in ['stop', 'replace', 'account']) {
    test('a late volume change cannot claim playback after $change', () async {
      final h = _Harness(), source = _Source();
      final songs = [_song('a')];
      final model = _Model(songs.first, PlaybackQueueState.fromQueue(songs), source);
      await h.wrapper.setup(h.player);
      final controls = h.scope.read(videoPlayerProvider.notifier);
      final blocked = h.player.holdVolume = Completer<void>();
      final operation = controls.loadAudioPlaybackItem(model, songs, 0, Duration.zero);
      await _flush();
      expect(h.player.plays, 1);
      switch (change) {
        case 'replace':
          h.replace(_Source(), [_song('a')]);
        case 'stop':
          await h.wrapper.stop(preserveSleepTimer: true);
        case 'account':
          (h.scope.read(userProvider.notifier) as _User).change('two');
      }
      final previous = h.scope.read(mediaPlaybackProvider);
      source.pages.single.complete([_song('stale')]);
      blocked.complete();
      expect(await operation, isFalse);
      await _flush();
      expect(h.scope.read(mediaPlaybackProvider).playing, previous.playing);
      expect(h.ids ?? [], isNot(contains('stale')));
      expect(h.loading, isFalse);
    });
  }

  test('a single song starts and the next track is staged without waiting on the server', () async {
    final h = _Harness(), source = _Source();
    final first = h.open(source, [_song('a')]);
    await _flush();
    expect(source.offsets, [1]);
    expect(h.player.plays, 1);
    expect(h.loading, isTrue);
    expect(await first, isTrue);
    source.pages.single.complete([_song('b')]);
    await _flush();
    expect(h.ids, ['a', 'b']);
    expect(h.player.next, ['b']);
    expect(h.loading, isFalse);
  });
  for (final change in ['source', 'song', 'account', 'ABA', 'cancel']) {
    test('ignore stale results and block subsequent provider reads after $change', () async {
      final h = _Harness(), source = _Source();
      var current = true;
      final first = h.open(source, [_song('a')], check: () => current);
      await _flush();
      expect(source.offsets, [1]);
      switch (change) {
        case 'source':
          h.replace(_Source(), [_song('a')]);
        case 'song':
          h.replace(source, [_song('b')]);
        case 'account':
          (h.scope.read(userProvider.notifier) as _User).change('two');
        case 'ABA':
          (h.scope.read(userProvider.notifier) as _User)
            ..change('two')
            ..change('one');
        case 'cancel':
          current = false;
      }
      source.pages.single.complete([_song('stale')]);
      await first;
      await _flush();
      expect(h.ids, [change == 'song' ? 'b' : 'a']);
      expect(source.reads, ['one']);
      expect(h.loading, isFalse);
      expect(h.player.next, isEmpty);
    });
  }
  test('stop invalidates reads immediately even while the native stop has not returned', () async {
    final h = _Harness(), source = _Source();
    await h.open(source, [_song('a')]);
    final gate = h.player.holdStop = Completer<void>();
    final stopping = h.wrapper.stop(preserveSleepTimer: true);
    await _flush();
    expect(h.loading, isFalse);
    source.pages.single.complete([_song('stale')]);
    await _flush();
    expect(source.reads, ['one']);
    expect(h.ids, ['a']);
    gate.complete();
    await stopping;
    expect(h.model, isNull);
  });

  test('disposing the renderer retires both the request and its indicator', () async {
    final h = _Harness(), source = _Source();
    await h.open(source, [_song('a')]);
    await h.wrapper.dispose();
    expect(h.loading, isFalse);
    source.pages.single.complete([_song('stale')]);
    await _flush();
    expect(h.ids, ['a']);
    expect(source.reads, ['one']);
  });

  test('manual reorder, deletion and temporary duplicates survive a delayed commit', () async {
    final h = _Harness(), source = _Source();
    await h.open(source, [_song('a'), _song('b'), _song('c')]);
    await h.wrapper.reorderAudioQueueSection(AudioQueueSection.existing, 0, 1);
    await h.wrapper.removeAudioQueueSectionItem(AudioQueueSection.existing, 1);
    await h.wrapper.addToTemporaryQueue([_song('t'), _song('t')]);
    expect(h.ids, ['a', 'c']);
    expect(source.offsets, [3]);
    source.pages.single.complete([_song('d'), _song('e')]);
    await _flush();
    expect(h.ids, ['a', 'c', 'd', 'e']);
    expect(h.model!.nextUpQueue.map((e) => e.id), ['t', 't']);
    expect(h.player.next, ['t']);
    await h.wrapper.clearTemporaryQueue();
    expect(source.offsets, [3, 5]);
    source.pages.last.complete([]);
    await _flush();
    await h.wrapper.setAudioRepeatMode(AudioRepeatMode.off);
    expect(source.offsets, [3, 5]);
    expect(h.player.next, ['c']);
  });

  for (final manual in [true, false]) {
    test('the page follows an in-queue track change, manual=$manual', () async {
      final h = _Harness(), source = _Source();
      final songs = [_song('a'), _song('b')];
      await h.open(source, songs);
      await _flush();
      expect(h.player.next, ['b']);
      if (manual) {
        await h.wrapper.jumpToQueueItem(songs.last);
      } else {
        h.player.next.clear();
        h.player.indices.add(h.player.playlistIndex = 1);
        await _flush();
      }
      expect(h.model!.item.id, 'b');
      source.pages.single.complete([_song('c')]);
      await _flush();
      expect(h.model!.item.id, 'b');
      expect(h.ids, ['a', 'b', 'c']);
      expect(h.player.next, ['c']);
    });
  }

  test('a failed page can be retried with next at the same cursor', () async {
    final h = _Harness(), source = _Source();
    await h.open(source, [_song('a')]);
    source.pages.single.completeError(StateError('network unavailable'));
    await _flush();
    expect(h.loading, isFalse);
    await h.wrapper.skipToNext();
    expect(source.offsets, [1, 1]);
    source.pages.last.complete([_song('b')]);
    await _flush();
    expect(h.model!.item.id, 'b');
    expect(h.player.plays, 2);
  });

  for (final pause in [false, true]) {
    test('a late page resumes a completed short queue only if still playing, pause=$pause', () async {
      final h = _Harness(), source = _Source();
      await h.open(source, [_song('a')]);
      await _flush();
      h.player.states.add(PlayerState(completed: true, buffering: false));
      await _flush();
      if (pause) h.player.pauseCount++;
      source.pages.single.complete([_song('b')]);
      await _flush();
      expect(h.ids, ['a', 'b']);
      expect(h.model!.item.id, pause ? 'a' : 'b');
      expect(h.player.plays, pause ? 1 : 2);
      expect(h.loading, isFalse);
    });
  }

  test('a queued chunk preserves every deliberate anonymous copy and its successor', () {
    final repeat = _song('repeat');
    var queue = PlaybackQueueState.fromQueue([
      _song('first'),
    ], initialItemId: 'first').appendToQueue([repeat, repeat, _song('last')]);
    expect(queue.queue.map((row) => row.id), ['first', 'repeat', 'repeat', 'last']);
    for (var i = 1; i < 4; i++) {
      queue = queue.nextTransition(queue.mainQueueCurrentId!)!.state;
      expect(queue.currentIndex(queue.mainQueueCurrentId!), i);
    }
  });

  test('moving a preloaded repeat changes the occurrence without requesting its URL again', () async {
    final h = _Harness(), source = _Source();
    final first = _song('repeat'), second = _song('repeat');
    await h.open(source, [_song('now'), first, second, _song('later')]);
    source.pages.single.complete([]);
    await _flush();
    await h.wrapper.reorderAudioQueueSection(AudioQueueSection.existing, 1, 0);
    expect(h.player.next, ['repeat']);
    await h.wrapper.skipToNext();
    expect(h.model!.item, same(second));
    expect(h.model!.nextVideo, same(first));
    await h.wrapper.skipToNext();
    expect(h.model!.item, same(first));
    expect(h.model!.nextVideo!.id, 'later');
  });

  test('a delayed second page is ignored if playback was stopped during overlap recovery', () async {
    final h = _Harness(), source = _Source();
    await h.open(source, [_song('a')]);
    source.pages.single.complete([_song('a')]);
    await _flush();
    expect(source.offsets, [1, 2]);
    await h.wrapper.stopBeforePlayback(preserveSleepTimer: false);
    source.pages.last.complete([_song('not-current')]);
    await _flush();
    expect(h.ids?.contains('not-current'), isNot(true));
    expect(h.loading, isFalse);
    expect(source.offsets, [1, 2]);
  });

  for (final reused in [false, true]) {
    test('anonymous playlist rows advance in both directions, same instance=$reused', () {
      final song = _song('same');
      final rows = [_song('first'), song, reused ? song : _song('same'), _song('last')];
      var queue = PlaybackQueueState.fromQueue(rows, initialItemId: 'first');
      for (var i = 1; i <= 2; i++) {
        final next = queue.nextTransition(queue.mainQueueCurrentId!)!;
        queue = next.state;
        expect(queue.currentIndex('same'), i);
        expect(next.item.id, 'same');
        expect(next.item.playlistId, rows[i].playlistId);
      }
      expect(queue.nextItem('same')!.id, 'last');
      queue = queue.withShuffleEnabled(true, currentId: 'same');
      expect(queue.currentIndex('same'), 0);
      queue = queue.withShuffleEnabled(false);
      expect(queue.currentIndex('same'), 2);
      final previous = queue.previousTransition('same')!;
      expect(previous.state.currentIndex('same'), 1);
      expect(previous.state.previousItem('same')!.id, 'first');
    });

    test('native queue and manual skip reach the successor when entries share an ID, same instance=$reused', () async {
      final h = _Harness(), source = _Source(), song = _song('same');
      await h.open(source, [song, reused ? song : _song('same'), _song('last')]);
      source.pages.single.complete([]);
      await _flush();
      expect(h.player.next, ['same']);
      h.player.next.clear();
      h.player.indices.add(h.player.playlistIndex = 1);
      await _flush();
      expect(h.model!.playbackQueue.currentIndex('same'), 1);
      expect(h.player.next, ['last']);
      await h.wrapper.skipToNext();
      expect(h.model!.item.id, 'last');
    });
  }

  test('opening and editing an anonymous song affects the selected occurrence only', () async {
    final h = _Harness();
    final items = [_song('same'), _song('middle'), _song('same'), _song('last')];
    await h.wrapper.setup(h.player);
    final controls = h.scope.read(videoPlayerProvider.notifier);
    final model = _Model(items[2], PlaybackQueueState.fromQueue(items), null);
    expect(await controls.loadAudioPlaybackItem(model, items, 2, Duration.zero), isTrue);
    expect(h.model!.nextVideo, same(items.last));
    await controls.playAudioQueueItem(items.first);
    expect(h.model!.nextVideo, same(items[1]));
    await controls.playAudioQueueItem(items[2]);
    expect(h.model!.previousVideo, same(items[1]));
    await controls.removeAudioQueueItem(items.first);
    expect(h.ids, ['middle', 'same', 'last']);
    expect(h.model!.previousVideo, same(items[1]));
  });

  test('temporary manual copies with the same media ID remain distinct from the main queue', () async {
    final h = _Harness(), source = _Source(), song = _song('same');
    await h.open(source, [_song('first'), song, _song('last')]);
    source.pages.single.complete([]);
    await _flush();
    await h.wrapper.addToTemporaryQueue([song, song]);
    final temporary = h.model!.nextUpQueue;
    await h.wrapper.jumpToQueueItem(temporary.last);
    expect(h.model!.nextUpQueue, hasLength(1));
    expect(h.model!.playbackQueue.playingFromNextUp, isTrue);
    await h.wrapper.jumpToQueueItem(h.model!.queue[1]);
    expect(h.model!.playbackQueue.playingFromNextUp, isFalse);
    expect(h.model!.nextVideo!.id, 'last');
  });

  test('a playlist with no entry IDs retains repeats across its refill boundary', () async {
    final h = _Harness(), source = _Playlist(), repeat = _song('same');
    await h.open(source, [repeat]);
    source.pages.single.complete([repeat, _song('last')]);
    await _flush();
    expect(h.ids, ['same', 'same', 'last']);
    await h.wrapper.skipToNext();
    expect(h.model!.nextVideo!.id, 'last');
    expect(h.model!.item.playlistId, repeat.playlistId);
  });

  for (final pause in [false, true]) {
    test('overlapping pages resume at the next new song without user intervention, pause=$pause', () async {
      final h = _Harness(), source = _Source();
      await h.open(source, [_song('a'), _song('b')]);
      await _flush();
      await h.wrapper.skipToNext();
      await h.wrapper.skipToNext();
      source.pages.single.complete([_song('a'), _song('b')]);
      await _flush();
      expect(source.offsets, [2, 4]);
      if (pause) h.player.pauseCount++;
      source.pages.last.complete([_song('c')]);
      await _flush();
      expect(h.ids, ['a', 'b', 'c']);
      expect(h.model!.item.id, pause ? 'b' : 'c');
      expect(h.loading, isFalse);
    });
  }

  test('a repeating endpoint cannot keep a refill alive forever', () async {
    final h = _Harness(), source = _Source();
    await h.open(source, [_song('a')]);
    for (var i = 0; i < 10 && !source.pages.last.isCompleted; i++) {
      source.pages.last.complete([_song('a')]);
      await _flush();
    }
    expect(source.offsets.length, inInclusiveRange(2, 8));
    expect(h.loading, isFalse);
    expect(h.ids, ['a']);
  });

  test('repeated songs can cross pages and still advance to their distinct successor', () async {
    final h = _Harness(), source = _Source();
    final first = _song('repeat', 'entry-1'), second = _song('repeat', 'entry-2');
    await h.open(source, [first]);
    source.pages.single.complete([second, _song('last', 'entry-3')]);
    await _flush();
    expect(h.model!.queue.map((e) => e.playlistId), ['entry-1', 'entry-2', 'entry-3']);
    expect(h.model!.nextVideo, same(second));
    await h.wrapper.skipToNext();
    expect(h.wrapper.audioQueueForDisplay(wrapAround: false).map((e) => e.playlistId), ['entry-2', 'entry-3']);
    expect(h.model!.previousVideo, same(first));
    expect(h.model!.nextVideo!.id, 'last');
    await h.wrapper.skipToNext();
    expect(h.model!.item.id, 'last');
    expect(h.model!.nextVideo, isNull);
    expect(h.model!.previousVideo, same(second));
  });

  test('a playlist cursor survives page overlap, shuffle, removal and reverse traversal', () {
    final tracks = List.generate(96, (i) => _song('same-${i % 3}', 'entry-$i'));
    var queue = PlaybackQueueState.fromQueue(
      tracks.take(4).toList(),
      initialItemId: tracks.first.id,
      initialPlaylistId: tracks.first.playlistId,
    );
    queue = queue.appendToQueue(tracks.skip(2).toList());
    expect(queue.queue, hasLength(tracks.length));
    for (final item in tracks.skip(1)) {
      final move = queue.nextTransition(queue.mainQueueCurrentId!)!;
      expect(move.item, same(item));
      queue = move.state;
    }
    expect(queue.nextTransition(tracks.last.id), isNull);
    for (final item in tracks.reversed.skip(1)) {
      final move = queue.previousTransition(queue.mainQueueCurrentId!)!;
      expect(move.item, same(item));
      queue = move.state;
    }
    expect(queue.previousTransition(tracks.first.id), isNull);
    final anchor = tracks[36];
    queue = queue.jumpToItem(anchor.id, playlistId: anchor.playlistId);
    queue = queue.withShuffleEnabled(true, currentId: anchor.id);
    expect(queue.queue.first, same(anchor));
    queue = queue.removeItemById(tracks[39].id, playlistId: tracks[39].playlistId);
    queue = queue.withShuffleEnabled(false);
    expect(queue.queueForDisplay(anchor.id, wrapAround: false).take(4), [
      tracks[36],
      tracks[37],
      tracks[38],
      tracks[40],
    ]);
    final extra = _song(anchor.id, 'temporary');
    queue = queue.addToNextUp([extra]);
    final pick = queue.nextTransition(anchor.id)!;
    expect(pick.item, same(extra));
    expect(pick.state.nextTransition(extra.id)!.item, same(tracks[37]));
  });

  test('starting, jumping twice and deleting use the requested playlist occurrence', () async {
    final h = _Harness();
    final songs = [_song('same', 'p1'), _song('middle', 'p2'), _song('same', 'p3'), _song('last', 'p4')];
    final model = _Model(songs[2], PlaybackQueueState.fromQueue(songs), null);
    await h.wrapper.setup(h.player);
    final controls = h.scope.read(videoPlayerProvider.notifier);
    expect(await controls.loadAudioPlaybackItem(model, songs, 2, Duration.zero), isTrue);
    expect(h.model!.nextVideo, same(songs.last));
    expect(h.model!.previousVideo, same(songs[1]));
    await Future.wait([controls.playAudioQueueItem(songs.first), controls.playAudioQueueItem(songs.first)]);
    expect(h.model!.nextVideo, same(songs[1]));
    expect(h.player.plays, 2);
    await controls.removeAudioQueueItem(songs[2]);
    expect(h.model!.queue.map((item) => item.playlistId), ['p1', 'p2', 'p4']);
  });

  testWidgets('an active duplicate keeps keyboard focus and selects its own occurrence after refill', (tester) async {
    final h = _Harness(), source = _Source();
    final tracks = [_song('now', 'p1'), _song('repeat', 'p2'), _song('repeat', 'p3')];
    await h.open(source, tracks);
    final controls = h.scope.read(videoPlayerProvider.notifier);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.scope,
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAudioQueueDialog(
                  context,
                  onSectionReorder: controls.reorderAudioQueueSection,
                  playSelected: controls.playAudioQueueItem,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('repeat'), findsNWidgets(2));
    final focus = Focus.of(tester.element(find.text('repeat').last));
    focus.requestFocus();
    await tester.pumpAndSettle();
    source.pages.single.complete([_song('last', 'p4')]);
    await tester.pumpAndSettle();
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(h.model!.playbackQueue.mainQueueEntryId, 'p3');
    expect(h.model!.nextVideo!.id, 'last');
    expect(find.byType(AudioQueueDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('a page that resolves inside a blocked transition merges only after the transition commits', () async {
    final h = _Harness(), source = _Source();
    final songs = [_song('a'), _song('b')];
    await h.open(source, songs);
    await _flush();
    final gate = h.player.holdLoad = Completer<void>();
    final jump = h.wrapper.jumpToQueueItem(songs.last);
    await _flush();
    source.pages.single.complete([_song('new')]);
    await _flush();
    expect(h.ids, ['a', 'b']);
    gate.complete();
    await jump;
    await _flush();
    expect(h.ids, ['a', 'b', 'new']);
    expect(h.player.next, ['new']);
  });

  test('a cancelled caller cannot write when its original provider is gone', () async {
    final h = _Harness(), source = _Source();
    var alive = true;
    await h.open(source, [_song('a')], check: () => alive ? true : throw StateError('disposed'));
    await _flush();
    alive = false;
    source.pages.single.complete([_song('stale')]);
    await _flush();
    expect(h.ids, ['a']);
    expect(source.reads, ['one']);
    expect(h.loading, isFalse);
  });

  test('a stopped native skip cannot resume the old backend', () async {
    final h = _Harness(), source = _Source();
    await h.open(source, [_song('a'), _song('b')]);
    await _flush();
    final gate = h.player.holdNext = Completer<void>();
    final skip = h.wrapper.skipToNext();
    await _flush();
    final stop = h.wrapper.cancelPendingVideo();
    gate.complete();
    await Future.wait([skip, stop]);
    expect(h.player.plays, 1);
    expect(h.model, isNull);
  });

  test('late completion cannot clear another queue’s loading indicator', () async {
    final h = _Harness(), a = _Source(), b = _Source();
    final old = h.open(a, [_song('a')]);
    await _flush();
    final newer = h.open(b, [_song('b')]);
    await _flush();
    expect(b.offsets, [1]);
    a.pages.single.complete([_song('stale')]);
    await old;
    await _flush();
    expect(h.loading, isTrue);
    expect(h.ids, ['b']);
    b.pages.single.complete([_song('next')]);
    await newer;
    await _flush();
    expect(h.ids, ['b', 'next']);
  });
}
