import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart' hide ImageInfo;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/widgets/shared/adaptive_date_picker.dart';
import 'package:jms/screens/shared/file_picker.dart';
import 'package:jms/screens/metadata/edit_screens/edit_fields.dart';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/item_editing_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/edit_item_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/metadata/edit_item.dart';

class _User extends User {
  @override
  AccountModel build() =>
      AccountModel(name: 'demo', avatar: '', id: 'user', lastUsed: DateTime.utc(2026), credentials: CredentialsModel());
}

class _Api extends JellyApi {
  _Api(this.service);
  final _Service service;
  @override
  JellyService build() => service;
}

Response<T> _ok<T>(T body) => Response(http.Response('', 200), body);
Response<dynamic> _status(int code) =>
    Response(http.Response('', code), null, error: code == 200 ? null : 'private-failure');
Response<ItemBaseModel> _item(String id) {
  final dto = BaseItemDto(id: id, name: 'Title $id', type: BaseItemKind.movie);
  final data = {
    'Name': dto.name,
    'Id': id,
    'Type': 'Movie',
    'ProductionYear': 2008,
    'LockData': false,
    'Tags': ['one', 'two'],
  };
  return Response(http.Response(jsonEncode(data), 200), MovieModel.fromBaseDto(dto, null));
}

class _Service implements JellyService {
  final reads = <String>[], posts = <BaseItemDto>[], writes = <String>[];
  final delays = <String, Completer<Response<ItemBaseModel>>>{};
  Completer<Response<List<ImageInfo>>>? images;
  Completer<Response<dynamic>>? write;
  final covers = <Completer<Response<RemoteImageResult>>>[];
  int postCode = 200;
  int deleteCode = 200;
  int? failImage;
  int metadataReads = 0;
  bool throwOnReload = false;

  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) async {
    reads.add(itemId!);
    if (throwOnReload && reads.length > 1) throw StateError('unavailable');
    return await (delays[itemId]?.future ?? Future.value(_item(itemId)));
  }

  @override
  Future<Response<List<ImageInfo>>> itemsItemIdImagesGet({String? itemId, bool? isFavorite}) async =>
      images == null ? _ok(<ImageInfo>[]) : await images!.future;
  @override
  Future<Response<MetadataEditorInfo>> itemsItemIdMetadataEditorGet({String? itemId}) async {
    metadataReads++;
    return _ok(const MetadataEditorInfo());
  }

  @override
  Future<Response<RemoteImageResult>> itemsItemIdRemoteImagesGet({
    String? itemId,
    ImageType? type,
    bool? includeAllLanguages,
  }) async {
    final gate = Completer<Response<RemoteImageResult>>();
    covers.add(gate);
    return gate.future;
  }

  @override
  Future<Response<dynamic>> itemsItemIdPost({String? itemId, required BaseItemDto? body}) async {
    posts.add(body!);
    return write == null ? _status(postCode) : await write!.future;
  }

  @override
  Future<Response<dynamic>?> itemIdImagesImageTypePost(ImageType type, String id, Uint8List bytes) async {
    writes.add('$id:${type.value}:${bytes.join(',')}');
    return _status(failImage == writes.length ? 503 : 200);
  }

  @override
  Future<Response<dynamic>> itemsItemIdRemoteImagesDownloadPost({
    required String? itemId,
    required ImageType? type,
    String? imageUrl,
  }) async {
    writes.add('$itemId:${type?.value}:$imageUrl');
    return _status(failImage == writes.length ? 503 : 200);
  }

  @override
  Future<Response<dynamic>> itemsItemIdImagesImageTypeDelete({
    required String? itemId,
    required ImageType? imageType,
    int? imageIndex,
  }) async => _status(deleteCode);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

EditingImageModel _image(String id) =>
    EditingImageModel(providerName: 'source', url: 'https://art.example.invalid/$id');

ProviderContainer _scope(_Service service) {
  final scope = ProviderContainer.test(
    overrides: [userProvider.overrideWith(_User.new), jellyApiProvider.overrideWith(() => _Api(service))],
  );
  scope.listen(editItemProvider, (_, _) {});
  return scope;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mount(
    WidgetTester tester,
    ProviderContainer scope,
    Widget child, {
    double scale = 1.0,
    Size size = const Size(390, 620),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final theme = ThemeData.light();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => AdaptiveLayout(
            data: const AdaptiveLayoutModel(
              viewSize: ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.touch,
              controllerMode: false,
              platform: TargetPlatform.android,
              isDesktop: false,
              posterDefaults: PosterDefaults(size: 280, ratio: .55),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: ThemesData(light: theme, dark: theme, child: child!),
          ),
          home: Scaffold(body: child),
        ),
      ),
    );
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  test('missing images and failed deletions preserve data and re-read renumbered backdrops', () async {
    final service = _Service()..images = Completer();
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    const first = ImageInfo(imageType: ImageType.backdrop, imageIndex: 0);
    const second = ImageInfo(imageType: ImageType.backdrop, imageIndex: 1);
    service.images!.complete(_ok([first, second]));
    await edit.fetchInformation('a');
    final before = scope.read(editItemProvider).backdrop.serverImages;
    service.deleteCode = 403;
    expect(await edit.deleteImage(ImageType.backdrop, before.first), isFalse);
    expect(scope.read(editItemProvider).backdrop.serverImages, hasLength(2));
    service.deleteCode = 200;
    service.images = Completer()..complete(_ok(<ImageInfo>[first]));
    expect(await edit.deleteImage(ImageType.backdrop, before.first), isTrue);
    expect(before, hasLength(2));
    expect(scope.read(editItemProvider).backdrop.serverImages.single.index, 0);
    expect(await edit.deleteImage(ImageType.backdrop, before.last), isFalse);
    expect(scope.read(editItemProvider).changedOnServer, isTrue);
  });

  test('reject mismatched identities instead of submitting edits to a different item', () async {
    final service = _Service();
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    service.delays['a'] = Completer()..complete(_item('b'));
    await edit.fetchInformation('a');
    expect(scope.read(editItemProvider).loadFailed, isTrue);
    expect(await edit.saveInformation(MetaEditOptions.values.toSet()), isNull);
    expect(service.posts, isEmpty);
  });

  testWidgets('all tabs fit a narrow editor with double text and a rotated display', (tester) async {
    final scope = _scope(_Service());
    await mount(
      tester,
      scope,
      EditDialogSwitcher(id: 'a', options: MetaEditOptions.values.toSet(), itemUpdated: (_) {}, refreshOnClose: (_) {}),
      size: const Size(320, 640),
      scale: 2,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(EditFields), findsOneWidget);
    final input = find.byType(TextField).first;
    final controller = tester.widget<TextField>(input).controller;
    await tester.enterText(input, 'A typed edit');
    await tester.pump();
    controller!.selection = const TextSelection.collapsed(offset: 2);
    tester.view.physicalSize = const Size(844, 320);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.widget<TextField>(input).controller, same(controller));
    expect(controller.selection.baseOffset, 2);
    expect(scope.read(editItemProvider).editedJson!['Name'], 'A typed edit');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed save leaves the dialog open and a retry returns the updated item once', (tester) async {
    final service = _Service()..postCode = 403;
    final scope = _scope(service);
    final refreshed = <bool>[];
    final updates = <String?>[];
    await mount(
      tester,
      scope,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => Dialog(
              child: EditDialogSwitcher(
                id: 'a',
                options: {MetaEditOptions.general},
                itemUpdated: (item) => updates.add(item?.id),
                refreshOnClose: refreshed.add,
              ),
            ),
          ),
          child: const Text('Open editor'),
        ),
      ),
      size: const Size(800, 720),
    );
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'New');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(EditFields), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(updates, isEmpty);
    service.postCode = 200;
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(updates, ['a']);
    expect(refreshed, contains(true));
    expect(find.byType(EditFields), findsNothing);
    expect(service.posts.map((post) => post.name), ['New', 'New']);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('image and file controls wrap and malformed addresses remain available to correct', (tester) async {
    final urls = <String>[];
    await mount(tester, _scope(_Service()), FilePickerBar(urlPicked: urls.add), size: const Size(280, 550), scale: 2);
    expect(tester.takeException(), isNull);
    await tester.tap(find.textContaining('URL', findRichText: true).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://[');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('https://['), findsOneWidget);
    expect(urls, isEmpty);
    await tester.enterText(find.byType(TextField), 'https://art.example.invalid/ok');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(urls, ['https://art.example.invalid/ok']);
    await tester.pumpWidget(const SizedBox());
  });

  for (final year in [1895, 2026, 2150]) {
    testWidgets('dates from $year open and preserve the UTC part of day', (tester) async {
      final original = DateTime.utc(year, 8, 7, 16, 41, 32, 15, 16);
      DateTime? result;
      await mount(
        tester,
        _scope(_Service()),
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showAdaptiveDatePicker(context, initialDateTime: original),
            child: const Text('Open picker'),
          ),
        ),
        size: const Size(800, 720),
      );
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(result, original);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('invalid numeric edits block posting and back offers to retain a new draft', (tester) async {
    final service = _Service();
    final scope = _scope(service);
    await mount(
      tester,
      scope,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => Dialog(
              child: EditDialogSwitcher(
                id: 'a',
                options: {MetaEditOptions.general},
                itemUpdated: (_) {},
                refreshOnClose: (_) {},
              ),
            ),
          ),
          child: const Text('Open editor'),
        ),
      ),
      size: const Size(800, 720),
    );
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();
    final year = find.byWidgetPredicate((w) => w is TextField && w.controller?.text == '2008');
    expect(year, findsOneWidget);
    await tester.enterText(year, '');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(service.posts, isEmpty);
    expect(find.byType(EditFields), findsOneWidget);
    expect(find.text('Enter a valid number'), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard unsaved changes?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(EditFields), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear changes'));
    await tester.pumpAndSettle();
    expect(find.byType(EditFields), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing or refreshing during a tab switch does not resurrect discarded drafts', (tester) async {
    final service = _Service(), scope = _scope(service);
    await mount(
      tester,
      scope,
      EditDialogSwitcher(
        id: 'a',
        options: {MetaEditOptions.general, MetaEditOptions.advanced},
        itemUpdated: (_) {},
        refreshOnClose: (_) {},
      ),
      size: const Size(720, 760),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Tag test');
    await tester.pump();
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Tags').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'new tag');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(scope.read(editItemProvider).editedJson!['Tags'], ['one', 'two', 'new tag']);
    await tester.tap(find.text('General'));
    await tester.pumpAndSettle();
    expect(find.text('Tag test'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear changes'));
    await tester.pumpAndSettle();
    expect(find.text('Title a'), findsWidgets);
    expect(find.text('Tag test'), findsNothing);
    expect(scope.read(editItemProvider).editedJson!['Tags'], ['one', 'two']);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('primary-only mode waits for item data, retries empty failures and scrolls in landscape', (tester) async {
    final service = _Service();
    final scope = _scope(service);
    await mount(
      tester,
      scope,
      EditDialogSwitcher(id: 'a', options: {MetaEditOptions.primary}, itemUpdated: (_) {}, refreshOnClose: (_) {}),
      scale: 2,
      size: const Size(720, 320),
    );
    expect(service.covers, hasLength(1));
    service.covers.single.complete(Response(http.Response('', 503), null, error: 'do not display'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('do not display'), findsNothing);
    final retry = find.text('Retry');
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pump();
    expect(service.covers, hasLength(2));
    service.covers.last.complete(_ok(const RemoteImageResult(images: [])));
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing an image tab during a slow request cannot update a disposed widget', (tester) async {
    final service = _Service();
    final scope = _scope(service);
    await mount(
      tester,
      scope,
      EditDialogSwitcher(
        id: 'a',
        options: {MetaEditOptions.general, MetaEditOptions.primary},
        itemUpdated: (_) {},
        refreshOnClose: (_) {},
      ),
      size: const Size(640, 480),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Primary'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    expect(service.covers, hasLength(1));
    await tester.tap(find.text('General'));
    await tester.pumpAndSettle();
    service.covers.single.complete(_ok(const RemoteImageResult(images: [])));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(EditFields), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('reopening a tab shares the same in-flight and successful image query until the language changes', () async {
    final service = _Service();
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    await edit.fetchInformation('a');
    final reads = List.generate(8, (_) => edit.fetchRemoteImages());
    final issued = service.covers.length;
    for (final request in service.covers) {
      request.complete(_ok(const RemoteImageResult(images: [])));
    }
    await Future.wait(reads);
    expect(issued, 1);
    final followup = edit.fetchRemoteImages();
    if (service.covers.length > 1) service.covers.last.complete(_ok(const RemoteImageResult(images: [])));
    await followup;
    expect(service.covers, hasLength(1));
    edit.setIncludeImages(true);
    final retry = edit.fetchRemoteImages();
    expect(service.covers, hasLength(2));
    service.covers.last.complete(Response(http.Response('', 503), null));
    expect(await retry, isFalse);
    final next = edit.fetchRemoteImages();
    expect(service.covers, hasLength(3));
    service.covers.last.complete(_ok(const RemoteImageResult(images: [])));
    expect(await next, isTrue);
    await edit.fetchInformation('b');
    final fresh = edit.fetchRemoteImages();
    expect(service.covers, hasLength(4));
    service.covers.last.complete(_ok(const RemoteImageResult(images: [])));
    expect(await fresh, isTrue);
  });

  test('an older artwork lookup cannot reintroduce a deleted backdrop', () async {
    final service = _Service();
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    const first = ImageInfo(imageType: ImageType.backdrop, imageIndex: 0);
    service.images = Completer()..complete(_ok(<ImageInfo>[first]));
    await edit.fetchInformation('a');
    final image = scope.read(editItemProvider).backdrop.serverImages.first;
    final old = service.images = Completer<Response<List<ImageInfo>>>();
    final late = edit.refreshArtwork();
    service.images = Completer()..complete(_ok(<ImageInfo>[]));
    expect(await edit.deleteImage(ImageType.backdrop, image), isTrue);
    old.complete(_ok([first]));
    await late;
    expect(scope.read(editItemProvider).backdrop.serverImages, isEmpty);
  });

  test(
    'an image failure after uploading another artwork re-reads server image positions and keeps pending images',
    () async {
      final service = _Service()..failImage = 2;
      final scope = _scope(service);
      final edit = scope.read(editItemProvider.notifier);
      await edit.fetchInformation('a');
      edit.addCustomImages(ImageType.backdrop, [_image('first'), _image('second')]);
      const newImage = ImageInfo(imageType: ImageType.backdrop, imageIndex: 0);
      service.images = Completer()..complete(_ok(<ImageInfo>[newImage]));
      final result = await edit.saveInformation({MetaEditOptions.backdrops});
      expect(result?.isSuccess, isFalse);
      expect(scope.read(editItemProvider).backdrop.serverImages, hasLength(1));
      expect(scope.read(editItemProvider).backdrop.selection.single.url, endsWith('second'));
    },
  );

  test('custom uploads use the chosen type, retry only rejected data and skip unchanged text', () async {
    final service = _Service()..failImage = 1;
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    await edit.fetchInformation('a');
    final bytes = Uint8List.fromList([10, 8, 9]);
    final choice = EditingImageModel(providerName: 'file', imageData: bytes);
    edit.addCustomImages(ImageType.logo, [choice]);
    expect((await edit.saveInformation(MetaEditOptions.values.toSet()))?.isSuccess, isFalse);
    expect(scope.read(editItemProvider).logo.selected, same(choice));
    expect((await edit.saveInformation(MetaEditOptions.values.toSet()))?.isSuccess, isTrue);
    expect(service.writes, ['a:Logo:10,8,9', 'a:Logo:10,8,9']);
    expect(service.posts, isEmpty);
  });

  testWidgets('a large artwork result lays out only visible cards and navigation preserves the query', (tester) async {
    final service = _Service(), scope = _scope(service);
    await mount(
      tester,
      scope,
      EditDialogSwitcher(
        id: 'a',
        options: {MetaEditOptions.primary, MetaEditOptions.logo},
        itemUpdated: (_) {},
        refreshOnClose: (_) {},
      ),
      size: const Size(390, 620),
    );
    service.covers.single.complete(
      _ok(RemoteImageResult(images: List.generate(2048, (i) => RemoteImageInfo(providerName: 'Art $i')))),
    );
    await tester.pumpAndSettle();
    final count = find.byIcon(Icons.broken_image_outlined).evaluate().length;
    expect(count, inInclusiveRange(1, 32));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Logo'));
    await tester.pump();
    await tester.pump();
    expect(service.covers, hasLength(2));
    service.covers.last.complete(_ok(const RemoteImageResult(images: [])));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Primary'));
    await tester.pumpAndSettle();
    expect(service.covers, hasLength(2));
    expect(find.byIcon(Icons.broken_image_outlined), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  test('loading an editor overlaps independent details and artwork requests', () async {
    final service = _Service()..images = Completer();
    final notifier = _scope(service).read(editItemProvider.notifier);
    final loading = notifier.fetchInformation('a');
    await Future<void>.delayed(Duration.zero);
    final reads = service.metadataReads;
    service.images!.complete(_ok([]));
    await loading;
    expect(reads, 1);
  });

  test('restoring old edits twice keeps a pristine snapshot and missing locked fields are safe', () async {
    final scope = _scope(_Service());
    final edit = scope.read(editItemProvider.notifier);
    await edit.fetchInformation('a');
    final first = scope.read(editItemProvider).editedJson!;
    await edit.updateField(const MapEntry('Name', 'Changed'));
    expect(first['Name'], 'Title a');
    await edit.resetChanged();
    await edit.updateField(const MapEntry('Name', 'Changed twice'));
    await edit.updateField(const MapEntry('Overview', 'New'));
    expect(scope.read(editItemProvider).editedJson!['Overview'], 'New');
    await edit.resetChanged();
    expect(scope.read(editItemProvider).editedJson!['Name'], 'Title a');
    expect(edit.advancedFields!['LockedFields'], isA<Map>());
  });

  test('a slow response cannot replace the next item or restore an old login', () async {
    final service = _Service();
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    for (final logout in [false, true]) {
      final gate = service.delays['old'] = Completer();
      final old = edit.fetchInformation('old');
      if (logout) {
        scope.read(serverUrlProvider.notifier).state = 'https://next.example.invalid';
      } else {
        await edit.fetchInformation('new');
      }
      gate.complete(_item('old'));
      await old;
      expect(scope.read(editItemProvider).item?.id, logout ? isNull : 'new');
    }
  });

  test('late remote thumbnails cannot replace the language chosen last', () async {
    final service = _Service();
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    await edit.fetchInformation('a');
    final old = edit.fetchRemoteImages();
    edit.setIncludeImages(true);
    final current = edit.fetchRemoteImages();
    service.covers.last.complete(_ok(const RemoteImageResult(images: [RemoteImageInfo(providerName: 'fresh')])));
    await current;
    service.covers.first.complete(_ok(const RemoteImageResult(images: [RemoteImageInfo(providerName: 'old')])));
    await old;
    expect(scope.read(editItemProvider).primary.images.single.providerName, 'fresh');
  });

  test('advanced-only and image-only saves do not depend on the general tab', () async {
    final service = _Service();
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    await edit.fetchInformation('a');
    await edit.updateField(const MapEntry('Tags', ['verified']));
    expect((await edit.saveInformation({MetaEditOptions.advanced}))?.isSuccess, isTrue);
    expect(service.posts.single.tags, ['verified']);
    edit.selectImage(ImageType.primary, _image('cover'));
    expect((await edit.saveInformation({MetaEditOptions.primary}))?.isSuccess, isTrue);
    expect(service.writes, hasLength(1));
    expect(service.posts, hasLength(1));
  });

  test('double save and account changes cannot issue extra writes', () async {
    final service = _Service()..write = Completer();
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    await edit.fetchInformation('a');
    await edit.updateField(const MapEntry('Name', 'Saved'));
    edit.selectImage(ImageType.logo, _image('logo'));
    final jobs = List.generate(7, (_) => edit.saveInformation(MetaEditOptions.values.toSet()));
    scope.read(serverUrlProvider.notifier).state = 'https://other.example.invalid';
    service.write!.complete(_status(200));
    await Future.wait(jobs);
    expect(service.posts, hasLength(1));
    expect(service.writes, isEmpty);
    expect(scope.read(editItemProvider).item, isNull);
  });

  test('failed metadata blocks artwork and keeps edits with no server messages exposed', () async {
    final service = _Service()..postCode = 403;
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    await edit.fetchInformation('a');
    await edit.updateField(const MapEntry('Name', 'Draft'));
    edit.selectImage(ImageType.primary, _image('try'));
    final result = await edit.saveInformation(MetaEditOptions.values.toSet());
    expect(result?.isSuccess, isFalse);
    expect(result?.errorMessage, isNot(contains('private-failure')));
    expect(service.writes, isEmpty);
    expect(scope.read(editItemProvider).editedJson!['Name'], 'Draft');
    expect(scope.read(editItemProvider).saving, isFalse);
  });

  test('a partial image failure only retries unconfirmed jobs and retains the edit session', () async {
    final service = _Service()..failImage = 2;
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    await edit.fetchInformation('a');
    await edit.updateField(const MapEntry('Name', 'Revised'));
    edit.addCustomImages(ImageType.backdrop, [_image('1'), _image('2'), _image('3')]);
    final options = MetaEditOptions.values.toSet();
    final result = await edit.saveInformation(options);
    expect(result?.isSuccess, isFalse);
    expect(scope.read(editItemProvider).saving, isFalse);
    expect(service.writes, hasLength(2));
    service.failImage = null;
    expect((await edit.saveInformation(options))?.isSuccess, isTrue);
    expect(service.writes.map((s) => s.split('/').last), ['1', '2', '2', '3']);
    expect(service.posts, hasLength(1));
  });

  test('retrying a read failure after the server accepted edits does not post them again', () async {
    final service = _Service()..throwOnReload = true;
    final scope = _scope(service);
    final edit = scope.read(editItemProvider.notifier);
    await edit.fetchInformation('a');
    await edit.updateField(const MapEntry('Name', 'Changed'));
    final result = await edit.saveInformation({MetaEditOptions.general});
    expect(result?.isSuccess, isFalse);
    expect(scope.read(editItemProvider).saving, isFalse);
    service.throwOnReload = false;
    expect((await edit.saveInformation({MetaEditOptions.general}))?.isSuccess, isTrue);
    expect(service.posts, hasLength(1));
  });
}
