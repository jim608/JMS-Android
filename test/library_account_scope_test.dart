import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/control_panel/control_libraries_provider.dart';
import 'package:jms/providers/directory_browser_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';

const folders = [
  VirtualFolderInfo(
    itemId: 'a',
    name: 'A',
    collectionType: CollectionTypeOptions.movies,
    libraryOptions: LibraryOptions(enabled: true),
  ),
  VirtualFolderInfo(
    itemId: 'b',
    name: 'B',
    collectionType: CollectionTypeOptions.music,
    libraryOptions: LibraryOptions(),
  ),
];
Response<T> ok<T>(T body) => Response<T>(http.Response('', 200), body);

class _Service extends Fake implements JellyService {
  int lists = 0, countries = 0, options = 0, creates = 0, updates = 0;
  Completer<void>? listGate, optionsGate, culturesGate, createGate;
  Completer<void>? pathGate;
  int driveCalls = 0;
  LibraryOptionsResultDto available = const LibraryOptionsResultDto();
  String parent = '/media';
  bool reject = false;
  String responseType = 'application/json';
  @override
  Future<Response<String>> parentPathGet(String path) async =>
      Response(http.Response('', 200, headers: {'content-type': responseType}), parent);
  @override
  Future<Response<List<FileSystemEntryInfo>>> directoryContentsGet({
    required String? path,
    bool? includeFiles,
    bool? includeDirectories,
  }) async => ok([if (path == '/') const FileSystemEntryInfo(path: '/media')]);
  @override
  Future<Response<DefaultDirectoryBrowserInfoDto>> defaultDirectoryGet() async {
    await pathGate?.future;
    return ok(const DefaultDirectoryBrowserInfoDto(path: 'old-path'));
  }

  @override
  Future<Response<List<FileSystemEntryInfo>>> getDriveLocations() async {
    driveCalls++;
    return ok([const FileSystemEntryInfo(path: 'test-drive')]);
  }

  @override
  Future<Response<List<CultureDto>>> localizationCulturesGet() async {
    await culturesGate?.future;
    return ok([const CultureDto(name: 'A')]);
  }

  @override
  Future<Response<List<CountryInfo>>> localizationCountriesGet() async {
    countries++;
    return ok(<CountryInfo>[]);
  }

  @override
  Future<Response<List<VirtualFolderInfo>>> libraryVirtualFoldersGet() async {
    lists++;
    await listGate?.future;
    if (reject) return Response(http.Response('', 503), null);
    return ok(folders);
  }

  @override
  Future<Response<LibraryOptionsResultDto>> librariesAvailableOptionsGet({
    LibrariesAvailableOptionsGetLibraryContentType? libraryContentType,
    bool? isNewLibrary,
  }) async {
    options++;
    await optionsGate?.future;
    return ok(available);
  }

  @override
  Future<Response<dynamic>> virtualFoldersUpdate({required String id, required LibraryOptions? libraryOptions}) async {
    updates++;
    return ok(null);
  }

  @override
  Future<Response<dynamic>> virtualFoldersPost({required VirtualFolderInfo newFolder, bool? refreshLibrary}) async {
    creates++;
    await createGate?.future;
    return ok(null);
  }
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'Fixture',
    id: 'first',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(url: 'https://library.example.invalid'),
  );

  void restart() => ref.resetAccountViews();

  void select(String id, {String token = ''}) => state = state!.copyWith(
    id: id,
    credentials: state!.credentials.copyWith(token: token),
  );
}

void main() {
  late ProviderContainer scope;
  late ControlLibraries control;
  late _Service service;
  ControlLibrariesModel current() => scope.read(controlLibrariesProvider);
  setUp(() {
    service = _Service();
    scope = ProviderContainer.test(
      overrides: [
        jellyApiProvider.overrideWith(() => _Api(service)),
        userProvider.overrideWith(_User.new),
        serverUrlProvider.overrideWith((_) => 'https://one.example.invalid'),
      ],
    );
    scope.listen(controlLibrariesProvider, (_, _) {});
    control = scope.read(controlLibrariesProvider.notifier);
  });

  void change(String reason) {
    final user = scope.read(userProvider.notifier) as _User;
    switch (reason) {
      case 'account':
        user.select('second');
      case 'ABA':
        user
          ..select('second')
          ..select('first');
      case 'credentials':
        user.select('first', token: 'another');
      case 'server':
        scope.read(serverUrlProvider.notifier).state = 'https://two.example.invalid';
      case 'restart':
        user.restart();
    }
  }

  for (final reason in ['account', 'ABA', 'credentials', 'server', 'restart']) {
    test('forget the unnamed draft and any late lookups on $reason', () async {
      await control.createNewLibrary();
      expect(current().selectedLibrary, isNull);
      final gate = service.culturesGate = Completer<void>();
      final refresh = control.fetchInfo();
      change(reason);
      gate.complete();
      await refresh;
      expect(current().newVirtualFolder, isNull);
      expect(current().availableLibraries, isEmpty);
      expect(service.countries, 0);
    });
  }

  for (final (wire, mime, expected) in [
    ('"/media"', 'application/json; charset=utf-8', '/media'),
    (r'"/my\"quotes"', 'application/json', '/my"quotes'),
    (r'/my"quotes', 'text/plain', '/my"quotes'),
    (r'"/media"', 'text/plain', '"/media"'),
    (r'/media', 'application/json', '/media'),
  ]) {
    test('parent path is decoded just once for $wire as $mime', () async {
      service.parent = wire;
      service.responseType = mime;
      scope.listen(directoryBrowserProvider, (_, _) {});
      await scope.read(directoryBrowserProvider.notifier).fetchFolders('/media/folder');
      expect(scope.read(directoryBrowserProvider).parentFolder, expected);
    });
  }
  test('selecting a filesystem root loads its children, not another list of drives', () async {
    service.parent = '';
    scope.listen(directoryBrowserProvider, (_, _) {});
    await scope.read(directoryBrowserProvider.notifier).fetchFolders('/');
    final result = scope.read(directoryBrowserProvider);
    expect(result.paths, ['/media']);
    expect(result.currentPath, '/');
    expect(service.driveCalls, 0);
  });
  test('a retired login can reject an in-flight list without surfacing an error to its replacement', () async {
    final gate = service.listGate = Completer<void>();
    final refresh = control.fetchInfo();
    await Future<void>.delayed(Duration.zero);
    expect(service.lists, 1);
    change('account');
    gate.completeError(StateError('Jellyfin request session changed'));
    await refresh;
    expect(current().availableLibraries, isEmpty);
  });
  test('an unavailable folder leaves the old selection and settings intact', () async {
    await control.fetchInfo();
    await control.selectLibrary(current().availableLibraries.first);
    await control.updateSelectedLibraryOptions(const LibraryOptions(enabled: false));
    service.reject = true;
    await control.selectLibrary(current().availableLibraries.last);
    expect(current().selectedLibrary?.id, 'a');
    expect(current().activeFolder?.libraryOptions?.enabled, isFalse);
  });
  test('refresh during selection cannot roll back a newer library', () async {
    await control.fetchInfo();
    await control.selectLibrary(current().availableLibraries.first);
    final gate = service.listGate = Completer<void>();
    final choice = control.selectLibrary(current().availableLibraries.last);
    service.listGate = null;
    final wait = service.optionsGate = Completer<void>();
    final refreshing = control.fetchInfo();
    await Future<void>.delayed(Duration.zero);
    service.optionsGate = null;
    gate.complete();
    await choice;
    expect(current().selectedLibrary?.id, 'b');
    wait.complete();
    await refreshing;
    expect(current().selectedLibrary?.id, 'b');
  });
  test('an old directory reply cannot replace root or repopulate a reset browser', () async {
    scope.listen(directoryBrowserProvider, (_, _) {});
    final browser = scope.read(directoryBrowserProvider.notifier);
    final gate = service.pathGate = Completer<void>();
    final slow = browser.fetchFolders(null);
    await browser.moveToRoot();
    expect(scope.read(directoryBrowserProvider).paths, ['test-drive']);
    gate.complete();
    await slow;
    expect(scope.read(directoryBrowserProvider).currentPath, isNull);
    expect(service.driveCalls, 1);
    change('ABA');
    expect(scope.read(directoryBrowserProvider), const DirectoryBrowserModel());
  });

  test('an account change during directory lookup prevents the follow-up request', () async {
    scope.listen(directoryBrowserProvider, (_, _) {});
    final gate = service.pathGate = Completer<void>();
    final slow = scope.read(directoryBrowserProvider.notifier).fetchFolders(null);
    change('restart');
    gate.complete();
    await slow;
    expect(service.driveCalls, 0);
    expect(scope.read(directoryBrowserProvider), const DirectoryBrowserModel());
  });
  test('pull to refresh keeps unsaved options from the current editor', () async {
    await control.fetchInfo();
    await control.selectLibrary(current().availableLibraries.first);
    await control.updateSelectedLibraryOptions(const LibraryOptions(enabled: false));
    await control.fetchInfo();
    expect(current().virtualFolders.first.libraryOptions?.enabled, isFalse);
  });

  test('folders without a server ID cannot be saved or selected after replacing the account', () async {
    await control.fetchInfo();
    final first = current().availableLibraries.first;
    expect(first.serverId, isEmpty);
    await control.selectLibrary(first);
    final options = current().virtualFolders.first.libraryOptions;
    final gate = service.listGate = Completer<void>();
    final select = control.selectLibrary(current().availableLibraries.last);
    change('ABA');
    gate.complete();
    await select;
    expect(current().selectedLibrary, isNull);
    expect(current().cultures, isEmpty);
    expect(service.options, 1);
    await control.commitLibraryOptions(first.id, options);
    expect(service.updates, 0);
  });

  test('a slower selection cannot replace a more recent selection', () async {
    await control.fetchInfo();
    final gate = service.listGate = Completer<void>();
    final slow = control.selectLibrary(current().availableLibraries.first);
    service.listGate = null;
    await control.selectLibrary(current().availableLibraries.last);
    gate.complete();
    await slow;
    expect(current().selectedLibrary?.id, 'b');
    expect(service.options, 1);
  });
  test('a refresh started before saving cannot restore an older folder snapshot', () async {
    await control.fetchInfo();
    await control.selectLibrary(current().availableLibraries.first);
    await control.updateSelectedLibraryOptions(const LibraryOptions(enabled: false));
    final gate = service.listGate = Completer<void>();
    final previous = control.fetchInfo();
    await Future<void>.delayed(Duration.zero);
    expect(service.lists, 3);
    expect(await control.commitLibraryOptions('a', current().activeFolder!.libraryOptions), LibrarySaveResult.saved);
    gate.complete();
    await previous;
    expect(current().activeFolder?.libraryOptions?.enabled, isFalse);
  });

  test('refreshing the active library reuses the folder response', () async {
    await control.fetchInfo();
    await control.selectLibrary(current().availableLibraries.first);
    final lists = service.lists;
    await control.fetchInfo();
    expect(service.lists - lists, 1);
    expect(current().selectedLibrary?.id, 'a');
    expect(current().virtualFolders, folders);
    await control.commitLibraryOptions('a', current().virtualFolders.first.libraryOptions);
    expect(service.updates, 1);
  });
  for (final success in [true, false]) {
    test('an unresolved type choice cannot submit the previous type (success $success)', () async {
      await control.createNewLibrary();
      final first = current().newVirtualFolder!.copyWith(
        name: 'One',
        collectionType: CollectionTypeOptions.movies,
        locations: ['fictional'],
      );
      await control.updateNewFolder(first);
      expect(current().isSaveAble, isTrue);
      final gate = service.optionsGate = Completer<void>();
      final slow = control.updateNewLibraryType(CollectionTypeOptions.music);
      final wasReady = current().isSaveAble;
      await control.commitLibraryOptions(null, first.libraryOptions);
      if (success) {
        gate.complete();
      } else {
        gate.completeError(Exception('connection lost'));
      }
      await slow;
      expect(wasReady, isFalse);
      expect(service.creates, 0);
      expect(current().isSaveAble, success);
      expect(current().newVirtualFolder!.name, 'One');
      if (!success) {
        service.optionsGate = null;
        await control.updateNewLibraryType(CollectionTypeOptions.music);
        expect(current().isSaveAble, isTrue);
      }
      expect(current().newVirtualFolder!.collectionType, CollectionTypeOptions.music);
    });
  }

  test('every offered new library type exposes its matching settings after loading', () async {
    await control.createNewLibrary();
    expect(current().currentCollectionType, isNull);
    for (final option in CollectionTypeOptions.values) {
      if (option == CollectionTypeOptions.swaggerGeneratedUnknown) continue;
      await control.updateNewLibraryType(option);
      expect(current().typeLoad, LibraryTypeLoad.ready);
      expect(current().newVirtualFolder?.collectionType, option);
      expect(
        current().currentCollectionType?.value,
        option == CollectionTypeOptions.mixed ? 'folders' : option.value,
        reason: 'Show settings for ${option.name}',
      );
    }
  });

  test('unrecognized content cannot silently create a mixed library', () async {
    await control.createNewLibrary();
    await control.updateNewFolder(
      current().newVirtualFolder!.copyWith(
        name: 'New',
        collectionType: CollectionTypeOptions.swaggerGeneratedUnknown,
        locations: ['fictional'],
      ),
    );
    final draft = current().newVirtualFolder!;
    expect(current().isSaveAble, isFalse);
    await control.commitLibraryOptions(null, draft.libraryOptions);
    expect(service.creates, 0);
  });

  test('new libraries enable only default savers and keep disabled readers separate', () async {
    service.available = const LibraryOptionsResultDto(
      metadataSavers: [
        LibraryOptionInfoDto(name: 'Enabled writer', defaultEnabled: true),
        LibraryOptionInfoDto(name: 'Optional writer', defaultEnabled: false),
        LibraryOptionInfoDto(name: 'Undecided writer'),
      ],
      metadataReaders: [
        LibraryOptionInfoDto(name: 'Enabled reader', defaultEnabled: true),
        LibraryOptionInfoDto(name: 'Disabled reader', defaultEnabled: false),
      ],
    );
    await control.createNewLibrary();
    await control.updateNewLibraryType(CollectionTypeOptions.movies);
    final options = current().activeFolder!.libraryOptions!;
    expect(options.localMetadataReaderOrder, ['Enabled reader', 'Disabled reader']);
    expect(options.disabledLocalMetadataReaders, ['Disabled reader']);
    expect(options.metadataSavers, ['Enabled writer']);
    expect(current().metadataSaverNames, ['Enabled writer', 'Optional writer', 'Undecided writer']);
    await control.updateNewFolder(
      current().activeFolder!.copyWith(
        libraryOptions: options.copyWith(metadataSavers: ['Optional writer', 'Older writer']),
      ),
    );
    expect(current().metadataSaverNames, ['Enabled writer', 'Optional writer', 'Undecided writer', 'Older writer']);
  });

  test('slow type response cannot overwrite the new folder type', () async {
    await control.createNewLibrary();
    final gate = service.optionsGate = Completer<void>();
    final slow = control.updateNewLibraryType(CollectionTypeOptions.movies);
    service.optionsGate = null;
    await control.updateNewLibraryType(CollectionTypeOptions.music);
    gate.complete();
    await slow;
    expect(current().newVirtualFolder?.collectionType, CollectionTypeOptions.music);
  });
  test('a type reply after Cancel does not restore the draft or crash', () async {
    await control.createNewLibrary();
    final gate = service.optionsGate = Completer<void>();
    final slow = control.updateNewLibraryType(CollectionTypeOptions.movies);
    await control.fetchInfo(clearSelected: true);
    gate.complete();
    await slow;
    expect(current().newVirtualFolder, isNull);
  });
  test('a late response after creating a library belongs to the submitted draft only', () async {
    await control.createNewLibrary();
    final first = current().newVirtualFolder!.copyWith(
      name: 'One',
      collectionType: CollectionTypeOptions.movies,
      locations: ['fictional'],
    );
    await control.updateNewFolder(first);
    final gate = service.createGate = Completer<void>();
    final saved = control.commitLibraryOptions(null, first.libraryOptions);
    expect(service.creates, 1);
    await control.fetchInfo(clearSelected: true);
    await control.createNewLibrary();
    await control.updateNewFolder(current().newVirtualFolder!.copyWith(name: 'Two'));
    gate.complete();
    await saved;
    expect(current().newVirtualFolder?.name, 'Two');
  });
}
