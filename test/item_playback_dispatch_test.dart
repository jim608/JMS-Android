import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto, BaseItemKind, JellyfinOpenApi;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/artist_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/tv_playback_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/models/video_stream_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/captured_playback_reporting_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/details_screens/tracks_detail_screen.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/media/track_list.dart';
import 'package:jms/services/playback_diagnostics.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/poster_defaults.dart';

AudioModel _song(String id, {String? album, String? entry}) => AudioModel.fromBaseDto(
  BaseItemDto(id: id, name: id, type: BaseItemKind.audio, albumId: album, playlistItemId: entry),
  null,
);

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    id: 'one',
    name: 'Fixture',
    avatar: '',
    credentials: CredentialsModel(),
    lastUsed: DateTime.utc(2026),
  );

  void switchTwice() {
    final first = state!;
    state = first.copyWith(id: 'two');
    state = first;
  }
}

class _NoDownloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  Stream<SyncedItem?> watchItem(String id) => Stream.value(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ReportingApi extends Fake implements JellyfinOpenApi {}

class _Api extends JellyApi {
  _Api(this.service);
  final _Service service;
  @override
  JellyService build() => service;
}

class _Service extends Fake implements JellyService {
  final requests = <Invocation>[];
  List<AudioModel> tracks = [];
  Completer<void>? gate;

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #itemsGet) return super.noSuchMethod(call);
    requests.add(call);
    return _get();
  }

  Future<Response<ServerQueryResult>> _get() async {
    await gate?.future;
    return Response(http.Response('', 200), ServerQueryResult(items: tracks, totalRecordCount: tracks.length));
  }
}

class _Media extends PlaybackModel {
  _Media(ItemBaseModel item, this.resume, {this.serverManagedQueue = false})
    : super(item: item, media: null, playbackInfo: null);
  final Future<Duration> Function() resume;
  @override
  final bool serverManagedQueue;

  @override
  Future<Duration> startDuration() => resume();
}

class _Models extends Fake implements PlaybackModelHelper {
  final calls = <Invocation>[];
  bool wrong = false, declined = false;
  Completer<Duration>? resume;
  int resumes = 0;
  Completer<void>? pendingChannel;

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #createPlaybackModel) return super.noSuchMethod(call);
    calls.add(call);
    final item = call.positionalArguments[1] as ItemBaseModel?;
    if (item == null || declined) return Future<PlaybackModel?>.value();
    if (!wrong && item is ChannelModel) {
      return _channel(item);
    }
    return Future<PlaybackModel?>.value(
      _Media(wrong ? _song('wrong') : item, () async {
        resumes++;
        return await resume?.future ?? const Duration(seconds: 19);
      }),
    );
  }

  Future<PlaybackModel?> _channel(ChannelModel item) async {
    await pendingChannel?.future;
    return TvPlaybackModel(channel: item, item: item);
  }
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref);
  final starts = <(String, String, int, Duration)>[];
  final added = <String>[];
  final videos = <(PlaybackModel, Duration)>[];
  List<ItemBaseModel> rows = [];

  @override
  Future<bool> loadAudioPlaybackItem(
    PlaybackModel model,
    List<ItemBaseModel> queue,
    int currentIndex,
    Duration startPosition, {
    bool Function()? isCurrent,
  }) async {
    if (isCurrent?.call() == false) return false;
    starts.add((model.item.id, queue[currentIndex].id, currentIndex, startPosition));
    rows = queue;
    return true;
  }

  @override
  Future<bool> addToTemporaryQueue(List<ItemBaseModel> items) async {
    added.addAll(items.map((e) => e.id));
    return true;
  }

  @override
  Future<bool> loadPlaybackItem(
    PlaybackModel model,
    Duration startPosition, {
    bool playWhenReady = true,
    bool Function()? isCurrent,
    PlaybackAttemptRef? diagnosticAttempt,
  }) async {
    if (isCurrent?.call() != false) videos.add((model, startPosition));
    return false;
  }
}

void main() {
  late ProviderContainer scope;
  late BuildContext context;
  late WidgetRef ref;
  late _Player player;
  late _Models models;
  late _Service service;
  final artist = ArtistModel.fromBaseDto(const BaseItemDto(id: 'artist'), null);
  final album = AlbumModel.fromBaseDto(const BaseItemDto(id: 'album'), null);
  final channel = ChannelModel.fromBaseDto(const BaseItemDto(id: 'channel', name: 'Fixture'), null);

  Future<void> mount(WidgetTester tester) async {
    service = _Service();
    models = _Models();
    scope = ProviderContainer(
      overrides: [
        userProvider.overrideWith(_User.new),
        syncProvider.overrideWith((_) => _NoDownloads()),
        jellyApiProvider.overrideWith(() => _Api(service)),
        capturedPlaybackApiFactoryProvider.overrideWithValue((_) => _ReportingApi()),
        playbackModelHelper.overrideWithValue(models),
        videoPlayerProvider.overrideWith((r) => _Player(r)),
      ],
    );
    addTearDown(() async {
      JmsSnack().clearAll();
      await tester.pumpWidget(const SizedBox.shrink());
      scope.dispose();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, child) => AdaptiveLayout(
            data: const AdaptiveLayoutModel(
              viewSize: ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.touch,
              platform: TargetPlatform.android,
              isDesktop: false,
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
              builder: (ctx, widgetRef, _) {
                context = ctx;
                ref = widgetRef;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    player = scope.read(videoPlayerProvider.notifier) as _Player;
  }

  Future<void> frame(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  for (final origin in ['album', 'artist']) {
    testWidgets('a limited $origin result cannot replace the selected song with the first row', (tester) async {
      await mount(tester);
      final wanted = _song('wanted', album: 'album');
      service.tracks = [_song('other')];
      if (origin == 'album') {
        await wanted.play(context, ref);
      } else {
        await artist.playLatestTracks(context, ref, startTrack: wanted, shuffleEnabled: false);
      }
      expect(player.starts.single, ('wanted', 'wanted', 0, const Duration(seconds: 19)));
      expect(player.rows.single, same(wanted));
      expect(models.calls.single.namedArguments[#queueSource], isNull);
      expect(service.requests.single.namedArguments[#limit], origin == 'album' ? 200 : 300);
    });
  }

  for (final gesture in ['row', 'artwork', 'play icon', 'play all']) {
    testWidgets('track dialog $gesture plays the displayed queue without requesting another mix', (tester) async {
      await mount(tester);
      const source = ArtistLatestTracksQueueSource(artistId: 'artist', limit: 10);
      service.tracks = [_song('first'), _song('wanted')];
      final dialog = showTracksDetailsScreen(context: context, ref: ref, item: artist, queueSource: source);
      await frame(tester);
      await tester.pump();
      final list = tester.widget<TrackList>(find.byType(TrackList));
      expect(list.tracks.map((track) => track.id), ['first', 'wanted']);
      service.tracks = [_song('different')];
      switch (gesture) {
        case 'row':
          await tester.tapAt(tester.getCenter(find.text('wanted')));
        case 'artwork':
          final covers = find.descendant(of: find.byType(TrackList), matching: find.byType(JmsImage));
          await tester.tapAt(tester.getCenter(covers.last));
        case 'play icon':
          await list.onTrackPlayTap!(list.tracks.last);
        case 'play all':
          await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.byType(ElevatedButton)).first);
      }
      await frame(tester);
      await tester.pump();
      final expected = gesture == 'play all' ? 'first' : 'wanted';
      expect(player.starts.single.$1, expected);
      expect(player.starts.single.$3, gesture == 'play all' ? 0 : 1);
      expect(service.requests, hasLength(1));
      expect(models.calls.single.namedArguments[#queueSource], same(source));
      expect(find.byType(Dialog), findsNothing);
      await dialog;
    });
  }

  testWidgets('changing accounts retires only the open track dialog', (tester) async {
    await mount(tester);
    service.tracks = [_song('first'), _song('wanted')];
    final dialog = showTracksDetailsScreen(
      context: context,
      ref: ref,
      item: artist,
      queueSource: const ArtistLatestTracksQueueSource(artistId: 'artist', limit: 10),
    );
    await frame(tester);
    expect(find.byType(TrackList), findsOneWidget);
    (scope.read(userProvider.notifier) as _User).switchTwice();
    await frame(tester);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(player.starts, isEmpty);
    await dialog;
  });

  testWidgets('closing a pending track start does not pop the underlying screen or play twice', (tester) async {
    await mount(tester);
    service.tracks = [_song('first'), _song('wanted')];
    models.resume = Completer<Duration>();
    final dialog = showTracksDetailsScreen(
      context: context,
      ref: ref,
      item: artist,
      queueSource: const ArtistLatestTracksQueueSource(artistId: 'artist', limit: 10),
    );
    await frame(tester);
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.text('wanted')));
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.text('first')));
    await tester.pump();
    expect(models.calls, hasLength(1));
    Navigator.of(context).pop();
    await frame(tester);
    await dialog;
    models.resume!.complete(Duration.zero);
    await frame(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(player.starts, isEmpty);
  });

  testWidgets('album position, explicit start, options and catalog paging survive dispatch', (tester) async {
    await mount(tester);
    final wanted = _song('wanted', album: 'album');
    service.tracks = [_song('other'), wanted];
    const start = Duration(seconds: 41);
    await wanted.play(context, ref, startPosition: start, showPlaybackOption: true);
    expect(player.starts.single, ('wanted', 'wanted', 1, start));
    expect(models.resumes, 0);
    expect(models.calls.single.namedArguments[#showPlaybackOptions], isTrue);
    expect(models.calls.single.namedArguments[#startPosition], start);
    await album.play(context, ref);
    expect(player.starts.last, ('other', 'other', 0, const Duration(seconds: 19)));
    await artist.playLatestTracks(context, ref, startTrack: wanted, shuffleEnabled: true);
    expect(player.starts.last.$3, 1);
    expect(scope.read(mediaPlaybackProvider).shuffleEnabled, isTrue);
    expect(models.calls.last.namedArguments[#queueSource], isA<ArtistCatalogQueueSource>());
    const source = ArtistCatalogQueueSource(artistId: 'artist', limit: 5);
    await source.play(context, ref);
    expect(models.calls.last.namedArguments[#queueSource], same(source));
    expect(player.starts.last.$2, 'other');
  });

  testWidgets('the generic audio entry point forwards explicit start and options', (tester) async {
    await mount(tester);
    final ItemBaseModel selected = _song('explicit');
    await selected.play(context, ref, startPosition: Duration.zero, showPlaybackOption: true);
    expect(models.calls.single.namedArguments[#showPlaybackOptions], isTrue);
    expect(player.starts.single.$4, Duration.zero);
    expect(models.resumes, 0);
  });

  testWidgets('an empty list or dismissed playback options do not start another song', (tester) async {
    await mount(tester);
    await <AudioModel>[].play(context, ref);
    expect(models.calls, isEmpty);
    models.declined = true;
    await [_song('one')].play(context, ref, showPlaybackOption: true);
    expect(player.starts, isEmpty);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('a mismatched response cannot report one song while playing another', (tester) async {
    await mount(tester);
    models.wrong = true;
    await [_song('one')].play(context, ref);
    expect(player.starts, isEmpty);
    expect(models.resumes, 0);
  });

  for (final add in [false, true]) {
    for (final action in ['new tap', 'account ABA', 'leave', 'user stop', 'join room']) {
      testWidgets('pending ${add ? "queue additions" : "songs"} are revoked on $action', (tester) async {
        await mount(tester);
        service.tracks = [_song('old')];
        final gate = service.gate = Completer<void>();
        final work = add ? album.addToQueue(context, ref) : album.play(context, ref);
        await tester.pump();
        switch (action) {
          case 'new tap':
            await [_song('new')].play(context, ref);
          case 'account ABA':
            (scope.read(userProvider.notifier) as _User).switchTwice();
          case 'leave':
            await tester.pumpWidget(const SizedBox.shrink());
          case 'user stop':
            await scope.read(videoPlayerProvider).stop(preserveSleepTimer: true);
          case 'join room':
            scope.read(playBackModel.notifier).state = _Media(
              _song('room'),
              () async => Duration.zero,
              serverManagedQueue: true,
            );
        }
        gate.complete();
        await work;
        expect(player.added, isEmpty);
        expect(player.starts.map((entry) => entry.$2), action == 'new tap' ? ['new'] : isEmpty);
        expect(models.calls, hasLength(action == 'new tap' ? 1 : 0));
      });
    }
  }

  testWidgets('preparing or cancelling a choice keeps the previous paused track in place', (tester) async {
    await mount(tester);
    final previous = _Media(_song('paused'), () async => Duration.zero);
    scope.read(playBackModel.notifier).state = previous;
    final state = scope.read(mediaPlaybackProvider);
    expect(state.playing, isFalse);
    service.tracks = [_song('next')];
    final gate = service.gate = Completer<void>();
    final work = <ItemBaseModel>[album].playMusicItems(context, ref);
    await frame(tester);
    expect(scope.read(playBackModel), same(previous));
    expect(scope.read(mediaPlaybackProvider), same(state));
    await tester.tap(find.byTooltip('Close'));
    gate.complete();
    await frame(tester);
    await work;
    expect(player.starts, isEmpty);
    expect(scope.read(playBackModel), same(previous));
    expect(scope.read(mediaPlaybackProvider), same(state));
  });

  testWidgets('an unchanged queue accepts selected rows in order, including intentional repeats', (tester) async {
    await mount(tester);
    await [_song('a'), _song('b'), _song('a')].addToQueue(context, ref);
    expect(player.added, ['a', 'b', 'a']);
    expect(player.starts, isEmpty);
  });

  testWidgets('a failed album lookup leaves the queue alone', (tester) async {
    await mount(tester);
    final gate = service.gate = Completer<void>();
    final work = album.addToQueue(context, ref);
    gate.completeError(Exception('library unavailable'));
    await work;
    await frame(tester);
    expect(tester.takeException(), isNull);
    expect(player.added, isEmpty);
    expect(player.starts, isEmpty);
  });

  for (final systemBack in [true, false]) {
    testWidgets('a dismissed music loader cannot play after resume lookup, system back=$systemBack', (tester) async {
      await mount(tester);
      final gate = models.resume = Completer<Duration>();
      final work = <ItemBaseModel>[_song('a')].playMusicItems(context, ref);
      await frame(tester);
      expect(models.resumes, 1);
      expect(find.byType(Dialog), findsOneWidget);
      if (systemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byTooltip('Close'));
      }
      await frame(tester);
      gate.complete(Duration.zero);
      await work;
      await frame(tester);
      expect(player.starts, isEmpty);
      expect(find.byType(Dialog), findsNothing);
    });
  }

  testWidgets('multi-select preserves two playlist entries and ignores a repeated selection', (tester) async {
    await mount(tester);
    final first = _song('song', entry: 'one');
    final second = _song('song', entry: 'two');
    final work = <ItemBaseModel>[first, second, first].playMusicItems(context, ref);
    await frame(tester);
    await work;
    expect(player.rows.map((row) => row.playlistId), ['one', 'two']);
    expect(player.starts, hasLength(1));
    expect(find.byType(Dialog), findsNothing);
  });

  for (final live in [true, false]) {
    for (final reason in ['new tap', 'account ABA', 'user stop']) {
      testWidgets('discard a pending ${live ? "channel" : "video"} on $reason', (tester) async {
        await mount(tester);
        final channelGate = models.pendingChannel = Completer<void>();
        final positionGate = models.resume = Completer<Duration>();
        final movie = MovieModel.fromBaseDto(const BaseItemDto(id: 'movie', type: BaseItemKind.movie), null);
        final work = live ? channel.play(context, ref) : <ItemBaseModel>[movie].playLibraryItems(context, ref);
        await frame(tester);
        expect(models.calls, hasLength(1));
        expect(find.byType(Dialog), findsOneWidget);
        switch (reason) {
          case 'new tap':
            await [_song('new')].play(context, ref, startPosition: Duration.zero);
          case 'account ABA':
            (scope.read(userProvider.notifier) as _User).switchTwice();
          case 'user stop':
            await scope.read(videoPlayerProvider).stop(preserveSleepTimer: true);
        }
        channelGate.complete();
        positionGate.complete(Duration.zero);
        await frame(tester);
        await work;
        expect(player.videos, isEmpty);
        expect(player.starts, hasLength(reason == 'new tap' ? 1 : 0));
        expect(find.byType(Dialog), findsNothing);
      });
    }
  }

  testWidgets('a live channel keeps its dedicated type and starts at zero', (tester) async {
    await mount(tester);
    final work = channel.play(context, ref);
    await frame(tester);
    await work;
    expect(models.calls.single.namedArguments[#forcedPlaybackType], PlaybackType.tv);
    expect(player.videos.single.$1, isA<TvPlaybackModel>());
    expect(player.videos.single.$2, Duration.zero);
    expect(player.starts, isEmpty);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('a non-live response closes the channel loader without opening a player', (tester) async {
    await mount(tester);
    models.wrong = true;
    final work = channel.play(context, ref);
    await frame(tester);
    await work;
    expect(player.videos, isEmpty);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('library video retains its resume position and distinct queue', (tester) async {
    await mount(tester);
    final movie = MovieModel.fromBaseDto(const BaseItemDto(id: 'movie', type: BaseItemKind.movie), null);
    final work = <ItemBaseModel>[movie, movie].playLibraryItems(context, ref);
    await frame(tester);
    await work;
    expect(models.calls.single.namedArguments[#libraryQueue], hasLength(1));
    expect(player.videos.single.$2, const Duration(seconds: 19));
    expect(player.starts, isEmpty);
    expect(find.byType(Dialog), findsNothing);
  });
}
