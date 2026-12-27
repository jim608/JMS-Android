import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/audio_lyrics_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/music_dashboard_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/wrappers/players/base_player.dart';

AudioModel _track(String id) => AudioModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.audio), null);

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'Fixture',
    id: 'first',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(url: 'https://music.example.invalid'),
  );

  void switchUser(String id) => state = state!.copyWith(id: id);
}

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads() : super(SyncSettingsModel());
  Completer<SyncedItem?>? pending;
  final resolved = <String?>[];

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async {
    resolved.add(id);
    return pending?.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Lyrics extends AudioLyricsNotifier {
  _Lyrics(super.ref);
  final requested = <String?>[];
  @override
  Future<void> loadForTrack(String? itemId) async => requested.add(itemId);
}

class _Player extends MediaControlsWrapper {
  _Player(Ref ref) : super(ref: ref);
  bool failSetup = false;
  Completer<void>? setupGate;
  Completer<void>? volumeGate;
  final played = <String>[];
  int setups = 0;
  int volumeChanges = 0;
  @override
  bool hasPlayer = true;
  @override
  Future<void> init({PlayerOptions? overridePlayer}) async => throw StateError('fixture initialization failure');
  @override
  Future<void> setup(BasePlayer newPlayer) async {
    setups++;
    await setupGate?.future;
    if (failSetup) throw StateError('fixture setup failure');
  }

  @override
  Future<void> play({bool userInitiated = true}) async => played.add(ref.read(playBackModel)!.item.id);
  @override
  Future<void> setVolume(double volume) async {
    volumeChanges++;
    await volumeGate?.future;
  }

  @override
  Future<void> stop({bool preserveSleepTimer = false}) async {}
  @override
  Future<void> dispose() async {}
}

class _Video extends VideoPlayerNotifier {
  _Video(super.ref) {
    state = _Player(ref);
  }
  @override
  Future<void> init() async {}
}

class _Music extends MusicDashboardNotifier {
  _Music(super.ref);
  final pending = <Completer<List<ItemBaseModel>>>[];
  @override
  Future<List<ItemBaseModel>> fetchTrackQueue({required MusicTrackSection section, int limit = 200}) {
    final result = Completer<List<ItemBaseModel>>();
    pending.add(result);
    return result.future;
  }
}

class _Models extends Fake implements PlaybackModelHelper {
  final created = <String>[];
  Completer<void>? pending;
  String? substitute;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #createPlaybackModel) return super.noSuchMethod(invocation);
    final item = invocation.positionalArguments[1] as AudioModel;
    final queue = invocation.namedArguments[#libraryQueue] as List<ItemBaseModel>;
    created.add(item.id);
    return (pending?.future ?? Future<void>.value()).then<PlaybackModel?>(
      (_) => DirectPlaybackModel(item: substitute == null ? item : _track(substitute!), queue: queue, media: null),
    );
  }
}

Future<void> _nextTurn() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late _Music music;
  late _Downloads downloads;
  late _Lyrics lyrics;
  late _Models models;
  late _Player player;
  late _Video video;

  setUp(() {
    models = _Models();
    container = ProviderContainer.test(
      overrides: [
        videoPlayerProvider.overrideWith((ref) => _Video(ref)),
        musicDashboardProvider.overrideWith((ref) => _Music(ref)),
        jellyfinWebSocketProvider.overrideWith((_) => const Stream.empty()),
        userProvider.overrideWith(_User.new),
        serverUrlProvider.overrideWith((_) => 'https://music.example.invalid'),
        clientSettingsProvider.overrideWith((ref) {
          final settings = ClientSettingsNotifier(ref);
          settings.applyRestoredSettings(settings.state.copyWith(enableMediaKeys: false));
          return settings;
        }),
        syncProvider.overrideWith((_) => _Downloads()),
        audioLyricsProvider.overrideWith((ref) => _Lyrics(ref)),
        playbackModelHelper.overrideWithValue(models),
      ],
    );
    player = container.read(videoPlayerProvider) as _Player;
    video = container.read(videoPlayerProvider.notifier) as _Video;
    music = container.read(musicDashboardProvider.notifier) as _Music;
    downloads = container.read(syncProvider.notifier) as _Downloads;
    lyrics = container.read(audioLyricsProvider.notifier) as _Lyrics;
  });

  Future<bool?> play(String id) => music.playTrack(_track(id), section: MusicTrackSection.recentlyFavorited);

  test('single tap plays the matching track at its server index with the queue intact', () async {
    final chosen = play('b');
    music.pending.single.complete([_track('a'), _track('b'), _track('c')]);
    expect(await chosen, isTrue);
    final model = container.read(playBackModel)!;
    expect(model.item.id, 'b');
    expect(model.queue.map((item) => item.id), ['a', 'b', 'c']);
    expect(downloads.resolved, ['b']);
    expect(lyrics.requested, ['b']);
    expect(player.played, ['b']);
    expect(player.volumeChanges, 1);
    expect(container.read(mediaPlaybackProvider).playing, isTrue);
    expect(container.read(mediaPlaybackProvider).buffering, isFalse);
  });

  for (final issue in ['missing', 'empty', 'failure']) {
    test('a $issue server row falls back to the selected song only', () async {
      final chosen = play('b');
      if (issue == 'failure') {
        music.pending.single.completeError(StateError('fixture queue failure'));
      } else {
        music.pending.single.complete([if (issue == 'missing') _track('a')]);
      }
      expect(await chosen, isTrue);
      expect(player.played, ['b']);
      expect(container.read(playBackModel)!.queue.single.id, 'b');
    });
  }

  test('mismatching details fail without loading another song', () async {
    models.substitute = 'a';
    final chosen = play('b');
    music.pending.single.complete([_track('a'), _track('b')]);
    expect(await chosen, isFalse);
    expect(player.setups, 0);
    expect(player.played, isEmpty);
  });

  for (final ids in ['ab', 'aba']) {
    test('only the last request may start when $ids completes in reverse order', () async {
      final choices = ids.split('').map(play).toList();
      for (var i = ids.length - 1; i >= 0; i--) {
        music.pending[i].complete([_track('a'), _track('b')]);
        expect(await choices[i], i == ids.length - 1 ? isTrue : isNull);
      }
      expect(models.created, [ids[ids.length - 1]]);
      expect(player.played, models.created);
      expect(player.volumeChanges, 1);
    });
  }

  test('a slow download lookup cannot delay the next choice or publish its stale title', () async {
    final blocked = downloads.pending = Completer();
    final old = play('a');
    music.pending.single.complete([_track('a')]);
    await _nextTurn();
    expect(downloads.resolved, ['a']);
    final published = container.read(playBackModel)?.item.id;
    downloads.pending = null;
    final latest = play('b');
    music.pending.last.complete([_track('b')]);
    await _nextTurn();
    final started = player.played.toList();
    blocked.complete();
    expect(await old, isNull);
    expect(await latest, isTrue);
    expect(published, isNull);
    expect(started, ['b']);
    expect(player.played, ['b']);
  });

  test('missing renderer recovery failure leaves no current track and can be retried', () async {
    player.hasPlayer = false;
    final first = play('a');
    music.pending.single.complete([_track('a')]);
    expect(await first, isFalse);
    expect(container.read(playBackModel), isNull);
    expect(player.played, isEmpty);
    player.hasPlayer = true;
    final next = play('b');
    music.pending.last.complete([_track('b')]);
    expect(await next, isTrue);
    expect(player.played, ['b']);
  });

  test('a second tap while the renderer resolves an earlier URL cancels the earlier play', () async {
    downloads.pending = Completer();
    final first = play('a');
    music.pending.single.complete([_track('a')]);
    await _nextTurn();
    expect(downloads.resolved, ['a']);
    final second = play('b');
    music.pending.last.complete([_track('b')]);
    downloads.pending!.complete();
    expect(await first, isNull);
    expect(await second, isTrue);
    expect(player.played, ['b']);
    expect(lyrics.requested, ['b']);
    expect(player.volumeChanges, 1);
  });

  for (final reset in ['reset', 'account', 'server']) {
    for (final stage in ['queue', 'details', 'url']) {
      test('cancel $stage on $reset even if the original account becomes current again', () async {
        if (stage == 'url') downloads.pending = Completer();
        if (stage == 'details') models.pending = Completer();
        final first = play('a');
        if (stage != 'queue') music.pending.single.complete([_track('a')]);
        await _nextTurn();
        if (stage == 'url') expect(downloads.resolved, ['a']);
        if (stage == 'details') expect(models.created, ['a']);
        switch (reset) {
          case 'reset':
            music.ref.resetAccountViews();
          case 'account':
            final user = container.read(userProvider.notifier) as _User;
            user.switchUser('second');
            user.switchUser('first');
          case 'server':
            final server = container.read(serverUrlProvider.notifier);
            server.state = 'https://other.example.invalid';
            server.state = 'https://music.example.invalid';
        }
        if (stage == 'queue') music.pending.single.complete([_track('a')]);
        models.pending?.complete();
        downloads.pending?.complete();
        expect(await first, isNull);
        expect(player.played, isEmpty);
        expect(lyrics.requested, isEmpty);
        expect(player.volumeChanges, 0);
        expect(container.read(mediaPlaybackProvider).playing, isFalse);
        expect(container.read(mediaPlaybackProvider).buffering, isFalse);
        expect(container.read(playBackModel), isNull);
      });
    }
  }

  test('an explicit stop during queue preparation prevents the pending tap from starting', () async {
    final first = play('a');
    await player.stopFromSyncPlay();
    music.pending.single.complete([_track('a')]);
    expect(await first, isNull);
    expect(models.created, isEmpty);
    expect(player.played, isEmpty);
  });

  test('a superseded renderer setup cannot start the old song', () async {
    final setup = player.setupGate = Completer();
    final first = play('a');
    music.pending.single.complete([_track('a')]);
    await _nextTurn();
    expect(player.setups, 1);
    final second = play('b');
    music.pending.last.complete([_track('b')]);
    setup.complete();
    expect(await first, isNull);
    expect(await second, isTrue);
    expect(player.played, ['b']);
    expect(lyrics.requested, ['b']);
    expect(container.read(playBackModel)?.item.id, 'b');
  });

  test('reset during the final volume command retires the old playback UI', () async {
    final volume = player.volumeGate = Completer();
    final choice = play('a');
    music.pending.single.complete([_track('a')]);
    await _nextTurn();
    expect(player.volumeChanges, 1);
    music.ref.resetAccountViews();
    volume.complete();
    expect(await choice, isNull);
    expect(container.read(playBackModel), isNull);
    expect(container.read(mediaPlaybackProvider).buffering, isFalse);
    expect(container.read(mediaPlaybackProvider).playing, isFalse);
  });

  test('failed audio renderer setup cannot report successful playback or leave the UI buffering', () async {
    player.failSetup = true;
    final item = _track('a');
    final model = DirectPlaybackModel(item: item, queue: [item], media: null);
    expect(await video.loadAudioPlaybackItem(model, [item], 0, Duration.zero), isFalse);
    expect(player.setups, 1);
    expect(player.played, isEmpty);
    expect(container.read(mediaPlaybackProvider).playing, isFalse);
    expect(container.read(mediaPlaybackProvider).buffering, isFalse);
    expect(player.volumeChanges, 0);
  });
}
