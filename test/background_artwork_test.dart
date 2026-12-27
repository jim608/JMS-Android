import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:transparent_image/transparent_image.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as api;
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/widgets/navigation_scaffold/components/background_image.dart';

class _Art extends ImageData {
  _Art(String id) : super(key: id, path: 'local/$id');
  @override
  final imageProvider = MemoryImage(kTransparentImage);
}

MovieModel _movie(String id, [String? artwork]) => MovieModel.fromBaseDto(
  api.BaseItemDto(id: id, name: id, type: api.BaseItemKind.movie),
  null,
).copyWith(images: artwork == null ? null : ImagesData(backDrop: [_Art(artwork)]));

class _Account extends User {
  @override
  AccountModel build() => _account('one');
  AccountModel _account(String id) => AccountModel(
    name: 'Account',
    id: id,
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(serverId: 'library'),
  );
  void change() => state = _account('two');
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _Service implements JellyService {
  final pending = <String, Completer<Response<ItemBaseModel>>>{};
  final reads = <String>[];
  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) {
    reads.add(itemId!);
    return (pending[itemId] = Completer()).future;
  }

  void finish(String id) => pending[id]!.complete(Response(http.Response('', 200), _movie(id, 'art-$id')));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Service service;
  late ProviderContainer container;
  setUp(() {
    service = _Service();
    container = ProviderContainer.test(
      overrides: [jellyApiProvider.overrideWith(() => _Api(service)), userProvider.overrideWith(_Account.new)],
    );
  });
  void show(BackgroundType value) => container
      .read(clientSettingsProvider.notifier)
      .applyRestoredSettings(ClientSettingsModel.defaultModel().copyWith(backgroundImage: value));
  Widget view({List<ItemBaseModel> items = const [], List<ImagesData> images = const []}) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Row(
          children: [
            Expanded(
              child: BackgroundImage(items: items, images: images),
            ),
            const Expanded(child: BackgroundImage()),
          ],
        ),
      ),
    ),
  );
  List<String> visible(WidgetTester tester) =>
      tester.widgetList<JmsImage>(find.byType(JmsImage)).map((image) => image.image!.key).toList();
  test('artwork equality includes file, key, hash, variant and ordered backdrops', () {
    final a = ImagesData(primary: _Art('first'), backDrop: [_Art('main')]);
    final copy = ImagesData.fromMap(a.toMap());
    expect(a, copy);
    expect(a.hashCode, copy.hashCode);
    for (final other in [
      ImagesData(primary: _Art('other'), backDrop: a.backDrop),
      ImagesData(primary: a.primary, backDrop: [_Art('alt')]),
      ImagesData(primary: a.primary, backDrop: a.backDrop, thumb: _Art('small')),
      ImagesData(
        primary: a.primary!.copyWith(path: 'other'),
        backDrop: a.backDrop,
      ),
      ImagesData(
        primary: a.primary!.copyWith(hash: 'replacement'),
        backDrop: a.backDrop,
      ),
    ]) {
      expect(other, isNot(a));
    }
  });
  testWidgets('an existing backdrop supplies page and sidebar without fetching details', (tester) async {
    show(BackgroundType.blurred);
    for (final key in ['one', 'two', 'three']) {
      await tester.pumpWidget(view(items: [_movie('same', key)]));
      await tester.pump();
      expect(visible(tester), [key, key]);
    }
    expect(service.reads, isEmpty);
  });
  testWidgets('rebuilding a list or disabling it during a request cannot publish an old image', (tester) async {
    show(BackgroundType.blurred);
    for (var i = 0; i < 12; i++) {
      await tester.pumpWidget(view(items: [_movie('unchanged')]));
    }
    expect(service.reads, ['unchanged']);
    show(BackgroundType.disabled);
    await tester.pumpAndSettle();
    service.finish('unchanged');
    await tester.pumpAndSettle();
    show(BackgroundType.blurred);
    await tester.pumpAndSettle();
    expect(visible(tester), isEmpty);
    expect(service.reads, ['unchanged', 'unchanged']);
    await tester.pumpWidget(const SizedBox.shrink());
    service.finish('unchanged');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('late replies cannot replace newer art, including after switching users', (tester) async {
    show(BackgroundType.blurred);
    for (final key in ['a', 'b']) {
      await tester.pumpWidget(view(items: [_movie(key)]));
      await tester.pump();
    }
    service.finish('b');
    await tester.pumpAndSettle();
    expect(visible(tester), ['art-b', 'art-b']);
    service.finish('a');
    await tester.pumpAndSettle();
    expect(visible(tester), ['art-b', 'art-b']);
    await tester.pumpWidget(view(items: [_movie('c')]));
    await tester.pump();
    (container.read(userProvider.notifier) as _Account).change();
    await tester.pumpAndSettle();
    service.finish('c');
    await tester.pumpAndSettle();
    expect(visible(tester), isEmpty);
  });
  testWidgets('turning backgrounds on and off respects the current image, errors and disposal', (tester) async {
    show(BackgroundType.disabled);
    await tester.pumpWidget(view(images: [ImagesData(primary: _Art('current'))]));
    expect(visible(tester), isEmpty);
    show(BackgroundType.blurred);
    await tester.pumpAndSettle();
    expect(visible(tester), ['current', 'current']);
    await tester.pumpWidget(view(items: [_movie('missing')]));
    await tester.pump();
    service.pending['missing']!.completeError(StateError('missing artwork'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    show(BackgroundType.disabled);
    await tester.pumpAndSettle();
    expect(visible(tester), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
