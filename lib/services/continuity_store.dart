import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef ContinuityData = Map<String, String>;

/// One entry per series and category. Absence relative to the last confirmed
/// snapshot represents a deletion. Concurrent changes prefer the server.
class ContinuityStore {
  ContinuityStore(this.prefs, this.scope) {
    final account = (jsonDecode(scope) as List).cast<String>();
    rewatch =
        'jms.rewatch.v1.${Uri.encodeComponent(account.first)}/${Uri.encodeComponent(account.last)}';
  }
  final SharedPreferences prefs;
  final String scope;
  late final String rewatch;
  late final _digest = sha256.convert(utf8.encode(scope)).toString();
  late final follows = 'jms.follows.$scope';
  late final tracks = 'jms.series-tracks.v1.$_digest';
  late final enabled = 'jms.continuity.v1.$_digest';
  String get base => '$enabled.base';
  ContinuitySnapshot get checkpoint => ContinuitySnapshot.parse(
    prefs.getString(base),
    prefs.getString('$base.revisions'),
    local: true,
  );
  bool get syncTracks => prefs.get(tracks) == true;
  static final _id = RegExp(r'^[a-zA-Z0-9_-]{1,128}$');
  static final _hash = RegExp(r'^[0-9a-f]{64}$');

  static bool _track(Object? data) {
    if (data is! Map || data.isEmpty) return false;
    for (final role in data.entries) {
      final fields = role.value;
      if (!const {'primary', 'secondary', 'audio'}.contains(role.key) ||
          fields is! Map ||
          fields.isEmpty) {
        return false;
      }
      for (final field in fields.entries) {
        final v = field.value;
        if (!switch (field.key) {
          'language' ||
          'codec' ||
          'label' ||
          'name' ||
          'group' => v is String && _hash.hasMatch(v),
          'script' => v == 'hant' || v == 'hans',
          'external' => v is bool,
          'off' => v == true,
          'ms' => v is int && v.abs() <= 600000,
          _ => false,
        }) {
          return false;
        }
      }
    }
    return true;
  }

  static ContinuityData decode(String? raw) {
    if (raw == null) return {};
    if (raw.length > 196608) throw const FormatException();
    final data = jsonDecode(raw);
    if (data is! Map || data.length > ContinuitySnapshot._limit) {
      throw const FormatException();
    }
    final result = <String, String>{};
    for (final entry in data.entries) {
      final key = entry.key as String;
      final v = entry.value;
      if (key.length < 3 || key[1] != ':' || v is! String || v.length > 4096) {
        throw const FormatException();
      }
      final id = key.substring(2);
      if (!_id.hasMatch(id)) throw const FormatException();
      switch (key[0]) {
        case 'f':
          if (v != '1') throw const FormatException();
        case 'r':
          if (jsonDecode(v) case [int? season, String episode, int ms]
              when (season == null || season >= 0) &&
                  _id.hasMatch(episode) &&
                  ms >= 0 &&
                  ms < 604800000) {
          } else {
            throw const FormatException();
          }
        case 't':
          if (!_hash.hasMatch(id) || !_track(jsonDecode(v))) {
            throw const FormatException();
          }
        default:
          throw const FormatException();
      }
      result[key] = v;
    }
    return result;
  }

  static ContinuityData merge(
    ContinuityData base,
    ContinuityData local,
    ContinuityData server, {
    required bool tracks,
  }) {
    final result = {...server};
    for (final key in {...local.keys, ...base.keys}) {
      if (key.startsWith('t:') && !tracks) continue;
      if (local[key] == base[key] || server[key] != base[key]) continue;
      if (local.containsKey(key)) {
        result[key] = local[key]!;
      } else {
        result.remove(key);
      }
    }
    return decode(jsonEncode(result));
  }

  ContinuityData read() {
    final raw = prefs.getString(rewatch);
    final cursors = raw == null ? {} : jsonDecode(raw) as Map;
    return decode(
      jsonEncode({
        for (final series in prefs.getStringList(follows) ?? <String>[])
          'f:$series': '1',
        for (final entry in cursors.entries)
          'r:${entry.key}': jsonEncode(entry.value),
        if (syncTracks)
          for (final key in prefs.getKeys().where(
            (key) => key.startsWith('$tracks.'),
          ))
            't:${key.substring(tracks.length + 1)}': prefs.getString(key),
      }),
    );
  }

  /// All preference cache mutations happen together, after the caller checks
  /// the original local snapshot again. No await between account checks and writes.
  Future<void> apply(
    ContinuityData local,
    ContinuityData next, {
    Map<String, int> revisions = const {},
  }) async {
    final includeTracks = syncTracks;
    final previous = includeTracks ? null : checkpoint;
    final confirmed = includeTracks
        ? next
        : {
            for (final e in next.entries)
              if (!e.key.startsWith('t:')) e.key: e.value,
            for (final e in previous!.data.entries)
              if (e.key.startsWith('t:')) e.key: e.value,
          };
    // Disabled tracks remain local. Validate the combined checkpoint before
    // any mutation, as it can contain more entries than the remote document.
    final encoded = jsonEncode(confirmed);
    if (!includeTracks) decode(encoded);
    final versions = ContinuitySnapshot._bounded(confirmed, {
      for (final e in revisions.entries)
        if (includeTracks || !e.key.startsWith('t:')) e.key: e.value,
      if (!includeTracks)
        for (final e in previous!.revisions.entries)
          if (e.key.startsWith('t:')) e.key: e.value,
    }).encodedRevisions;
    final writes = <Future<bool>>[];
    final keys = {
      ...local.keys,
      ...next.keys,
    }.where((k) => local[k] != next[k]).toSet();
    if (keys.any((k) => k.startsWith('r:'))) {
      writes.add(
        prefs.setString(
          rewatch,
          jsonEncode({
            for (final e in next.entries.where((e) => e.key.startsWith('r:')))
              e.key.substring(2): jsonDecode(e.value),
          }),
        ),
      );
    }
    if (keys.any((k) => k.startsWith('f:'))) {
      writes.add(
        prefs.setStringList(follows, [
          for (final key in next.keys.where((k) => k.startsWith('f:')))
            key.substring(2),
        ]),
      );
      for (final k in keys.where(
        (k) => k.startsWith('f:') && !next.containsKey(k),
      )) {
        writes.add(prefs.remove('$follows.seen.${k.substring(2)}'));
        writes.add(prefs.remove('$follows.new.${k.substring(2)}'));
      }
    }
    if (includeTracks) {
      for (final k in keys.where((k) => k.startsWith('t:'))) {
        final key = '$tracks.${k.substring(2)}';
        writes.add(
          next[k] == null ? prefs.remove(key) : prefs.setString(key, next[k]!),
        );
      }
    }
    if ((await Future.wait(writes)).contains(false)) {
      throw StateError('Local write failed');
    }
    if (prefs.getString('$base.revisions') != versions &&
        !await prefs.setString('$base.revisions', versions)) {
      throw StateError('Checkpoint revisions failed');
    }
    if (prefs.getString(base) == encoded) return;
    if (!await prefs.setString(base, encoded)) {
      throw StateError('Checkpoint failed');
    }
  }
}

/// Jellyfin replaces the whole preference. A successful read-back does not
/// prevent another device that read the same old state from overwriting it.
/// Remember the last edit of each key, including deliberate removals.
class ContinuitySnapshot {
  const ContinuitySnapshot(this.data, this.revisions);

  final ContinuityData data;
  final Map<String, int> revisions;
  static const _limit = 1500;
  static const _maxRevision = 0x1fffffffffffff;
  static final _keyPattern = RegExp(r'^[frt]:(?:[0-9a-f]{32})?$');

  static int _nextRevision(Map<String, int> versions) {
    final last = versions.values.fold<int>(0, (a, b) => a > b ? a : b);
    if (last >= _maxRevision) throw const FormatException();
    return last + 1;
  }

  // Deleted entries retain neither their value nor the raw series id.
  static String _id(String key) =>
      '${key[0]}:${sha256.convert(utf8.encode(key)).toString().substring(0, 32)}';

  static String _digest(ContinuityData data) => sha256
      .convert(
        utf8.encode(
          jsonEncode({
            for (final key in data.keys.toList()..sort()) key: data[key],
          }),
        ),
      )
      .toString();

  String get encodedRevisions => jsonEncode([_digest(data), revisions]);

  static ContinuitySnapshot parse(
    String? raw,
    String? metadata, {
    bool local = false,
  }) {
    final data = ContinuityStore.decode(raw);
    if (metadata == null) return ContinuitySnapshot(data, const {});
    if (metadata.length > 196608) throw const FormatException();
    final decoded = jsonDecode(metadata);
    if (decoded case [
      String digest,
      Map<String, dynamic> versions,
    ] when versions.length <= 2 * _limit + 3) {
      final result = <String, int>{};
      for (final entry in versions.entries) {
        final revision = entry.value;
        if (!_keyPattern.hasMatch(entry.key) ||
            revision is! int ||
            revision < 1 ||
            revision > _maxRevision) {
          throw const FormatException();
        }
        result[entry.key] = revision;
      }
      if (_digest(data) != digest) {
        // Ignore a torn local checkpoint. Legacy clients copy the old metadata
        // verbatim: treat their replacement as newer than its previous keys.
        if (local) return ContinuitySnapshot(data, const {});
        final revision = _nextRevision(result);
        return ContinuitySnapshot(data, {
          for (final kind in const ['f:', 'r:', 't:']) kind: revision,
        });
      }
      return ContinuitySnapshot(data, result);
    }
    throw const FormatException();
  }

  ContinuitySnapshot reconcile(
    ContinuityData local,
    ContinuitySnapshot remote, {
    required bool tracks,
  }) {
    final restored = {...remote.data};
    final versions = {...remote.revisions};
    if (remote.revisions.isNotEmpty) {
      // Restore only edits newer than the remote copy. Equal revisions keep
      // the existing server-wins policy for competing edits to the same key.
      for (final key in {...data.keys, ...remote.data.keys}) {
        if (!tracks && key.startsWith('t:')) continue;
        final id = _id(key);
        final remoteRevision =
            versions[id] ?? versions[id.substring(0, 2)] ?? 0;
        if ((revisions[id] ?? 0) <= remoteRevision) continue;
        if (data.containsKey(key)) {
          restored[key] = data[key]!;
        } else {
          restored.remove(key);
        }
      }
      for (final entry in revisions.entries) {
        if (!tracks && entry.key.startsWith('t:')) continue;
        if (entry.value >
            (versions[entry.key] ?? versions[entry.key.substring(0, 2)] ?? 0)) {
          versions[entry.key] = entry.value;
        }
      }
    }
    final next = ContinuityStore.merge(data, local, restored, tracks: tracks);
    late final revision = _nextRevision(versions);
    for (final key in {...restored.keys, ...next.keys}) {
      if (next[key] != restored[key]) versions[_id(key)] = revision;
    }
    return ContinuitySnapshot._bounded(next, versions);
  }

  // Retain at most one collection of removed keys. A per-category lower
  // bound prevents a long-offline client from resurrecting older removals.
  factory ContinuitySnapshot._bounded(
    ContinuityData next,
    Map<String, int> versions,
  ) {
    if (versions.length > _limit) {
      final live = next.keys.map(_id).toSet();
      final removed =
          versions.keys.where((k) => k.length > 2 && !live.contains(k)).toList()
            ..sort((a, b) => versions[b]!.compareTo(versions[a]!));
      for (final key in removed.skip(_limit)) {
        final kind = key.substring(0, 2);
        final revision = versions.remove(key)!;
        if (revision > (versions[kind] ?? 0)) versions[kind] = revision;
      }
    }
    return ContinuitySnapshot(next, versions);
  }
}
