import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:jms/util/update_source.dart';

enum DeckUpdatePhase {
  idle,
  checking,
  current,
  available,
  downloading,
  staging,
  pending,
  failed,
}

/// Only the portable launcher provides this bridge. It owns the private
/// download directory, independently checks the staged file, and queues
/// the switch for a subsequent launch.
abstract interface class DeckUpdateBridge {
  String get currentVersion;
  int get currentBuild;
  bool get canRollback;
  bool get rolledBack;

  Future<bool> hasCache(String digest, int size);
  Future<void> cache({
    required Stream<List<int>> bytes,
    required String sha256,
    required int size,
    required bool Function() canStage,
  });

  /// A null stream means the bridge has verified the matching cached file.
  Future<void> stage({
    required Stream<List<int>>? bytes,
    required String sha256,
    required int size,
    required String version,
    required int code,
    required String prefix,
    required bool Function() canStage,
    required void Function() onStaging,
  });

  Future<void> rollback();
}

typedef _Release = ({
  String version,
  int code,
  String prefix,
  Uri url,
  int size,
  String digest,
});

const _source = UpdateSource(owner: 'jim608', repo: 'JMS-SteamDeck');
const _maxFeed = 2 * 1024 * 1024;
const _maxArchive = 300 * 1024 * 1024;
const _timeout = Duration(seconds: 30);
const _versionPattern = r'\d{1,9}\.\d{1,9}\.\d{1,9}-jms\.\d{1,9}';
final _tag = RegExp('^v($_versionPattern)-deck-test\$');
final _suffix = RegExp(r'^([1-9]\d{0,9})-linux-x64-([0-9a-f]{12})\.tar\.gz$');
final _digest = RegExp(r'^sha256:([0-9a-f]{64})$');

Never _invalid() => throw const FormatException('Invalid Steam Deck update');

List<int> _versionParts(String version) {
  if (!_tag.hasMatch('v$version-deck-test')) _invalid();
  final parts = version.replaceFirst('-jms.', '.').split('.');
  if (parts.any((p) => p.length > 1 && p.startsWith('0'))) _invalid();
  return parts.map(int.parse).toList();
}

int _compare(String version, String other) {
  final left = _versionParts(version);
  final right = _versionParts(other);
  for (var i = 0; i < left.length; ++i) {
    if (left[i] != right[i]) return left[i].compareTo(right[i]);
  }
  return 0;
}

_Release _parseAsset(Map release, String tag, String version) {
  final assets = release['assets'] as List;
  const prefix = 'JMS-SteamDeck-TEST-';
  final asset = assets.cast<Map>().singleWhere(
    (a) => (a['name'] as String).startsWith(prefix),
  );
  final name = asset['name'] as String;
  final start = '$prefix$version+';
  if (asset['state'] != 'uploaded' || !name.startsWith(start)) _invalid();
  final match = _suffix.firstMatch(name.substring(start.length));
  final digest = _digest.firstMatch(asset['digest'] as String);
  final size = asset['size'] as int;
  if (match == null || digest == null || size < 1 || size > _maxArchive) {
    _invalid();
  }
  final code = int.parse(match[1]!);
  if (code > 0x7fffffff) _invalid();

  // Pin both the release and the archive. GitHub encodes the build separator
  // as %2B in its browser URL. Do not pass arbitrary feed URLs to the client.
  final base = 'https://github.com/${_source.identity}/releases/download/$tag/';
  final url = '$base${Uri.encodeComponent(name)}';
  if (asset['browser_download_url'] != url &&
      asset['browser_download_url'] != '$base$name') {
    _invalid();
  }
  return (
    version: version,
    code: code,
    prefix: match[2]!,
    size: size,
    digest: digest[1]!,
    url: Uri.parse(url),
  );
}

_Release? _select(List feed, DeckUpdateBridge bridge) {
  if (feed.length > UpdateSource.pageSize || bridge.currentBuild < 1) {
    _invalid();
  }
  final newer = <_Release>[];
  for (final release in feed.cast<Map>()) {
    if (release['draft'] != false || release['prerelease'] != true) continue;
    final tag = release['tag_name'] as String;
    final match = _tag.firstMatch(tag);
    // Ignore other channels, historical manual builds and older releases.
    if (match == null || _compare(match[1]!, bridge.currentVersion) <= 0) {
      continue;
    }
    if (DateTime.tryParse(release['published_at'] as String) == null) {
      _invalid();
    }
    newer.add(_parseAsset(release, tag, match[1]!));
  }
  // The two independent orderings must agree. Refuse duplicate releases,
  // reused build codes and apparent downgrades even for a newer tag.
  newer.sort((a, b) => a.code.compareTo(b.code));
  var code = bridge.currentBuild;
  var version = bridge.currentVersion;
  for (final item in newer) {
    if (item.code <= code || _compare(item.version, version) <= 0) _invalid();
    code = item.code;
    version = item.version;
  }
  return newer.lastOrNull;
}

class DeckUpdateController extends ChangeNotifier {
  DeckUpdateController({
    required DeckUpdateBridge bridge,
    http.Client Function()? clientFactory,
  }) : _bridge = bridge,
       _clientFactory = clientFactory ?? http.Client.new;

  final DeckUpdateBridge _bridge;
  final http.Client Function() _clientFactory;
  http.Client? _client;
  _Release? _candidate;
  DeckUpdatePhase _phase = DeckUpdatePhase.idle;
  double? _progress;
  bool _blocked = false;
  bool _disposed = false;
  bool _cached = false;
  bool _prefetching = false;
  bool _prefetchAttempted = false;

  DeckUpdatePhase get phase => _phase;
  String get currentVersion => _bridge.currentVersion;
  String? get availableVersion => _candidate?.version;
  double? get progress => _progress;
  bool get blocked => _blocked;
  bool get cached => _cached;
  bool get prefetching => _prefetching;
  bool get rolledBack => _bridge.rolledBack;
  bool get canRollback => _idle && !blocked && _bridge.canRollback;
  bool get busy =>
      phase == DeckUpdatePhase.checking ||
      phase == DeckUpdatePhase.downloading ||
      phase == DeckUpdatePhase.staging;
  bool get _idle => !_disposed && !busy && phase != DeckUpdatePhase.pending;

  void setActivity({required bool playback, required bool syncPlay}) {
    final active = playback || syncPlay;
    if (_disposed || active == _blocked) return;
    _blocked = active;
    if (_blocked && phase == DeckUpdatePhase.downloading) _stopRequest();
    notifyListeners();
  }

  void _stopRequest() {
    final client = _client;
    _client = null;
    client?.close();
  }

  Future<void> _run(
    DeckUpdatePhase start,
    Future<DeckUpdatePhase> Function() task, {
    DeckUpdatePhase onError = DeckUpdatePhase.failed,
  }) async {
    _phase = start;
    _progress = null;
    notifyListeners();
    try {
      _phase = await task();
    } catch (_) {
      // Never expose a signed redirect, filesystem path or HTTP body to UI.
      _phase = onError;
    } finally {
      _stopRequest();
      _prefetching = false;
      if (_phase != DeckUpdatePhase.available) {
        _candidate = null;
        _cached = false;
      }
      _progress = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> check() async {
    if (!_idle) return;
    _candidate = null;
    _cached = false;
    _prefetchAttempted = false;
    await _run(DeckUpdatePhase.checking, () async {
      final target = await _latest();
      if (target == null) return DeckUpdatePhase.current;
      _cached = await _hasCache(target);
      _candidate = target;
      return DeckUpdatePhase.available;
    });
  }

  Future<bool> _hasCache(_Release target) async {
    try {
      return await _bridge.hasCache(target.digest, target.size);
    } catch (_) {
      // Cache availability never determines release eligibility.
      return false;
    }
  }

  /// Only invoked when the saved preference and network policy permit it.
  /// A failed or interrupted background download must not start a retry loop,
  /// suppress the update, or queue an application restart.
  Future<void> prefetch() async {
    final target = _candidate;
    if (!_idle ||
        blocked ||
        cached ||
        _prefetchAttempted ||
        phase != DeckUpdatePhase.available ||
        target == null) {
      return;
    }
    _prefetchAttempted = true;
    _prefetching = true;
    await _run(DeckUpdatePhase.downloading, () async {
      if (!_prefetching || blocked || _disposed) {
        return DeckUpdatePhase.available;
      }
      final session = _client = _clientFactory();
      var verified = false;
      bool canStage() =>
          verified &&
          _prefetching &&
          !blocked &&
          !_disposed &&
          identical(session, _client);
      await _bridge.cache(
        bytes: _download(target, () => verified = true),
        sha256: target.digest,
        size: target.size,
        canStage: canStage,
      );
      _cached = canStage();
      return DeckUpdatePhase.available;
    }, onError: DeckUpdatePhase.available);
  }

  void cancelPrefetch() {
    if (!_prefetching) return;
    _prefetching = false;
    _stopRequest();
  }

  Future<void> rollback() async {
    if (!canRollback) return;
    await _run(DeckUpdatePhase.staging, () async {
      if (_disposed || blocked) _invalid();
      await _bridge.rollback();
      return DeckUpdatePhase.pending;
    });
  }

  Future<void> install() async {
    final target = _candidate;
    if (!_idle ||
        blocked ||
        target == null ||
        phase != DeckUpdatePhase.available) {
      return;
    }
    await _run(DeckUpdatePhase.downloading, () async {
      // Recheck the exact advertised release after the user confirms. A new
      // version or any asset substitution requires a fresh check and consent.
      if (_disposed || blocked || await _latest() != target) _invalid();
      final session = _client;
      if (session == null) _invalid();
      var verified = await _hasCache(target);
      if (!identical(session, _client) || blocked || _disposed) _invalid();
      bool canStage() =>
          verified &&
          !_disposed &&
          !blocked &&
          identical(session, _client) &&
          phase == DeckUpdatePhase.downloading;
      await _bridge.stage(
        bytes: verified ? null : _download(target, () => verified = true),
        sha256: target.digest,
        size: target.size,
        version: target.version,
        code: target.code,
        prefix: target.prefix,
        canStage: canStage,
        onStaging: () {
          if (!canStage()) _invalid();
          _phase = DeckUpdatePhase.staging;
          notifyListeners();
        },
      );
      if (phase != DeckUpdatePhase.staging) _invalid();
      return DeckUpdatePhase.pending;
    });
  }

  Future<_Release?> _latest() async {
    if (_disposed) _invalid();
    _client = _clientFactory();
    final data = await _get(_source.releases, api: true);
    if ((data.contentLength ?? 0) > _maxFeed) _invalid();
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in data.stream.timeout(_timeout)) {
      if (_client == null || bytes.length + chunk.length > _maxFeed) _invalid();
      bytes.add(chunk);
    }
    return _select(jsonDecode(utf8.decode(bytes.takeBytes())) as List, _bridge);
  }

  Future<http.StreamedResponse> _get(Uri uri, {bool api = false}) async {
    for (var hop = 0; hop <= 4; hop++) {
      final client = _client;
      if (client == null) _invalid();
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['User-Agent'] = 'JMS-SteamDeck-Updater';
      if (api) request.headers['Accept'] = 'application/vnd.github+json';
      final result = await client.send(request).timeout(_timeout);
      if (result.statusCode == 200 && identical(client, _client)) return result;
      await result.stream.listen(null).cancel();
      if (api || !{301, 302, 303, 307, 308}.contains(result.statusCode)) {
        _invalid();
      }
      final next = uri.resolve(result.headers['location'] as String);
      if (next.hasFragment || !UpdateSource.allowedRedirect(next)) _invalid();
      uri = next;
    }
    _invalid();
  }

  Stream<List<int>> _download(_Release release, VoidCallback verified) async* {
    final data = await _get(release.url);
    if (data.contentLength != null && data.contentLength != release.size) {
      _invalid();
    }
    late Digest digest;
    final sink = sha256.startChunkedConversion(
      ChunkedConversionSink<Digest>.withCallback(
        (value) => digest = value.single,
      ),
    );
    var count = 0;
    await for (final chunk in data.stream.timeout(_timeout)) {
      count += chunk.length;
      if (_client == null || count > release.size) _invalid();
      sink.add(chunk);
      yield chunk;
      final fraction = count / release.size;
      if (!_disposed &&
          (fraction == 1 || fraction - (_progress ?? 0) >= 0.01)) {
        _progress = fraction;
        notifyListeners();
      }
    }
    sink.close();
    if (_client == null ||
        count != release.size ||
        digest.toString() != release.digest) {
      _invalid();
    }
    verified();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopRequest();
    super.dispose();
  }
}
