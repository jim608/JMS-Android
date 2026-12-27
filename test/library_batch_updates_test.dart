import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/models/account_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/providers/library_search_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/map_bool_helper.dart';

class _Library extends LibrarySearchNotifier {
  _Library(super.ref);

  void load(List<ItemBaseModel> items) => state = LibrarySearchModel(posters: items);
  List<ItemBaseModel> get items => state.posters;
}

class _User extends User {
  final requests = <String>[];
  final pending = Completer<void>();

  @override
  AccountModel? build() => null;

  @override
  Future<Response<UserData>?> setAsFavorite(bool favorite, String itemId) async {
    requests.add(itemId);
    await pending.future;
    return Response(http.Response('', 200), UserData(isFavourite: favorite));
  }
}

void main() {
  final data = List<ItemBaseModel>.unmodifiable([
    for (final id in ['a', 'b', 'a', 'c']) AudioModel.fromBaseDto(BaseItemDto(id: id, name: id), null),
  ]);
  late _Library library;
  late _User user;
  setUp(() {
    user = _User();
    final container = ProviderContainer.test(overrides: [userProvider.overrideWith(() => user)]);
    library = container.read(Provider<_Library>((ref) => _Library(ref)))..load(data);
    addTearDown(library.dispose);
  });

  test('batch changes the first occurrence only and publishes one snapshot', () async {
    var changes = 0;
    library.addListener((_) => changes++, fireImmediately: false);
    await library.updateUserData('missing', null);
    expect(changes, 0);
    const updates = {'a': UserData(played: true), 'c': UserData(played: true), 'missing': null};
    await library.updateMultiUserData(updates);
    expect(changes, 1);
    expect(library.items.map((item) => item.userData.played), [true, false, false, true]);
    expect(data.first.userData.played, isFalse);
    expect(library.items[2], same(data[2]));
    final expected = library.items.first.copyWith(userData: null);
    await library.updateUserData('a', null);
    expect(library.items.first.userData, expected.userData);
    library.removeFromPosters(['c', 'a', 'c']);
    expect(library.items.single, same(data[1]));
    expect(data.length, 4);
  });

  test('a change of selection while awaiting Jellyfin cannot redirect a favorite update', () async {
    library.toggleSelection(data[0]);
    library.toggleSelection(data[1]);
    final update = library.setSelectedAsFavorite(true);
    expect(user.requests, ['a']);
    library.selectAll(false);
    library.toggleSelection(data.last);
    user.pending.complete();
    await update;
    expect(user.requests, ['a', 'b']);
    expect(library.items.map((item) => item.userData.isFavourite), [true, true, false, false]);
  });

  test('multiple filter keys retain order, ignore unknowns and support nullable keys', () {
    const initial = <String?, bool>{'z': false, 'b': true, null: false, 'a': false};
    final changed = initial.setKeys(['a', null, 'a', 'unknown'], true);
    expect(changed.keys, initial.keys);
    expect(changed.included, ['b', null, 'a']);
    expect(changed.enabledFirst.keys, ['b', null, 'a', 'z']);
    expect(initial.included, ['b']);
    expect(initial.setKey('x', true, addIfNotExists: true).included, ['b', 'x']);
    expect({'a': 0, 'b': 1}.setKeys(['b', 'c'], 5), {'a': 0, 'b': 5});
  });

  test('restoring filters keeps existing flags in enabled-only and custom comparison modes', () {
    const initial = {'a': true, 'B': false, 'c': true};
    const saved = {'a': false, 'b': true};
    expect(initial.replaceMap(saved).included, isEmpty);
    expect(initial.replaceMap(saved, enabledOnly: true), initial);
    expect(initial.replaceMap(saved, comparison: (a, b) => a.toLowerCase() == b).included, ['B', 'c']);
    expect(initial.sortByKey((s) => s.toLowerCase()).keys, ['a', 'B', 'c']);
  });
}
