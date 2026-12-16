import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as jf;
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/providers/syncplay_media_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/syncplay_host_controls.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:material_ui/material_ui.dart';

const _series = '11111111111111111111111111111111';
const _now = '22222222222222222222222222222222';
const _next = '33333333333333333333333333333333';
const _film = '44444444444444444444444444444444';
const _userId = '55555555555555555555555555555555';
const _episode = jf.BaseItemDto(
  id: _now,
  type: jf.BaseItemKind.episode,
  name: 'First',
  seriesName: 'Sample show',
  seriesId: _series,
  parentIndexNumber: 1,
  indexNumber: 1,
  mediaType: jf.MediaType.video,
);

class _Playback extends Fake implements PlaybackModel {
  @override
  final item = EpisodeModel.fromBaseDto(_episode, null);
}

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'Fixture',
    id: _userId,
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(
      url: 'https://fixture.example.invalid',
      token: 'test-only',
      deviceId: 'fixture-phone',
    ),
  );
  void logout() => state = null;
}

class _Host extends SyncPlayNotifier {
  _Host(super.ref, this.isRoomHost) {
    state = SyncPlayViewState(
      room: SyncPlayControllerState(
        status: SyncPlayStatus.joined,
        clockSynchronized: true,
        group: SyncPlayGroup(
          groupId: _series,
          groupName: 'JMS-123456',
          participants: const ['fixture'],
          lastUpdatedAt: DateTime.utc(2026),
        ),
        queue: SyncPlayQueue(
          items: const [
            SyncPlayQueueItem(mediaId: _now, playlistItemId: _series),
          ],
          playingIndex: 0,
          position: Duration.zero,
          isPlaying: true,
          reason: 'NewPlaylist',
          lastUpdate: DateTime.utc(2026),
        ),
      ),
    );
  }
  final updates = <String>[];
  @override
  final bool isRoomHost;
  @override
  bool get canChangeRoomItem => isRoomHost;
  @override
  Future<bool> replaceRoomItem(
    String itemId, {
    required SyncPlayQueue expectedQueue,
  }) async {
    if (!identical(expectedQueue, state.room.queue)) return false;
    updates.add(itemId);
    return true;
  }
}

class _Catalog extends Fake implements SyncPlayCatalog {
  final searches = <SyncPlaySearch>[];
  @override
  Future<SyncPlayPage> search(SyncPlaySearch search) async {
    searches.add(search);
    return (
      items: <SyncPlayMedia>[
        if (search.seriesId == _series)
          const SyncPlayMedia(
            _next,
            SyncPlayMediaKind.episode,
            'Second',
            'Sample show · S1E2',
          )
        else if (search.query.isNotEmpty)
          const SyncPlayMedia(
            _series,
            SyncPlayMediaKind.series,
            'Sample show',
            '2026',
          )
        else
          const SyncPlayMedia(_film, SyncPlayMediaKind.movie, 'A film', '2025'),
      ],
      hasMore: false,
    );
  }

  @override
  Future<SyncPlayMedia?> nextEpisode(SyncPlayEpisodeKey entry) async =>
      entry == (seriesId: _series, episodeId: _now)
      ? const SyncPlayMedia(_next, SyncPlayMediaKind.episode, 'Second', 'S1E2')
      : null;
}

void main() {
  test(
    'catalog uses the logged-in account and skips virtual, denied and non-video items',
    () async {
      final api = jf.JellyfinOpenApi.create(
        baseUrl: Uri.parse('https://fixture.example.invalid'),
        httpClient: MockClient((request) async {
          expect(request.url.path, '/Users/$_userId/Items');
          expect(request.url.queryParametersAll['includeItemTypes'],
              containsAll(['Movie', 'Episode', 'Series']));
          expect(request.url.queryParameters['searchTerm'], 'Test');
          return http.Response(
            jsonEncode({
              'Items': [
                {
                  'Id': _film,
                  'Name': 'Test',
                  'Type': 'Movie',
                  'MediaType': 'Video',
                },
                {'Id': _series, 'Name': 'Test show', 'Type': 'Series'},
                {
                  'Id': _next,
                  'Name': 'Denied',
                  'Type': 'Movie',
                  'PlayAccess': 'None',
                  'MediaType': 'Video',
                },
                {
                  'Id': _now,
                  'Name': 'Missing',
                  'Type': 'Episode',
                  'LocationType': 'Virtual',
                  'MediaType': 'Video',
                },
                {
                  'Id': _next,
                  'Name': 'Song',
                  'Type': 'Audio',
                  'MediaType': 'Audio',
                },
              ],
              'TotalRecordCount': 5,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(api.client.dispose);
      final page = await SyncPlayCatalog(
        api,
        _userId,
      ).search((query: ' Test ', seriesId: null, offset: 0));
      expect(page.items.map((i) => i.id), [_film, _series]);
      expect(page.hasMore, isFalse);
    },
  );

  test(
    'next uses actual series order across seasons and never guesses after a missing anchor',
    () async {
      final rows = [
        {
          'Id': _now,
          'Type': 'Episode',
          'Name': 'S1 finale',
          'MediaType': 'Video',
          'SeriesId': _series,
        },
        {
          'Id': _next,
          'Type': 'Episode',
          'Name': 'S2 premiere',
          'MediaType': 'Video',
          'SeriesId': _series,
        },
      ];
      final api = jf.JellyfinOpenApi.create(
        baseUrl: Uri.parse('https://fixture.example.invalid'),
        httpClient: MockClient((request) async {
          expect(request.url.path, contains(_series));
          expect(request.url.queryParameters['adjacentTo'], _now);
          return http.Response(
            jsonEncode({'Items': rows}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(api.client.dispose);
      final catalog = SyncPlayCatalog(api, _userId);
      const key = (seriesId: _series, episodeId: _now);
      expect((await catalog.nextEpisode(key))?.id, _next);
      rows.last['SeriesId'] = _film;
      expect(await catalog.nextEpisode(key), isNull);
      rows.removeLast();
      expect(await catalog.nextEpisode(key), isNull);
      rows.single['Id'] = _next;
      expect(await catalog.nextEpisode(key), isNull);
    },
  );

  Future<(_Host, _Catalog, _User)> pump(
    WidgetTester tester, {
    bool host = true,
  }) async {
    late _Host room;
    final catalog = _Catalog();
    final user = _User();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userProvider.overrideWith(() => user),
          syncPlayProvider.overrideWith((ref) => room = _Host(ref, host)),
          playBackModel.overrideWith((ref) => _Playback()),
          syncPlayCatalogProvider.overrideWithValue(catalog),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: SyncPlayHostControls()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (room, catalog, user);
  }

  testWidgets('guests never see the host picker or next action', (
    tester,
  ) async {
    final (_, catalog, _) = await pump(tester, host: false);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.text('Next episode'), findsNothing);
    expect(catalog.searches, isEmpty);
  });
  testWidgets(
    'phone host picks a movie, drills into a show and advances an episode',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 590));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final (room, catalog, _) = await pump(tester);
      await tester.tap(find.text('Next episode'));
      await tester.pumpAndSettle();
      expect(room.updates, [_next]);
      await tester.tap(find.text('Change video'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A film'));
      await tester.pumpAndSettle();
      expect(room.updates, [_next, _film]);
      await tester.tap(find.text('Change video'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Sample');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sample show'));
      await tester.pumpAndSettle();
      expect(catalog.searches.last.seriesId, _series);
      await tester.tap(find.text('Second'));
      await tester.pumpAndSettle();
      expect(room.updates, [_next, _film, _next]);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('closing the picker or signing out cannot issue a queue change', (
    tester,
  ) async {
    final (room, _, user) = await pump(tester);
    await tester.tap(find.text('Change video'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change video'));
    await tester.pumpAndSettle();
    user.logout();
    await tester.pumpAndSettle();
    expect(find.text('A film'), findsNothing);
    expect(room.updates, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
