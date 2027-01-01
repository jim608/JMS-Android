import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart' as net;
import 'package:jms/providers/items/album_details_provider.dart';
import 'package:jms/providers/service_provider.dart';

const _album = BaseItemDto(
  id: 'album',
  parentId: 'music-folder',
  type: BaseItemKind.musicalbum,
  albumArtist: 'Album Artist',
  artists: ['Track Artist'],
  albumArtists: [NameGuidPair(id: 'artist-a', name: 'Album Artist')],
  artistItems: [NameGuidPair(id: 'artist-b', name: 'Track Artist')],
);

class _Service implements JellyService {
  _Service(this.album);
  final AlbumModel album;
  final requests = <Map<Symbol, dynamic>>[];

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #usersUserIdItemsItemIdGet) {
      return Future.value(Response<ItemBaseModel>(http.Response('', 200), album));
    }
    if (call.memberName != #itemsGet) throw UnsupportedError('Unexpected service operation');
    requests.add(call.namedArguments);
    return Future.value(Response(http.Response('', 200), ServerQueryResult(items: [album])));
  }
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;

  @override
  JellyService build() => service;
}

Future<_Service> _fetch(AlbumModel album) async {
  final service = _Service(album);
  final container = ProviderContainer(
    overrides: [
      jellyApiProvider.overrideWith(() => _Api(service)),
      net.connectivityStatusProvider.overrideWithValue(net.ConnectionState.wifi),
    ],
  );
  addTearDown(container.dispose);
  final provider = albumDetailsProvider(album.id);
  container.listen(provider, (_, _) {});
  await container.read(provider.notifier).fetchDetails(album);
  expect(container.read(provider)?.relatedAlbums, isEmpty);
  return service;
}

void main() {
  test('album navigation uses album artist IDs and keeps the music folder separate', () {
    final album = AlbumModel.fromBaseDto(_album, null);
    expect(album.parentBaseModel.id, 'artist-a');
    expect(album.parentId, 'music-folder');
    expect(album.parentBaseModel.name, 'Album Artist');
    expect(album.artistIds, ['artist-b']);
    expect(album.albumArtistIds, ['artist-a']);
  });

  test('artist entries without a flat album label still show the name and ignore blank IDs', () {
    const item = BaseItemDto(
      parentId: 'music-folder',
      albumArtists: [
        NameGuidPair(name: ' ', id: ' '),
        NameGuidPair(name: 'First, Last', id: 'one'),
        NameGuidPair(name: 'First, Last', id: 'one'),
      ],
    );
    final album = AlbumModel.fromBaseDto(item, null);
    expect(album.artistLabel, 'First, Last');
    expect(album.albumArtistIds, ['one']);
    expect(album.parentBaseModel.id, 'one');
  });

  test('a sole artist entry can identify the performer when AlbumArtists is missing', () {
    const item = BaseItemDto(parentId: 'music-folder', artistItems: [NameGuidPair(id: 'one', name: 'Name')]);
    final album = AlbumModel.fromBaseDto(item, null);
    expect(album.artistLabel, 'Name');
    expect(album.parentBaseModel.id, 'one');
  });

  test('a display name alone is readable and cannot open a folder or start an artist query', () async {
    const item = BaseItemDto(id: 'album', parentId: 'music-folder', artists: ['Name only']);
    final album = AlbumModel.fromBaseDto(item, null);
    expect(album.artistLabel, 'Name only');
    expect(album.artistIds, isEmpty);
    expect(album.parentBaseModel.id, isEmpty);
    final service = await _fetch(album);
    expect(service.requests, hasLength(1));
    expect(service.requests.single[#parentId], 'album');
  });

  test('related albums and tracks never scope their artist query to the current folder or album', () async {
    final service = await _fetch(AlbumModel.fromBaseDto(_album, null));
    expect(service.requests.first[#parentId], 'album');
    final others = service.requests.skip(1).toList();
    expect(others, hasLength(2));
    expect(others.first[#albumArtistIds], ['artist-a']);
    expect(others.last[#artistIds], ['artist-a']);
    for (final request in others) {
      expect(request[#parentId], isNull);
      expect(request[#recursive], isTrue);
    }
  });

  test('the artist beside a track can differ from the album artist', () {
    final track = AudioModel.fromBaseDto(_album, null);
    expect(track.artistModel?.id, 'artist-a');
    expect(track.artistsLabel, 'Track Artist');
    expect(track.trackArtistModel?.id, 'artist-b');
  });

  test('a missing guest ID cannot navigate to the album artist or an empty route', () {
    final track = AudioModel.fromBaseDto(
      const BaseItemDto(
        artistItems: [NameGuidPair(name: 'Guest', id: '')],
        albumArtists: [NameGuidPair(name: 'Album artist', id: 'one')],
      ),
      null,
    );
    expect(track.trackArtistModel, isNull);
    expect(track.artistModel?.id, 'one');
  });

  test('leaving an album while loading does not enqueue more requests or update a disposed notifier', () async {
    final album = AlbumModel.fromBaseDto(_album, null);
    final service = _Service(album);
    final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api(service))]);
    final pending = container.read(albumDetailsProvider(album.id).notifier).fetchDetails(album);
    container.dispose();
    await pending;
    expect(service.requests, isEmpty);
  });

  test('an unrelated contributor cannot stand in for the credited album artist', () {
    const item = BaseItemDto(
      albumArtist: 'Band',
      artistItems: [NameGuidPair(name: 'Guest', id: 'guest')],
    );
    final album = AlbumModel.fromBaseDto(item, null);
    expect(album.artistLabel, 'Band');
    expect(album.parentBaseModel.id, isEmpty);
  });
}
