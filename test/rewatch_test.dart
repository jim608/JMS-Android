import 'package:material_ui/material_ui.dart';
import 'package:chopper/chopper.dart' show Response;
import 'package:http/http.dart' as http;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:fladder/localization_delegates.dart';
import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/playback/playback_queue_state.dart';
import 'package:fladder/providers/rewatch_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/widgets/shared/rewatch_controls.dart';
import 'package:fladder/src/video_player_helper.g.dart' show PlaybackState;
import 'package:fladder/wrappers/players/native_player.dart';

EpisodeModel _episode(
  int episode, {
  int season = 1,
  String series = 'series',
  bool played = true,
  bool missing = false,
}) => EpisodeModel.fromBaseDto(
  dto.BaseItemDto(
    id: '$series-$season-$episode',
    seriesId: series,
    seriesName: 'After Hours',
    indexNumber: episode,
    parentIndexNumber: season,
    locationType: missing ? dto.LocationType.virtual : dto.LocationType.filesystem,
    userData: dto.UserItemDataDto(played: played, playCount: played ? 1 : 0),
  ),
  null,
);

class _User extends User {
  @override
  AccountModel? build() => null;
  void signIn(String server, String id, {bool private = false, dto.UserPolicy? policy}) {
    state = AccountModel(
      id: id,
      name: 'Fixture',
      avatar: '',
      lastUsed: DateTime.utc(2026),
      credentials: CredentialsModel(serverId: server),
      incognitoMode: private,
      policy: policy,
    );
  }
}

class _Episodes implements JellyService {
  int calls = 0;
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #itemsGet) throw StateError('Unexpected request');
    calls++;
    expect(invocation.namedArguments[#ids], ['other-1-1', 'series-1-2']);
    expect(invocation.namedArguments[#parentId], 'library');
    expect(invocation.namedArguments[#recursive], isTrue);
    return Future.value(
      Response(
        http.Response('', 200),
        ServerQueryResult(
          items: [
            _episode(2),
            _episode(1, series: 'other'),
            _episode(1, series: 'unrelated'),
          ],
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final first = _episode(1);
  final second = _episode(2);
  final nextSeason = _episode(1, season: 2);
  final queue = [nextSeason, second, _episode(3, missing: true), first, _episode(1, season: 0)];
  final rewatch = PlaybackQueueState.fromQueue(queue, initialItemId: first.id, rewatchSeriesId: first.parentId);
  late ProviderContainer container;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs), userProvider.overrideWith(_User.new)],
    );
    addTearDown(container.dispose);
    (container.read(userProvider.notifier) as _User).signIn('server-a', 'account-a');
  });
  RewatchNotifier control() => container.read(rewatchProvider.notifier);
  RewatchProgress? cursor() => container.read(rewatchProvider)['series'];

  test('library selections cannot jump, advance or clear an active rewatch', () async {
    await control().start(second, wholeSeries: false);
    await control().record(second, rewatch, position: const Duration(minutes: 2));
    final saved = cursor();
    expect(saved?.episodeId, second.id);
    expect(saved?.position, const Duration(minutes: 2));
    final fifth = _episode(5);
    for (final item in [fifth, second]) {
      final selection = PlaybackQueueState.fromQueue([item], initialItemId: item.id);
      await control().onOpened(item, selection);
      expect(cursor(), saved);
      await control().record(item, selection, position: const Duration(minutes: 4));
      expect(cursor(), saved);
      await control().record(item, selection, position: Duration.zero, completed: true);
      expect(cursor(), saved);
    }
    final shuffled = PlaybackQueueState.fromQueue([second, fifth], initialItemId: second.id, shuffleEnabled: true);
    await control().record(second, shuffled, position: Duration.zero, completed: true);
    expect(cursor(), saved);
  });

  test('an explicit rewatch keeps its cursor when moving to another episode', () async {
    await control().start(first, wholeSeries: true);
    final nextQueue = rewatch.advanceFromCurrentTo(first.id, second.id);
    await control().onOpened(second, nextQueue);
    expect(cursor()?.episodeId, second.id);
    await control().record(second, nextQueue, position: Duration.zero, completed: true);
    expect(cursor()?.episodeId, nextSeason.id);
  });

  test('auto prompt is limited to a completed available season, independent of later seasons', () {
    expect(shouldOfferRewatch(first, [...queue, _episode(3, season: 2, played: false)]), isTrue);
    expect(shouldOfferRewatch(first, [...queue, _episode(4, played: false)]), isFalse);
    expect(shouldOfferRewatch(_episode(1, played: false), queue), isFalse);
    expect(shouldOfferRewatch(first, []), isFalse);
    expect(shouldOfferRewatch(_episode(1, season: 0), queue), isFalse);
  });

  test('a completed first episode puts the watched second episode into Next Up once', () async {
    await control().start(first, wholeSeries: false);
    await control().record(first, rewatch, position: Duration.zero, completed: true);
    await control().record(first, rewatch, position: const Duration(minutes: 3));
    expect(cursor()?.episodeId, second.id);
    final active = control().selectEpisodes(queue);
    expect(active, [second]);
    final other = _episode(4, series: 'other');
    expect(mergeRewatch(active, [nextSeason, second, other]), [second, other]);
    expect(mergeRewatch(active, [first, other], resume: true), [other]);
    expect(second.userData.played, isTrue);
    expect(second.userData.playCount, 1);
    await control().record(
      second,
      rewatch,
      position: const Duration(seconds: 91),
      duration: const Duration(seconds: 100),
    );
    expect(cursor(), isNull);
    expect(prefs.getKeys(), isEmpty);
  });

  test('whole series crosses seasons, skips missing items and specials, and can exit', () async {
    await control().start(second, wholeSeries: true);
    await control().record(second, rewatch, position: Duration.zero, completed: true);
    expect(cursor()?.episodeId, nextSeason.id);
    await control().exit('series');
    await control().record(nextSeason, rewatch, position: const Duration(minutes: 4));
    expect(cursor(), isNull);
    expect(mergeRewatch([], [second]), [second]);
  });

  test('Next Up batches current IDs per library and preserves other incomplete episodes', () async {
    final service = _Episodes();
    expect(await control().fetch(service), isEmpty);
    expect(service.calls, 0);
    await control().start(first, wholeSeries: false);
    await control().record(first, rewatch, completed: true, position: Duration.zero);
    await control().start(_episode(1, series: 'other'), wholeSeries: true);
    final replay = await control().fetch(service, parentId: 'library');
    expect(service.calls, 1);
    expect(replay.map((e) => e.id), ['other-1-1', second.id]);
    final inProgress = _episode(1, season: 2, played: false);
    expect(mergeRewatch(replay, [first, inProgress], resume: true), [inProgress]);
  });

  test('Android native completion and duration reach the playback stream', () async {
    final player = NativePlayer();
    final event = player.stateStream.first;
    await player.onPlaybackStateChanged(
      PlaybackState(
        playing: false,
        position: 1800000,
        buffered: 1800000,
        duration: 1800000,
        buffering: false,
        completed: true,
        failed: false,
      ),
    );
    final finalFrame = await event;
    expect(finalFrame.completed, isTrue);
    expect(finalFrame.duration, const Duration(minutes: 30));
    await player.onPlaybackStateChanged(
      PlaybackState(
        playing: false,
        position: 0,
        buffered: 0,
        duration: -1,
        buffering: true,
        completed: false,
        failed: false,
      ),
    );
    expect(player.lastState.duration, Duration.zero);
    expect(player.lastState.completed, isFalse);
  });

  test('resume shows independent timing without changing played state', () {
    final played = first.copyWith(
      overview: first.overview.copyWith(runTime: const Duration(minutes: 20)),
      userData: first.userData.copyWith(progress: 100),
    );
    final RewatchProgress saved = (episodeId: played.id, season: 1, position: const Duration(minutes: 5));
    final card = saved.display(played);
    expect(card.progress, 25);
    expect(card.userData.playBackPosition, const Duration(minutes: 5));
    expect(card.userData.played, isTrue);
    expect(played.progress, 100);
    expect(played.userData.playBackPosition, Duration.zero);
  });

  test(
    'a partial rewatch survives reopening, isolated by account and server and disabled in private mode',
    () async {
      await control().start(first, wholeSeries: false);
      await control().record(
        first,
        rewatch,
        position: const Duration(seconds: 330),
        duration: const Duration(minutes: 25),
      );
      final user = container.read(userProvider.notifier) as _User;
      user.signIn('server-b', 'account-a');
      expect(cursor(), isNull);
      user.signIn('server-a', 'account-b');
      expect(cursor(), isNull);
      user.signIn('server-a', 'account-a', private: true);
      expect(control().enabled, isFalse);
      expect(cursor(), isNull);
      user.signIn('server-a', 'account-a');
      expect(cursor(), (season: 1, episodeId: first.id, position: const Duration(seconds: 330)));
      expect(prefs.getString(prefs.getKeys().single), isNot(contains('After Hours')));
    },
  );

  test('revoking playback permission hides pending replays and prevents a new one', () async {
    final user = container.read(userProvider.notifier) as _User;
    await control().start(first, wholeSeries: true);
    user.signIn(
      'server-a',
      'account-a',
      policy: const dto.UserPolicy(
        authenticationProviderId: 'auth',
        passwordResetProviderId: 'reset',
        enableMediaPlayback: false,
      ),
    );
    expect(control().enabled, isFalse);
    await control().start(second, wholeSeries: true);
    expect(cursor(), isNull);
    user.signIn(
      'server-a',
      'account-a',
      policy: const dto.UserPolicy(
        authenticationProviderId: 'auth',
        passwordResetProviderId: 'reset',
        isDisabled: true,
      ),
    );
    expect(control().enabled, isFalse);
    user.signIn('server-a', 'account-a');
    expect(cursor()?.episodeId, first.id);
  });

  test('invalid stored cursor leaves Next Up usable', () async {
    await prefs.setString('jms.rewatch.v1.server-a/account-a', '{bad');
    expect(cursor(), isNull);
    await control().start(first, wholeSeries: true);
    expect(cursor()?.episodeId, first.id);
  });

  Future<void> sheet(WidgetTester tester, {required bool manual, bool zh = false}) async {
    tester.view.physicalSize = manual ? const Size(1280, 720) : const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: zh ? const Locale('zh', 'TW') : const Locale('en'),
        supportedLocales: const [Locale('en'), Locale('zh', 'TW')],
        localizationsDelegates: FladderLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final choice = await showRewatchSheet(context, [
                  first,
                  second,
                  nextSeason,
                ], replaying: manual ? null : first);
                if (choice != null && !choice.onlyEpisode) {
                  await control().start(choice.episode, wholeSeries: choice.wholeSeries);
                }
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('phone one-off playback and dismissal leave history and progress untouched', (tester) async {
    await sheet(tester, manual: false, zh: true);
    expect(find.text('重看本季'), findsOneWidget);
    await tester.tap(find.text('只播放這一集'));
    await tester.pumpAndSettle();
    expect(cursor(), isNull);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(prefs.getKeys(), isEmpty);
  });

  testWidgets('automatic dialog can start the entire series', (tester) async {
    await sheet(tester, manual: false);
    await tester.tap(find.text('Rewatch entire series'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start rewatch'));
    await tester.pumpAndSettle();
    expect(cursor()?.episodeId, first.id);
    expect(cursor()?.season, isNull);
  });

  testWidgets('manual dialog supports choosing a specific season on a wide screen', (tester) async {
    await sheet(tester, manual: true);
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Season 2').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start rewatch'));
    await tester.pumpAndSettle();
    expect(cursor()?.episodeId, nextSeason.id);
    expect(cursor()?.season, 2);
  });
}
