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
    if (data is! Map || data.length > 1500) throw const FormatException();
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
  Future<void> apply(ContinuityData local, ContinuityData next) async {
    final includeTracks = syncTracks;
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
    final confirmed = includeTracks
        ? next
        : {
            for (final e in next.entries)
              if (!e.key.startsWith('t:')) e.key: e.value,
            for (final e in decode(prefs.getString(base)).entries)
              if (e.key.startsWith('t:')) e.key: e.value,
          };
    final checkpoint = jsonEncode(confirmed);
    if (prefs.getString(base) == checkpoint) return;
    if (!await prefs.setString(base, checkpoint)) {
      throw StateError('Checkpoint failed');
    }
  }
}
