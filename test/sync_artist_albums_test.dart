import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as api;
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/album_model.dart';
import 'package:jms/models/items/artist_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart' as network;
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/providers/sync_provider.dart';

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads(this.children, this.nested) : super(SyncSettingsModel());
  final List<SyncedItem> children, nested;

  @override
  Future<List<SyncedItem>> getChildrenForItem(SyncedItem item) async => children;

  @override
  Future<List<SyncedItem>> getNestedChildren(SyncedItem? item) async => nested;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Albums extends Fake implements JellyService {
  _Albums(this.items);
  final List<ItemBaseModel> items;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #itemsGet) return super.noSuchMethod(invocation);
    return Future.value(Response(http.Response('', 200), ServerQueryResult(items: items)));
  }
}

final _artist = SyncedItem(
  id: 'artist',
  userId: 'viewer',
  path: 'music',
  itemModel: ArtistModel.fromBaseDto(const api.BaseItemDto(id: 'artist'), null),
);

AlbumModel _album(String id, [String? name]) => AlbumModel.fromBaseDto(api.BaseItemDto(id: id, name: name ?? id), null);

SyncedItem _saved(ItemBaseModel model) => SyncedItem(id: model.id, userId: _artist.userId, itemModel: model);

ProviderContainer _library(List<ItemBaseModel> remote, List<SyncedItem> local, [List<SyncedItem> nested = const []]) =>
    ProviderContainer.test(
      overrides: [
        syncProvider.overrideWith((_) => _Downloads(local, nested)),
        network.connectivityStatusProvider.overrideWithValue(network.ConnectionState.wifi),
        jellyApiProvider.overrideWithValue(_Albums(remote)),
      ],
    );

void main() {
  test('artist albums keep server order, prefer saved rows and append the first local-only copy', () async {
    final song = AudioModel.fromBaseDto(const api.BaseItemDto(id: 'song'), null);
    final remote = _album('new', 'Latest');
    final saved = _saved(_album('saved'));
    final nested = _saved(_album('deep'));
    final local = _saved(_album('local'));
    final library = _library(
      [_album('new'), song, _album('deep'), remote, _album('saved')],
      [
        local,
        _saved(_album('deep')),
        _saved(song),
        _saved(_album('saved')),
        saved,
        _saved(_album('local')),
        _saved(_album('end')),
      ],
      [_saved(_album('deep')), nested, _saved(_album('nested-only'))],
    );
    final rows = await library.read(syncedChildrenProvider(_artist).future);
    expect(rows.map((row) => row.id), ['new', 'deep', 'saved', 'local', 'end']);
    expect(rows.first.itemModel, same(remote));
    expect(rows.first.sortName, 'latest');
    expect(rows.first.parentId, _artist.id);
    expect(rows.first.userId, _artist.userId);
    expect(rows.first.path, path.join('music', 'new'));
    expect(rows[1], same(nested));
    expect(rows[2], same(saved));
    expect(rows[3], same(local));
  });

  test('empty server list retains only direct albums in their original order', () async {
    final saved = _saved(_album('last'));
    final library = _library([], [saved, _saved(_album('first')), saved], [_saved(_album('nested-only'))]);
    final rows = await library.read(syncedChildrenProvider(_artist).future);
    expect(rows.map((row) => row.id), ['last', 'first']);
  });

  if (!const bool.fromEnvironment('JMS_ARTIST_MERGE_BENCHMARK')) return;
  for (final count in [1000, 5000, 10000]) {
    test('measure the real artist provider, half of $count cached albums overlap', () async {
      final remote = List.generate(count, (i) => _album('album-$i'));
      final local = List.generate(count, (i) => _saved(_album('album-${i + count ~/ 2}')));
      final library = _library(remote, local);
      final provider = syncedChildrenProvider(_artist);
      final watch = library.listen(provider, (_, _) {});
      await library.read(provider.future);
      final samples = <int>[];
      for (var i = 0; i < 9; i++) {
        final clock = Stopwatch()..start();
        final rows = await library.refresh(provider.future);
        clock.stop();
        if (i >= 2) samples.add(clock.elapsedMicroseconds);
        expect(rows.length, count + count ~/ 2);
        expect(rows.last, same(local.last));
        expect(rows[count ~/ 2], same(local.first));
      }
      watch.close();
      samples.sort();
      debugPrint('BENCH count=$count overlap=50% warmup=3 median_us=${samples[3]} all_us=$samples');
    });
  }
}
