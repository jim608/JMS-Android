import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:jms/util/steam_deck_update.dart';

const _api =
    'https://api.github.com/repos/jim608/JMS-SteamDeck/releases?per_page=20';
const _base = 'https://github.com/jim608/JMS-SteamDeck/releases/download';
const _cdn =
    'https://release-assets.githubusercontent.com/github-production-release-asset/file';
const _data = [12, 34, 56, 78];

Map<String, Object> _release({
  int number = 78,
  int code = 89,
  Map<String, Object?> overrides = const {},
}) {
  final version = '0.12.1-jms.$number';
  final tag = 'v$version-deck-test';
  final name =
      'JMS-SteamDeck-TEST-$version+$code-linux-x64-0123456789ab.tar.gz';
  return {
    'tag_name': tag,
    'draft': false,
    'prerelease': true,
    'published_at': '2026-12-16T00:00:00Z',
    'assets': [
      {'name': 'JMS-Application-Source-0123456789ab.zip'},
      {
        'name': name,
        'state': 'uploaded',
        'browser_download_url': '$_base/$tag/${Uri.encodeComponent(name)}',
        'digest': 'sha256:${sha256.convert(_data)}',
        'size': _data.length,
        ...overrides,
      },
    ],
  };
}

class _Bridge implements DeckUpdateBridge {
  @override
  int get currentBuild => 87;
  @override
  String get currentVersion => '0.12.1-jms.76';
  @override
  bool canRollback = true;
  @override
  bool rolledBack = false;
  int staged = 0;
  int rollbacks = 0;
  final chunks = <List<int>>[];
  bool forceFailure = false;
  bool? canStageBefore;
  bool? canStageAfter;
  Object? stagedInfo;
  void Function()? beforeStaging;
  (String, int)? cached;
  int cacheCalls = 0;
  bool? usedCache;

  @override
  Future<bool> hasCache(String digest, int size) async =>
      cached == (digest, size);

  @override
  Future<void> cache({
    required Stream<List<int>> bytes,
    required String sha256,
    required int size,
    required bool Function() canStage,
  }) async {
    cacheCalls++;
    await bytes.drain<void>();
    beforeStaging?.call();
    if (!canStage()) throw StateError('Cache cancelled');
    cached = (sha256, size);
  }

  @override
  Future<void> stage({
    required Stream<List<int>>? bytes,
    required String sha256,
    required int size,
    required String version,
    required int code,
    required String prefix,
    required bool Function() canStage,
    required void Function() onStaging,
  }) async {
    canStageBefore = canStage();
    usedCache = bytes == null;
    await bytes?.forEach(chunks.add);
    beforeStaging?.call();
    canStageAfter = canStage();
    if (!canStageAfter!) throw StateError('Staging blocked');
    onStaging();
    if (forceFailure) throw StateError('Staging failed');
    staged++;
    stagedInfo = (sha256, size, version, code, prefix);
  }

  @override
  Future<void> rollback() async {
    if (forceFailure) throw StateError('Rollback failed');
    rollbacks++;
  }
}

http.StreamedResponse _redirect(String location) => http.StreamedResponse(
  const Stream.empty(),
  302,
  headers: {'location': location},
);

void main() {
  // Optional read-only integration check. The ordinary suite is fully offline.
  const liveVersion = String.fromEnvironment('JMS_EXPECT_DECK_LIVE_VERSION');
  if (liveVersion.isNotEmpty) {
    test(
      'official release check from .76 offers $liveVersion without downloading',
      () async {
        final bridge = _Bridge();
        final live = DeckUpdateController(bridge: bridge);
        addTearDown(live.dispose);
        await live.check();
        expect(live.phase, DeckUpdatePhase.available);
        expect(live.availableVersion, liveVersion);
        expect(bridge.cacheCalls, 0);
        expect(bridge.staged, 0);
      },
    );
  }

  late _Bridge bridge;
  late DeckUpdateController controller;
  late List<http.BaseRequest> requests;
  late List<Map<String, Object>> feed;
  late http.StreamedResponse Function() api;
  late http.StreamedResponse Function() archive;

  setUp(() {
    bridge = _Bridge();
    requests = [];
    feed = [_release()];
    api = () =>
        http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(feed))), 200);
    archive = () => http.StreamedResponse(
      Stream.fromIterable([_data.sublist(0, 2), _data.sublist(2)]),
      200,
      contentLength: _data.length,
    );
    controller = DeckUpdateController(
      bridge: bridge,
      clientFactory: () => MockClient.streaming((request, _) async {
        requests.add(request);
        if (request.url.toString() == _api) return api();
        if (request.url.host == 'github.com') return _redirect(_cdn);
        return archive();
      }),
    );
  });

  test(
    'prefetch stops at verified cache, then install confirms metadata without another transfer',
    () async {
      await controller.check();
      expect(bridge.cacheCalls, 0);
      await controller.prefetch();
      await controller.prefetch();
      expect(controller.cached, isTrue);
      expect(controller.phase, DeckUpdatePhase.available);
      expect(bridge.cacheCalls, 1);
      expect(bridge.staged, 0);
      expect(requests, hasLength(3));
      await controller.check();
      expect(controller.cached, isTrue);
      await controller.install();
      expect(
        requests.map((r) => r.url.toString()).where((v) => v == _cdn),
        hasLength(1),
      );
      expect(bridge.usedCache, isTrue);
      expect(bridge.staged, 1);
      expect(controller.phase, DeckUpdatePhase.pending);
    },
  );

  test(
    'failed background transfer leaves a manual update available without auto retries',
    () async {
      await controller.check();
      final original = archive;
      archive = () => http.StreamedResponse(Stream.value([4, 5, 6, 7]), 200);
      await controller.prefetch();
      await controller.prefetch();
      expect(controller.phase, DeckUpdatePhase.available);
      expect(controller.cached, isFalse);
      expect(bridge.cached, isNull);
      expect(bridge.cacheCalls, 1);
      archive = original;
      await controller.install();
      expect(controller.phase, DeckUpdatePhase.pending);
      expect(bridge.usedCache, isFalse);
    },
  );

  test('cancel, activity and disposal veto cache commit', () async {
    for (final stop in [
      controller.cancelPrefetch,
      () => controller.setActivity(playback: true, syncPlay: false),
      controller.dispose,
    ]) {
      controller.setActivity(playback: false, syncPlay: false);
      await controller.check();
      bridge.beforeStaging = stop;
      await controller.prefetch();
      expect(bridge.cached, isNull);
      expect(controller.cached, isFalse);
      expect(bridge.staged, 0);
    }
    expect(bridge.cacheCalls, 3);
  });

  test('missing cached bytes are downloaded again before staging', () async {
    await controller.check();
    await controller.prefetch();
    bridge.cached = null;
    await controller.install();
    expect(bridge.usedCache, isFalse);
    expect(controller.phase, DeckUpdatePhase.pending);
  });

  test(
    'changed feed after a successful prefetch cannot stage old cached bytes',
    () async {
      await controller.check();
      await controller.prefetch();
      feed = [_release(number: 79, code: 90)];
      await controller.install();
      expect(bridge.staged, 0);
      expect(controller.phase, DeckUpdatePhase.failed);
    },
  );

  test(
    'check is metadata-only, chooses by version and build, install revalidates and streams',
    () async {
      feed = [
        _release(number: 100, code: 111),
        _release(number: 101, code: 112)..['draft'] = true,
        _release(number: 102, code: 113)..['prerelease'] = false,
        _release()..['tag_name'] = 'v0.11.1-jms.46-deck-test.20261024',
        _release(),
      ];
      final phases = <DeckUpdatePhase>[];
      final progress = <double>[];
      controller.addListener(() {
        phases.add(controller.phase);
        if (controller.progress case final value?) progress.add(value);
      });
      await controller.install();
      expect(requests, isEmpty);
      await controller.check();
      expect(controller.currentVersion, bridge.currentVersion);
      expect(controller.availableVersion, '0.12.1-jms.100');
      expect(controller.phase, DeckUpdatePhase.available);
      expect(requests.single.url.toString(), _api);
      expect(bridge.staged, 0);
      await controller.install();
      expect(bridge.chunks, [
        [12, 34],
        [56, 78],
      ]);
      expect(bridge.stagedInfo, (
        sha256.convert(_data).toString(),
        4,
        '0.12.1-jms.100',
        111,
        '0123456789ab',
      ));
      expect(bridge.canStageBefore, isFalse);
      expect(bridge.canStageAfter, isTrue);
      expect(controller.phase, DeckUpdatePhase.pending);
      expect(
        phases,
        containsAllInOrder([
          DeckUpdatePhase.downloading,
          DeckUpdatePhase.staging,
          DeckUpdatePhase.pending,
        ]),
      );
      expect(progress, containsAllInOrder([.5, 1.0]));
      expect(controller.canRollback, isFalse);
      await controller.install();
      await controller.check();
      await controller.rollback();
      expect(bridge.staged, 1);
      expect(bridge.rollbacks, 0);
      expect(requests.map((r) => r.url.toString()), [
        _api,
        _api,
        '$_base/v0.12.1-jms.100-deck-test/JMS-SteamDeck-TEST-0.12.1-jms.100%2B111-linux-x64-0123456789ab.tar.gz',
        _cdn,
      ]);
      expect(
        requests.every(
          (r) => !r.followRedirects && !r.headers.containsKey('Authorization'),
        ),
        isTrue,
      );
    },
  );

  test(
    'current or earlier versions never stage, even with a higher code',
    () async {
      feed = [_release(number: 76, code: 87), _release(number: 74, code: 90)];
      await controller.check();
      await controller.install();
      expect(controller.phase, DeckUpdatePhase.current);
      expect(controller.availableVersion, isNull);
      expect(requests, hasLength(1));
    },
  );

  test(
    'refuses conflicting version and build order or ambiguous releases',
    () async {
      final duplicate = _release();
      final assets = duplicate['assets'] as List;
      assets.add(assets.last);
      for (final releases in [
        [duplicate],
        [_release(code: 86)],
        [_release(code: 87)],
        [_release(), _release()],
        [_release(), _release(code: 90)],
        [_release(), _release(number: 79, code: 89)],
        [_release(), _release(number: 79, code: 88)],
      ]) {
        feed = releases;
        await controller.check();
        expect(controller.phase, DeckUpdatePhase.failed);
      }
    },
  );

  test(
    'requires exact matching asset name, digest, length and repository',
    () async {
      for (final override in <Map<String, Object?>>[
        {'state': 'new'},
        {'digest': null},
        {'digest': 'sha256:abcd'},
        {'size': 0},
        {'size': 300 * 1024 * 1024 + 1},
        {
          'name':
              'JMS-SteamDeck-TEST-0.12.1-jms.78+89-linux-arm64-0123456789ab.tar.gz',
        },
        {
          'name':
              'JMS-SteamDeck-TEST-0.12.1-jms.79+89-linux-x64-0123456789ab.tar.gz',
        },
        {
          'browser_download_url':
              'https://github.com/jim608/JMS-Linux/releases/download/foo',
        },
        {'browser_download_url': 'https://github.com.invalid/file'},
      ]) {
        feed = [_release(overrides: override)];
        await controller.check();
        expect(
          controller.phase,
          DeckUpdatePhase.failed,
          reason: override.keys.first,
        );
      }
    },
  );

  test(
    'malformed, redirected, excessive and non-200 metadata fail closed',
    () async {
      for (final response in [
        _redirect(_cdn),
        http.StreamedResponse(Stream.value(utf8.encode('not json')), 200),
        http.StreamedResponse(Stream.value(List.filled(2097153, 0)), 200),
        http.StreamedResponse(const Stream.empty(), 429),
      ]) {
        api = () => response;
        await controller.check();
        expect(controller.phase, DeckUpdatePhase.failed);
      }
      expect(requests, hasLength(4));
    },
  );

  test(
    'substitution between discovery and confirmation requires another check',
    () async {
      await controller.check();
      feed = [
        _release(
          overrides: {
            'digest': 'sha256:${sha256.convert([1])}',
          },
        ),
      ];
      await controller.install();
      expect(requests, hasLength(2));
      expect(controller.phase, DeckUpdatePhase.failed);
      expect(controller.availableVersion, isNull);
      expect(bridge.chunks, isEmpty);
    },
  );

  test(
    'rejects unsafe redirects, redirect loops, incorrect sizes and corrupt bytes',
    () async {
      for (final response in <http.StreamedResponse Function()>[
        () => _redirect('http://release-assets.githubusercontent.com/file'),
        () => _redirect(
          'https://release-assets.githubusercontent.com.invalid/file',
        ),
        () => _redirect(_cdn),
        () => http.StreamedResponse(Stream.value(_data), 200, contentLength: 5),
        () => http.StreamedResponse(Stream.value([1, 2]), 200),
        () => http.StreamedResponse(Stream.value([1, 2, 3, 4, 5]), 200),
        () => http.StreamedResponse(Stream.value([1, 2, 3, 4]), 200),
        () => http.StreamedResponse(Stream.value(_data), 206),
      ]) {
        archive = response;
        await controller.check();
        await controller.install();
        expect(controller.phase, DeckUpdatePhase.failed);
      }
      expect(bridge.staged, 0);
      expect(
        requests.every(
          (r) => r.url.scheme == 'https' && !r.url.host.endsWith('.invalid'),
        ),
        isTrue,
      );
    },
  );

  test(
    'playback blocks installation and rollback, SyncPlay interrupts a pending transfer',
    () async {
      controller.setActivity(playback: true, syncPlay: false);
      await controller.check();
      await controller.install();
      await controller.rollback();
      expect(controller.blocked, isTrue);
      expect(bridge.rollbacks, 0);
      expect(requests, hasLength(1));
      controller.setActivity(playback: false, syncPlay: false);
      bridge.beforeStaging = () {
        controller.setActivity(playback: false, syncPlay: true);
        controller.setActivity(playback: false, syncPlay: false);
      };
      await controller.install();
      expect(controller.phase, DeckUpdatePhase.failed);
      expect(bridge.canStageAfter, isFalse);
      expect(bridge.staged, 0);
    },
  );

  test(
    'disposal during download prevents a late response from staging',
    () async {
      final data = Completer<List<int>>();
      final started = Completer<void>();
      archive = () {
        started.complete();
        return http.StreamedResponse(Stream.fromFuture(data.future), 200);
      };
      await controller.check();
      final installing = controller.install();
      await started.future;
      controller.dispose();
      data.complete(_data);
      await installing;
      expect(bridge.staged, 0);
    },
  );

  test(
    'process failure permits clean retry and concurrent requests do not overlap',
    () async {
      bridge.forceFailure = true;
      await Future.wait([controller.check(), controller.check()]);
      expect(requests, hasLength(1));
      await Future.wait([
        controller.install(),
        controller.install(),
        controller.rollback(),
      ]);
      expect(controller.phase, DeckUpdatePhase.failed);
      expect(requests, hasLength(4));
      bridge.forceFailure = false;
      await controller.check();
      await controller.install();
      expect(bridge.staged, 1);
      expect(controller.phase, DeckUpdatePhase.pending);
    },
  );

  test('rollback is offline and gated by the launcher and activity', () async {
    bridge.rolledBack = true;
    bridge.canRollback = false;
    await controller.rollback();
    expect(bridge.rollbacks, 0);
    expect(controller.rolledBack, isTrue);
    bridge.canRollback = true;
    bridge.forceFailure = true;
    await controller.rollback();
    expect(controller.phase, DeckUpdatePhase.failed);
    bridge.forceFailure = false;
    await controller.rollback();
    expect(controller.phase, DeckUpdatePhase.pending);
    expect(bridge.rollbacks, 1);
    expect(requests, isEmpty);
  });
}
