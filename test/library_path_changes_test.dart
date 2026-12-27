import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/control_panel/control_libraries_provider.dart';
import 'package:jms/providers/user_provider.dart';

import 'linux_connectivity_http_fallback_test.dart' show FixtureUser, ProbeBackend, healthy, waitForProbe, withFixture;

const _name = '動畫 & TV';
const _old = '/first + &/A #1';
const _new = '/next/動畫 #2';
const _base = '/Library/VirtualFolders';

class _Server {
  final paths = {_old};
  final writes = <String>[];
  bool sameName = false, ignoreAdd = false, timeout = false, failRemove = false, enabled = true;
  void Function()? afterAdd;

  http.Response reply(Object body) =>
      http.Response.bytes(utf8.encode(json.encode(body)), 200, headers: {'content-type': 'application/json'});
  http.Response handle(http.Request request) {
    final url = request.url;
    if (url.path.endsWith('/System/Info/Public')) return healthy();
    if (url.path.startsWith('/Localization/')) return reply([]);
    if (url.path == '/Libraries/AvailableOptions') return reply({});
    if (url.path == _base && request.method == 'GET') {
      final folder = {
        'Name': _name,
        'ItemId': 'a',
        'CollectionType': 'movies',
        'Locations': paths.toList(),
        'LibraryOptions': {
          'Enabled': enabled,
          'PathInfos': [
            for (final p in paths) {'Path': p},
          ],
        },
      };
      return reply([
        folder,
        if (sameName) {...folder, 'ItemId': 'b'},
      ]);
    }
    if (url.path == '$_base/LibraryOptions' && request.method == 'POST') {
      final body = json.decode(utf8.decode(request.bodyBytes)) as Map;
      expect(body['Id'], 'a');
      enabled = body['LibraryOptions']['Enabled'] as bool;
      writes.add('options');
      return http.Response('', 204);
    }
    expect(url.path, '$_base/Paths');
    if (request.method == 'POST') {
      final body = json.decode(utf8.decode(request.bodyBytes)) as Map;
      expect(body['Name'], _name);
      expect(body['PathInfo']['Path'], _new);
      writes.add('add');
      if (!ignoreAdd) paths.add(_new);
      afterAdd?.call();
      if (timeout) throw TimeoutException('response lost');
    } else {
      expect(request.method, 'DELETE');
      expect(url.queryParameters['name'], _name);
      expect(url.queryParameters['path'], _old);
      writes.add('remove');
      if (failRemove) return http.Response('', 503);
      paths.remove(_old);
    }
    return http.Response('', 204);
  }
}

Future<void> _draft(Future<void> Function(_Server, ProviderContainer, ControlLibraries) run) async {
  final server = _Server();
  await withFixture(ProbeBackend(results: [ConnectivityResult.wifi]), server.handle, (scope) async {
    await waitForProbe(scope);
    scope.listen(controlLibrariesProvider, (_, _) {});
    final editor = scope.read(controlLibrariesProvider.notifier);
    await editor.fetchInfo();
    await editor.selectLibrary(scope.read(controlLibrariesProvider).availableLibraries.single);
    expect(scope.read(controlLibrariesProvider).activeFolder!.locations, [_old]);
    await editor.updateLibraryLocations('a', [_new]);
    await run(server, scope, editor);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'changed paths cannot report success or write with an unconfirmed settings form',
    () => _draft((server, scope, editor) async {
      final draft = scope.read(controlLibrariesProvider).activeFolder!;
      expect(await editor.commitLibraryOptions('a', draft.libraryOptions), isNot(LibrarySaveResult.saved));
      expect(server.writes, isEmpty);
    }),
  );
  for (final type in [CollectionTypeOptions.musicvideos, CollectionTypeOptions.boxsets, CollectionTypeOptions.mixed]) {
    test('create keeps the selected collection type ${type.name}', () async {
      final writes = <Uri>[];
      await withFixture(
        ProbeBackend(results: [ConnectivityResult.wifi]),
        (request) {
          if (request.url.path.endsWith('/System/Info/Public')) return healthy();
          expect(request.method, 'POST');
          expect(request.url.path, _base);
          writes.add(request.url);
          return http.Response('', 204);
        },
        (scope) async {
          await waitForProbe(scope);
          await scope
              .read(jellyApiProvider)
              .virtualFoldersPost(
                newFolder: VirtualFolderInfo(name: _name, collectionType: type, locations: const [_old]),
              );
          expect(writes.single.queryParameters['collectionType'], type.value);
        },
      );
    });
  }

  Future<LibrarySaveResult> save(ProviderContainer scope, ControlLibraries editor) {
    final folder = scope.read(controlLibrariesProvider).activeFolder!;
    return editor.commitLibraryOptions('a', folder.libraryOptions, confirmed: folder);
  }

  for (final failure in ['partial', 'lost reply']) {
    test(
      'reverting a draft locally cannot hide a previously unverified addition ($failure)',
      () => _draft((server, scope, editor) async {
        server.timeout = failure == 'lost reply';
        server.failRemove = failure == 'partial';
        expect(await save(scope, editor), LibrarySaveResult.unverified);
        expect(server.paths, {_old, _new});
        final writes = server.writes.length;
        await editor.updateLibraryLocations('a', [_old]);
        expect(await save(scope, editor), LibrarySaveResult.unverified);
        expect(server.writes, hasLength(writes));
        await editor.fetchInfo(clearSelected: true);
        await editor.selectLibrary(scope.read(controlLibrariesProvider).availableLibraries.single);
        expect(scope.read(controlLibrariesProvider).activeFolder!.locations, containsAll([_old, _new]));
      }),
    );
  }

  test(
    'a path swap verifies the added directory before unlinking the original',
    () => _draft((server, scope, editor) async {
      final plan = editor.pathChanges!;
      expect(plan.added, {_new});
      expect(plan.removed, {_old});
      expect(await save(scope, editor), LibrarySaveResult.saved);
      expect(server.writes, ['add', 'remove']);
      expect(server.paths, {_new});
      expect(editor.pathChanges, isNull);
      expect(scope.read(controlLibrariesProvider).activeFolder?.libraryOptions?.pathInfos?.single.path, _new);
    }),
  );

  test(
    'settings and paths are both saved, without overwriting new path info',
    () => _draft((server, scope, editor) async {
      final options = scope.read(controlLibrariesProvider).activeFolder!.libraryOptions!;
      await editor.updateSelectedLibraryOptions(options.copyWith(enabled: false));
      expect(await save(scope, editor), LibrarySaveResult.saved);
      expect(server.writes, ['options', 'add', 'remove']);
      expect(server.enabled, isFalse);
      expect(server.paths, {_new});
    }),
  );

  test(
    'edits made while confirmation is open require reviewing the new paths',
    () => _draft((server, scope, editor) async {
      final approved = scope.read(controlLibrariesProvider).activeFolder!;
      await editor.updateLibraryLocations('a', [_new, 'third']);
      expect(
        await editor.commitLibraryOptions('a', approved.libraryOptions, confirmed: approved),
        LibrarySaveResult.stale,
      );
      expect(server.writes, isEmpty);
    }),
  );

  for (final change in [
    'same name',
    'remote edit',
    'permission',
    'missing add',
    'account change',
    'lost reply',
    'partial',
  ]) {
    test(
      'library paths stay recoverable after $change',
      () => _draft((server, scope, editor) async {
        switch (change) {
          case 'same name':
            server.sameName = true;
          case 'remote edit':
            server.paths.add('new elsewhere');
          case 'permission':
            server.enabled = false;
          case 'missing add':
            server.ignoreAdd = true;
          case 'account change':
            server.afterAdd = () => (scope.read(userProvider.notifier) as FixtureUser).signOut();
          case 'lost reply':
            server.timeout = true;
          case 'partial':
            server.failRemove = true;
        }
        final result = await save(scope, editor);
        expect(result, change == 'account change' ? LibrarySaveResult.stale : LibrarySaveResult.unverified);
        expect(server.paths, contains(_old));
        expect(server.writes, switch (change) {
          'same name' || 'remote edit' || 'permission' => <String>[],
          'partial' => ['add', 'remove'],
          _ => ['add'],
        });
        if (change == 'partial' || change == 'lost reply') {
          server.timeout = false;
          server.failRemove = false;
          expect(await save(scope, editor), LibrarySaveResult.saved);
          expect(server.writes.where((op) => op == 'add'), hasLength(1));
          expect(server.paths, {_new});
        }
      }),
    );
  }
}
