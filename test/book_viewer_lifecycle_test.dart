import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/book_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/book_viewer_provider.dart';
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';

BookModel _book(String id) => BookModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.book), null);

class _Paths extends PathProviderPlatform {
  _Paths(this.temp);
  final Directory temp;
  @override
  Future<String> getTemporaryPath() async => temp.path;
}

Response<String> _pages(List<String> names, {int status = 200}) {
  final zip = Archive();
  for (final (index, name) in names.indexed) {
    zip.addFile(ArchiveFile.bytes(name, [index + 1]));
  }
  return Response(http.Response.bytes(ZipEncoder().encode(zip), status), '');
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _User extends User {
  final marks = <(String, bool)>[];
  AccountModel _login(String id) => AccountModel(
    name: 'Reader',
    id: id,
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(serverId: 'library'),
  );
  @override
  AccountModel build() => _login('A');
  void change(String id) => state = _login(id);
  void privacy(bool? value) => state = state!.copyWith(incognitoMode: value);
  @override
  Future<Response<UserData>?> markAsPlayed(bool enable, String itemId) async {
    marks.add((itemId, enable));
    return null;
  }
}

class _Books implements JellyService {
  final waits = <String, Completer<Response<String>>>{};
  final downloads = <String>[];
  final reports = <(String?, int?)>[];
  Response<String> next = _pages(['1.jpg', '2.png', '3.webp']);
  bool failStop = false;
  Completer<void>? save;
  @override
  Future<Response<String>> itemsItemIdDownloadGet({String? itemId}) async {
    downloads.add(itemId!);
    return waits[itemId]?.future ?? Future.value(next);
  }

  @override
  Future<Response> sessionsPlayingStoppedPost({required PlaybackStopInfo? body}) async {
    reports.add((body?.itemId, body?.positionTicks));
    await save?.future;
    if (failStop) throw const SocketException('offline');
    return Response(http.Response('', 200), null);
  }

  @override
  dynamic noSuchMethod(Invocation call) => throw UnsupportedError('Unexpected ${call.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late ProviderContainer scope;
  late _Books service;
  late _User reader;
  late BookViewerNotifier books;
  late PathProviderPlatform oldPaths;
  BookViewerModel snapshot() => scope.read(bookViewerProvider);
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('jms-book-test-');
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(temp);
    service = _Books();
    reader = _User();
    scope = ProviderContainer(
      overrides: [
        jellyApiProvider.overrideWith(() => _Api(service)),
        userProvider.overrideWith(() => reader),
        serverUrlProvider.overrideWith((_) => 'https://library.example.invalid'),
        incognitoModeProvider.overrideWith((_) => false),
      ],
    );
    scope.read(userProvider);
    books = scope.read(bookViewerProvider.notifier);
  });
  tearDown(() async {
    scope.dispose();
    PathProviderPlatform.instance = oldPaths;
    if (await temp.exists()) await temp.delete(recursive: true);
  });
  Future<void> started(String id) async {
    for (var i = 0; i < 40 && !service.downloads.contains(id); i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(service.downloads, contains(id));
  }

  test('nested page names preserve archive order, controls skip non-images and stop cleans once', () async {
    service.next = _pages(['page.webp', 'notes.txt', 'folder/page.webp', 'last.PNG']);
    final pages = await books.fetchBook(_book('first'));
    expect(pages, hasLength(3));
    expect(
      [for (final file in pages!) await File(file).readAsBytes()],
      [
        [1],
        [3],
        [4],
      ],
    );
    await books.updatePlayback(2);
    await books.updatePlayback(2);
    await books.stopPlayback();
    await books.stopPlayback();
    expect(reader.marks, [('first', false)]);
    expect(snapshot().book, isNull);
    expect(service.reports.where((r) => r.$2 == 20000), hasLength(2));
    expect(temp.listSync(), isEmpty);
  });

  test('a failed chapter clears the previous pages and never sends a zero progress stop', () async {
    await books.fetchBook(_book('old'));
    await books.updatePlayback(2);
    service.next = _pages(['error.jpg'], status: 503);
    final opening = books.fetchBook(_book('failed'));
    final loading = snapshot();
    final pages = await opening;
    await books.stopPlayback();
    expect(loading.pages, isEmpty);
    expect(pages, isNull);
    expect(service.reports.every((r) => r.$1 == 'old'), isTrue);
    expect(temp.listSync(), isEmpty);
  });

  test('reopening a pending book shares its download, a newer chapter wins and keeps its own files', () async {
    final gate = service.waits['old'] = Completer();
    final first = books.fetchBook(_book('old'));
    await started('old');
    final duplicate = books.fetchBook(_book('old'));
    await Future<void>.delayed(Duration.zero);
    final latest = await books.fetchBook(_book('new'));
    gate.complete(_pages(['old.jpg']));
    final old = await Future.wait([first, duplicate]);
    expect(old, [null, null]);
    expect(service.downloads, ['old', 'new']);
    expect(snapshot().book?.id, 'new');
    expect(snapshot().pages, latest);
    expect(latest, hasLength(3));
    expect(service.reports, isEmpty);
    expect(temp.listSync(), hasLength(1));
    await books.stopPlayback();
  });

  test('closing while loading discards the response and does not overwrite progress', () async {
    final gate = service.waits['delayed'] = Completer();
    final pending = books.fetchBook(_book('delayed'));
    await started('delayed');
    await books.stopPlayback();
    gate.complete(service.next);
    expect(await pending, isNull);
    expect(snapshot().pages, isEmpty);
    expect(snapshot().loading, isFalse);
    expect(service.reports, isEmpty);
    expect(temp.listSync(), isEmpty);
  });

  test('switching accounts and back cannot resurrect old pages', () async {
    final gate = service.waits['delayed'] = Completer();
    final pending = books.fetchBook(_book('delayed'));
    await started('delayed');
    reader.change('B');
    snapshot();
    reader.change('A');
    snapshot();
    gate.complete(service.next);
    expect(await pending, isNull);
    expect(snapshot().book, isNull);
    expect(temp.listSync(), isEmpty);
  });

  test('offline progress write does not leave a broken viewer or prevent opening the next chapter', () async {
    await books.fetchBook(_book('old'));
    service.failStop = true;
    await books.updatePlayback(1);
    expect(await books.fetchBook(_book('new')), hasLength(3));
    expect(snapshot().loading, isFalse);
    await books.stopPlayback();
    expect(temp.listSync(), isEmpty);
  });

  test('empty archive is retryable and cancellation leaves no files', () async {
    service.next = _pages(['readme.txt']);
    await books.fetchBook(_book('retry'));
    expect(snapshot().pages, isEmpty);
    expect(temp.listSync(), isEmpty);
    service.next = _pages(['1.jpg']);
    expect(await books.fetchBook(_book('retry')), hasLength(1));
    await books.updatePlayback(1);
    await books.fetchBook(null);
    expect(snapshot().loading, isFalse);
    expect(snapshot().book, isNull);
    expect(reader.marks, [('retry', true)]);
    expect(temp.listSync(), isEmpty);
  });

  test('rapid page changes coalesce while a previous save is pending', () async {
    service.next = _pages([for (var i = 0; i < 100; i++) 'page-$i.jpg']);
    await books.fetchBook(_book('fast'));
    final gate = service.save = Completer();
    final turns = [for (var i = 1; i <= 80; i++) books.updatePlayback(i)];
    final before = service.reports.length;
    gate.complete();
    await Future.wait(turns);
    expect(before, 1);
    expect(service.reports, [('fast', 10000), ('fast', 800000)]);
    expect(snapshot().currentPage, 80);
    await books.stopPlayback();
    expect(reader.marks, [('fast', false)]);
  });

  test('a slow previous progress write does not delay fetching the next chapter', () async {
    await books.fetchBook(_book('slow'));
    final gate = service.save = Completer();
    final first = books.updatePlayback(1);
    final second = books.fetchBook(_book('next'));
    await Future<void>.delayed(Duration.zero);
    final fetching = service.downloads.contains('next');
    gate.complete();
    await first;
    expect(await second, hasLength(3));
    await books.stopPlayback();
    expect(fetching, isTrue);
    expect(temp.listSync(), isEmpty);
  });

  test('opening a book without reading a page never resets existing progress on close', () async {
    await books.fetchBook(_book('cover'));
    await books.stopPlayback();
    expect(service.reports, isEmpty);
    expect(reader.marks, isEmpty);
    expect(temp.listSync(), isEmpty);
  });

  test('opening private mode before closing suppresses late queued progress even after leaving private mode', () async {
    await books.fetchBook(_book('paused'));
    final gate = service.save = Completer();
    final turns = [books.updatePlayback(1), books.updatePlayback(2)];
    scope.read(incognitoModeProvider.notifier).state = true;
    scope.read(incognitoModeProvider.notifier).state = false;
    gate.complete();
    await Future.wait(turns);
    await books.stopPlayback();
    expect(service.reports, [('paused', 10000)]);
    expect(reader.marks, isEmpty);
    expect(temp.listSync(), isEmpty);
  });

  test('a closed book cannot resume a pending save across a private session', () async {
    await books.fetchBook(_book('stopping'));
    final gate = service.save = Completer();
    final save = books.updatePlayback(2);
    final closing = books.stopPlayback();
    scope.read(incognitoModeProvider.notifier).state = true;
    scope.read(incognitoModeProvider.notifier).state = false;
    gate.complete();
    await save;
    await closing;
    expect(service.reports, [('stopping', 20000)]);
    expect(reader.marks, isEmpty);
    expect(temp.listSync(), isEmpty);
  });

  test('account privacy changes cancel queued pages without disabling progress on the next book', () async {
    await books.fetchBook(_book('shared'));
    final gate = service.save = Completer();
    final turns = [books.updatePlayback(1), books.updatePlayback(2)];
    reader.privacy(true);
    reader.privacy(null);
    gate.complete();
    await Future.wait(turns);
    await books.fetchBook(_book('visible'));
    await books.updatePlayback(2);
    await books.stopPlayback();
    expect(service.reports, [('shared', 10000), ('visible', 20000), ('visible', 20000)]);
    expect(reader.marks, [('visible', false)]);
    expect(temp.listSync(), isEmpty);
  });

  test('turning off private mode later never publishes the chapter just read privately', () async {
    scope.read(incognitoModeProvider.notifier).state = true;
    await books.fetchBook(_book('hidden'));
    await books.updatePlayback(2);
    scope.read(incognitoModeProvider.notifier).state = false;
    await books.stopPlayback();
    expect(service.reports, isEmpty);
    expect(reader.marks, isEmpty);
  });

  test('private reading does not change the server watched flag', () async {
    scope.read(incognitoModeProvider.notifier).state = true;
    await books.fetchBook(_book('private'));
    await books.updatePlayback(3);
    await books.stopPlayback();
    expect(reader.marks, isEmpty);
    expect(service.reports, isEmpty);
    expect(temp.listSync(), isEmpty);
  });
}
