import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jms/util/update_checker.dart';

import 'jms_update_test.dart' as fixture;

Map<String, dynamic> entry(int n, {bool draft = false, bool preview = false, String? notes}) {
  final item = fixture.release(draft: draft, prerelease: preview);
  item['tag_name'] = 'v$n';
  item['body'] = notes ?? 'Notes $n';
  for (final asset in item['assets'] as List) {
    asset['browser_download_url'] = (asset['browser_download_url'] as String).replaceFirst('/v6/', '/v$n/');
  }
  return item;
}

void main() {
  final requests = <Uri>[];
  setUp(requests.clear);

  UpdateChecker makeChecker(List<dynamic> page, {List<dynamic>? older, int? broken, int? incompatible}) {
    final checker = UpdateChecker(
      source: fixture.source,
      client: MockClient((request) async {
        final uri = request.url;
        requests.add(uri);
        if (uri.host == 'api.github.com') {
          if (uri.queryParameters.containsKey('page')) {
            if (older == null) return http.Response('missing', 404);
            return http.Response(jsonEncode(older), 200);
          }
          return http.Response(jsonEncode(page), 200);
        }
        final n = int.parse(uri.pathSegments[4].substring(1));
        final manifest = fixture.manifest(code: 2000 + n);
        manifest['versionName'] = '0.11.1-jms.$n';
        if (n == incompatible) manifest['minSdk'] = 36;
        if (n == broken) manifest['apk']['size'] = 200;
        return http.Response(jsonEncode(manifest), 200);
      }),
    );
    addTearDown(checker.close);
    return checker;
  }

  test('version gaps collect only compatible, newer, published releases without changing the download', () async {
    final checker = makeChecker([
      entry(7),
      entry(5),
      entry(9),
      entry(8, draft: true),
      entry(6),
      entry(4),
      entry(11, preview: true),
      entry(10),
      entry(7, notes: 'duplicate'),
    ], incompatible: 10);
    final result = await checker.check(fixture.device);
    final newest = result.release!;
    expect(result.status, UpdateStatus.available);
    expect(newest.manifest.versionCode, 2009);
    expect(newest.apkUrl.pathSegments[4], 'v9');
    expect(newest.changelog, 'Notes 9');
    expect(newest.notes.map((note) => note.body), ['Notes 9', 'Notes 7', 'Notes 6']);
    expect(newest.hasOlderNotes, isFalse);
    expect(requests.where((u) => u.host == 'api.github.com'), hasLength(1));
  });

  test('a prerelease upgrade includes intervening stable changes even when the newest body is empty', () async {
    final checker = makeChecker([entry(9, preview: true, notes: ' '), entry(7), entry(6, preview: true)]);
    final newest = (await checker.check(fixture.device, prerelease: true)).release!;
    expect(newest.manifest.versionCode, 2009);
    expect(newest.notes.map((n) => n.version), ['0.11.1-jms.7', '0.11.1-jms.6']);
  });

  test('an installed version on the first page avoids extra requests', () async {
    final checker = makeChecker([for (var i = 24; i >= 5; i--) entry(i)]);
    final newest = (await checker.check(fixture.device)).release!;
    expect(newest.hasOlderNotes, isFalse);
    final count = requests.length;
    expect(await checker.loadUpdateNotes(newest, fixture.device, prerelease: false), hasLength(19));
    expect(requests, hasLength(count));
  });

  test('older pages are lazy, validated, de-duplicated, and never replace a verified candidate', () async {
    final checker = makeChecker(
      [for (var i = 29; i >= 10; i--) entry(i)],
      older: [entry(10), entry(9, preview: true), entry(7), entry(4), entry(6), entry(31)],
    );
    final newest = (await checker.check(fixture.device)).release!;
    expect(newest.hasOlderNotes, isTrue);
    expect(requests, hasLength(21));
    final cachedKeys = checker.cache.keys.toList();
    final notes = await checker.loadUpdateNotes(newest, fixture.device, prerelease: false);
    expect(requests.where((u) => u.host == 'api.github.com'), hasLength(2));
    expect(notes.map((n) => n.versionCode), [for (var i = 2029; i >= 2010; i--) i, 2007, 2006]);
    expect(checker.cache.keys, cachedKeys);
    expect(newest.manifest.versionCode, 2029);
  });

  test('missing history cannot invalidate or silently replace the selected installer', () async {
    final checker = makeChecker([for (var i = 29; i >= 10; i--) entry(i)]);
    final newest = (await checker.check(fixture.device)).release!;
    await expectLater(
      checker.loadUpdateNotes(newest, fixture.device, prerelease: false),
      throwsA(isA<UpdateFailure>()),
    );
    expect(newest.notes, hasLength(20));
    expect(newest.apkUrl.pathSegments[4], 'v29');
  });

  test('unverified history cannot inject text', () async {
    final checker = makeChecker([for (var i = 29; i >= 10; i--) entry(i)], older: [entry(8)], broken: 8);
    final newest = (await checker.check(fixture.device)).release!;
    await expectLater(
      checker.loadUpdateNotes(newest, fixture.device, prerelease: false),
      throwsA(isA<UpdateFailure>()),
    );
    expect(newest.notes.any((e) => e.versionCode == 2008), isFalse);
  });
}
