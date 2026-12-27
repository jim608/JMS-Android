import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:jms/util/update_checker.dart';

import 'jms_update_test.dart' as fixture;

Map<String, dynamic> _entry(int n, String contents) {
  final release = fixture.release();
  release['tag_name'] = 'v$n';
  for (final asset in release['assets']) {
    asset['browser_download_url'] = (asset['browser_download_url'] as String).replaceFirst('/v6/', '/v$n/');
    if (asset['name'] == 'update.json') {
      asset['digest'] = 'sha256:${sha256.convert(utf8.encode(contents))}';
      asset['size'] = utf8.encode(contents).length;
    }
  }
  return release;
}

void main() {
  final requests = <http.Request>[];
  final manifests = <int, String>{};
  final page = <Map<String, dynamic>>[];
  final cache = <String, dynamic>{};
  late UpdateChecker checker;
  void publish(int i, {int? code}) {
    final raw = manifests[i] = jsonEncode(fixture.manifest(code: code ?? 2000 + i));
    page.removeWhere((e) => e['tag_name'] == 'v$i');
    page.add(_entry(i, raw));
  }

  int reads(String host) => requests.where((r) => r.url.host == host).length;

  setUp(() {
    requests.clear();
    manifests.clear();
    page.clear();
    cache.clear();
    checker = UpdateChecker(
      source: fixture.source,
      cache: cache,
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.host == 'api.github.com') {
          return http.Response(jsonEncode(page), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }
        final number = int.parse(request.url.pathSegments[4].substring(1));
        return http.Response(manifests[number]!, 200, headers: {'etag': '"test"'});
      }),
    );
  });
  tearDown(() => checker.close());

  test('a verified page of 20 reuses unchanged manifests while always contacting the feed', () async {
    for (int i = 6; i < 26; i++) {
      publish(i);
    }
    expect((await checker.check(fixture.device)).release!.manifest.versionCode, 2025);
    expect(reads('github.com'), 20);
    requests.clear();
    expect((await checker.check(fixture.device)).release!.manifest.versionCode, 2025);
    expect(reads('api.github.com'), 1);
    expect(reads('github.com'), 0);
    publish(10, code: 2033);
    expect((await checker.check(fixture.device)).release!.manifest.versionCode, 2033);
    expect(reads('github.com'), 1);
    expect(requests.last.headers['if-none-match'], isNull);
    expect(cache.length, lessThanOrEqualTo(24));
  });

  test('a modified cache body is downloaded again and an unexpected server digest is rejected', () async {
    publish(6);
    expect((await checker.check(fixture.device)).status, UpdateStatus.available);
    final uri = requests.last.url.toString();
    cache[uri]['body'] = jsonEncode(fixture.manifest(code: 2999));
    expect((await checker.check(fixture.device)).release!.manifest.versionCode, 2006);
    expect(requests.last.headers['if-none-match'], isNull);
    cache.remove(uri);
    manifests[6] = jsonEncode(fixture.manifest(code: 2999));
    expect((await checker.check(fixture.device)).status, UpdateStatus.incomplete);
    expect(cache.containsKey(uri), isFalse);
  });

  test('fresh release assets are validated even when the manifest can be reused', () async {
    publish(6);
    await checker.check(fixture.device);
    requests.clear();
    page.single['assets'][1]['size'] = 123;
    expect((await checker.check(fixture.device)).status, UpdateStatus.incomplete);
    expect(requests, hasLength(1));
  });

  test('a release without digest retains conditional requests while malformed digests fail closed', () async {
    publish(6);
    final metadata = page.single['assets'][0];
    metadata.remove('digest');
    await checker.check(fixture.device);
    expect((await checker.check(fixture.device)).status, UpdateStatus.available);
    expect(reads('github.com'), 2);
    expect(requests.last.headers['if-none-match'], '"test"');
    for (final invalid in ['sha256:1', 123, 'bogus', 'sha256:${'1' * 64}']) {
      metadata['digest'] = invalid;
      expect((await checker.check(fixture.device)).status, UpdateStatus.incomplete);
    }
  });
}
