import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/audio_lyrics_provider.dart';
import 'package:jms/providers/captured_playback_reporting_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/playback_diagnostics.dart';
import 'package:jms/services/syncplay/syncplay_player_commands.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/wrappers/players/base_player.dart';

AudioModel _song(String id) => AudioModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.audio), null);

class _Api extends Fake implements JellyfinOpenApi {}

class _LocalFile extends Fake implements File {
  @override
  bool existsSync() => true;
  @override
  String get path => 'local.flac';
}

class _Download extends Fake implements SyncedItem {
  @override
  File get videoFile => _LocalFile();
}

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads() : super(SyncSettingsModel());
  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => _Download();
  @override
  dynamic noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

class _Lyrics extends AudioLyricsNotifier {
  _Lyrics(super.ref);
  @override
  Future<void> loadForTrack(String? itemId) async {}
}

class _Group extends Fake implements SyncPlayPlayerCommands {
  @override
  bool get active => true;
}

class _User extends User {
  @override
  AccountModel? build() => null;

  void select(String id) => state = AccountModel(
    name: 'Fixture',
    id: id,
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(),
  );
}

class _Models extends Fake implements PlaybackModelHelper {
  final pending = Completer<PlaybackModel?>();
  int requests = 0;
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #createPlaybackModel) return super.noSuchMethod(call);
    requests++;
    return pending.future;
  }
}

// Exercise the real notifier, including its URL lookup and publication of playBackModel.
class _Renderer extends MediaControlsWrapper {
  _Renderer(Ref ref) : super(ref: ref);
  final played = <String>[];
  Completer<void>? opening;
  @override
  bool hasPlayer = true;
  @override
  Future<void> setup(BasePlayer newPlayer) async {
    await opening?.future;
  }

  @override
  Future<void> play({bool userInitiated = true}) async => played.add(ref.read(playBackModel)!.item.id);
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> dispose() async {}
}

class _Video extends VideoPlayerNotifier {
  _Video(super.ref) {
    state = _Renderer(ref);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer scope;
  late _Models models;
  late _Renderer renderer;
  late VideoPlayerNotifier video;
  late _User user;
  final song = _song('first');
  final other = _song('other');
  PlaybackModel direct(AudioModel item) => DirectPlaybackModel(item: item, media: null, queue: [item]);

  setUp(() {
    models = _Models();
    scope = ProviderContainer.test(
      overrides: [
        userProvider.overrideWith(_User.new),
        capturedPlaybackApiFactoryProvider.overrideWithValue((_) => _Api()),
        playbackModelHelper.overrideWithValue(models),
        videoPlayerProvider.overrideWith(_Video.new),
        syncProvider.overrideWith((_) => _Downloads()),
        audioLyricsProvider.overrideWith(_Lyrics.new),
        clientSettingsProvider.overrideWith((ref) {
          final settings = ClientSettingsNotifier(ref);
          settings.applyRestoredSettings(settings.state.copyWith(enableMediaKeys: false));
          return settings;
        }),
      ],
    );
    user = scope.read(userProvider.notifier) as _User;
    video = scope.read(videoPlayerProvider.notifier);
    renderer = scope.read(videoPlayerProvider) as _Renderer;
  });

  for (final reason in ['stop', 'new choice', 'account ABA', 'join SyncPlay', 'replacement', 'wrong item']) {
    test('adding to an empty queue cannot auto-start after $reason', () async {
      user.select('one');
      final pending = video.addToTemporaryQueue([song]);
      expect(models.requests, 1);
      switch (reason) {
        case 'stop':
          await renderer.stop(preserveSleepTimer: true);
        case 'new choice':
          video.reservePlaybackChoice(PlaybackDiagnostics.instance.startAttempt());
        case 'account ABA':
          user.select('two');
          user.select('one');
        case 'join SyncPlay':
          renderer.syncPlayCommands = _Group();
        case 'replacement':
          scope.read(playBackModel.notifier).state = direct(other);
      }
      models.pending.complete(direct(reason == 'wrong item' ? other : song));
      expect(await pending, isFalse);
      expect(renderer.played, isEmpty);
      expect(scope.read(playBackModel)?.item.id, reason == 'replacement' ? 'other' : null);
    });
  }

  test('a newer choice also revokes an in-flight renderer open', () async {
    final gate = renderer.opening = Completer<void>();
    models.pending.complete(direct(song));
    final pending = video.addToTemporaryQueue([song]);
    await Future<void>.delayed(Duration.zero);
    expect(scope.read(playBackModel)?.item.id, 'first');
    video.reservePlaybackChoice(PlaybackDiagnostics.instance.startAttempt());
    gate.complete();
    expect(await pending, isFalse);
    expect(renderer.played, isEmpty);
    expect(scope.read(playBackModel), isNull);
  });

  test('a signed-out download can start and keep its queue', () async {
    models.pending.complete(OfflinePlaybackModel(syncedItem: _Download(), item: song, media: null));
    expect(await video.addToTemporaryQueue([song, other]), isTrue);
    expect(renderer.played, ['first']);
    final model = scope.read(playBackModel)!;
    expect(model, isA<OfflinePlaybackModel>());
    expect(model.queue.map((item) => item.id), ['first', 'other']);
  });

  test('a paused queue only appends and does not reserve another choice', () async {
    final owns = video.reservePlaybackChoice(PlaybackDiagnostics.instance.startAttempt());
    scope.read(playBackModel.notifier).state = direct(song);
    expect(await video.addToTemporaryQueue([other, other]), isTrue);
    expect(owns(), isTrue);
    expect(models.requests, 0);
    expect(renderer.played, isEmpty);
    expect(scope.read(mediaPlaybackProvider).playing, isFalse);
    final model = scope.read(playBackModel)!;
    expect(model.item.id, 'first');
    expect(model.playbackQueue.nextUpQueue.map((item) => item.id), ['other', 'other']);
  });
}
