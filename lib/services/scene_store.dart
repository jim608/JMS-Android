import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local notes are neither sent to Jellyfin nor included in the account cloud snapshot.
class SceneStore {
  SceneStore(this.prefs, String server, String user, String item)
    : key =
          'jms.scenes.v1.${sha256.convert(utf8.encode(jsonEncode([server, user, item])))}';

  final SharedPreferences prefs;
  final String key;
  static const maxScenes = 100;
  static bool valid(int ms) =>
      ms >= 0 && ms < const Duration(days: 7).inMilliseconds;
  List<Map<String, Object>> list() {
    final raw = prefs.get(key);
    if (raw is! String) return [];
    try {
      final entries = jsonDecode(raw) as Map;
      final result = <Map<String, Object>>[];
      for (final entry in entries.entries.take(maxScenes)) {
        final ms = int.tryParse(entry.key as String);
        if (ms == null || !valid(ms) || entry.value is! String) continue;
        result.add({'ms': ms, 'note': entry.value as String});
      }
      return result..sort((a, b) => (a['ms'] as int).compareTo(b['ms'] as int));
    } catch (_) {
      return [];
    }
  }

  Future<bool> save(int ms, String? note) async {
    if (!valid(ms) || (note != null && note.runes.length > 120)) return false;
    final values = {
      for (final e in list()) e['ms'].toString(): e['note'] as String,
    };
    final id = ms.toString();
    if (note == null) {
      if (values.remove(id) == null) return false;
    } else {
      if (!values.containsKey(id) && values.length >= maxScenes) return false;
      values[id] = note.trim();
    }
    try {
      return await (values.isEmpty
          ? prefs.remove(key)
          : prefs.setString(key, jsonEncode(values)));
    } catch (_) {
      return false;
    }
  }
}

const rewindOptions = [0, 5, 10, 20];
const rewindKey = 'jms.resumeRewind.v1';

Duration? smartRewind({
  required Duration position,
  required int seconds,
  required DateTime? lastPlayed,
  required DateTime now,
}) {
  if (!rewindOptions.contains(seconds) ||
      seconds == 0 ||
      lastPlayed == null ||
      position <= Duration.zero ||
      now.difference(lastPlayed) < const Duration(hours: 6)) {
    return null;
  }
  final rewind = position - Duration(seconds: seconds);
  return rewind.isNegative ? Duration.zero : rewind;
}
