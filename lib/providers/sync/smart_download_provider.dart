import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';

typedef SmartDownloadSettings = ({
  bool enabled,
  bool cleanup,
  int ahead,
  int capGiB,
});

const smartStorageCaps = [0, 2, 5, 10, 20, 50];

int _ahead(Object? value) => value is int ? value.clamp(1, 3) : 1;
int _cap(Object? value) =>
    value is int && smartStorageCaps.contains(value) ? value : 0;

/// Count this account's entire offline directory, including manual files. A
/// missing size (for example a transcode) cannot safely fit a finite budget.
Future<bool> canStoreSmartVideo(
  Directory root,
  int? bytes,
  int limit,
  Iterable<int?> reserved,
) async {
  if (limit == 0) return true;
  if (bytes == null || bytes <= 0) return false;
  var remaining = limit - bytes;
  for (final size in reserved) {
    if (size == null || size <= 0) return false;
    remaining -= size;
  }
  if (remaining < 0) return false;
  try {
    await for (final file in root.list(recursive: true, followLinks: false)) {
      if (file is! File) continue;
      remaining -= await file.length();
      if (remaining < 0) return false;
    }
    return true;
  } on FileSystemException {
    return false;
  }
}

final smartDownloadProvider =
    StateNotifierProvider<SmartDownloads, SmartDownloadSettings>((ref) {
      final identity = ref.watch(
        userProvider.select(
          (account) =>
              account == null ||
                  account.policy?.isDisabled == true ||
                  account.policy?.enableContentDownloading == false
              ? null
              : (account.credentials.serverId, account.id),
        ),
      );
      if (kIsWeb ||
          identity == null ||
          identity.$1.trim().isEmpty ||
          identity.$2.trim().isEmpty) {
        return SmartDownloads.disabled();
      }
      return SmartDownloads(
        ref.read(sharedPreferencesProvider),
        identity.$1,
        identity.$2,
      );
    });

String _hash(Object input) =>
    sha256.convert(utf8.encode(jsonEncode(input))).toString();

bool validOfflineId(String? id) =>
    id != null && RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(id);

/// Do not skip ahead to an arbitrary entry from a shuffled or partial queue.
BaseItemDto? nextRegularEpisode(
  List<BaseItemDto> episodes,
  String series,
  String finished, {
  bool allowPlayed = false,
}) {
  final ordered =
      episodes
          .where(
            (e) =>
                e.seriesId == series &&
                validOfflineId(e.id) &&
                (e.parentIndexNumber ?? 0) > 0 &&
                (e.indexNumber ?? 0) > 0,
          )
          .toList()
        ..sort((a, b) {
          final order = a.parentIndexNumber!.compareTo(b.parentIndexNumber!);
          return order == 0 ? a.indexNumber!.compareTo(b.indexNumber!) : order;
        });
  final done = ordered.where((e) => e.id == finished).singleOrNull;
  if (done == null) return null;
  final end = done.indexNumberEnd ?? done.indexNumber!;
  final next = ordered
      .where(
        (e) =>
            e.parentIndexNumber! > done.parentIndexNumber! ||
            (e.parentIndexNumber == done.parentIndexNumber &&
                e.indexNumber! > end),
      )
      .firstOrNull;
  if (next == null ||
      !validOfflineId(next.seasonId) ||
      next.canDownload == false ||
      (!allowPlayed && next.userData?.played == true) ||
      next.id == finished ||
      ordered
              .where(
                (e) =>
                    e.parentIndexNumber == next.parentIndexNumber &&
                    e.indexNumber == next.indexNumber,
              )
              .length !=
          1) {
    return null;
  }
  return next;
}

/// Only the current rewatch cursor may opt into fetching played episodes.
List<BaseItemDto> smartEpisodeWindow(
  List<BaseItemDto> episodes,
  String series,
  String finished, {
  required int count,
  String? rewatchNext,
  int? rewatchSeason,
}) {
  final result = <BaseItemDto>[];
  var cursor = finished;
  while (result.length < _ahead(count)) {
    final next = nextRegularEpisode(
      episodes,
      series,
      cursor,
      allowPlayed: rewatchNext != null,
    );
    if (next == null ||
        (rewatchSeason != null && next.parentIndexNumber != rewatchSeason) ||
        (rewatchNext != null && result.isEmpty && next.id != rewatchNext)) {
      break;
    }
    result.add(next);
    cursor = next.id!;
  }
  return result;
}

/// The active account owns its deferred requests and only exact, confirmed
/// smart-download attempts may grant permission to remove a local media file.
class SmartDownloads extends StateNotifier<SmartDownloadSettings> {
  SmartDownloads(SharedPreferences prefs, String server, String user)
    : this._(prefs, 'jms.smart-download.v1.${_hash([server, user])}');
  SmartDownloads.disabled() : this._(null, '');
  SmartDownloads._(this._prefs, this._key)
    : super((
        enabled: _prefs?.get(_key) == true,
        cleanup: _prefs?.get('$_key.cleanup') == true,
        ahead: _ahead(_prefs?.get('$_key.ahead')),
        capGiB: _cap(_prefs?.get('$_key.cap')),
      ));

  final SharedPreferences? _prefs;
  final String _key;
  int _revision = 0;
  int get revision => _revision;
  bool get enabled => mounted && state.enabled;
  final Set<String> preparing = {};

  Future<void> _tail = Future.value();

  /// Keep concurrent series from both spending the same remaining space.
  Future<T> serialize<T>(Future<T> Function() operation) {
    final job = _tail.then((_) => operation());
    _tail = job.then<void>((_) {}, onError: (Object _) {});
    return job;
  }

  Future<void> configure({
    bool? enabled,
    bool? cleanup,
    int? ahead,
    int? capGiB,
  }) async {
    final prefs = _prefs;
    if (!mounted || prefs == null) return;
    _revision++;
    final active = enabled ?? state.enabled;
    final remove = active && (cleanup ?? state.cleanup);
    state = (
      enabled: active,
      cleanup: remove,
      ahead: _ahead(ahead ?? state.ahead),
      capGiB: _cap(capGiB ?? state.capGiB),
    );
    final writes = [
      prefs.setBool(_key, active),
      prefs.setBool('$_key.cleanup', remove),
      prefs.setInt('$_key.ahead', state.ahead),
      prefs.setInt('$_key.cap', state.capGiB),
      if (!active)
        for (final key in prefs.getKeys().where(
          (key) =>
              key.startsWith('$_key.') &&
              key != '$_key.ahead' &&
              key != '$_key.cap',
        ))
          prefs.remove(key),
    ];
    await Future.wait(writes);
  }

  String get _wait => '$_key.wait.';
  Map<String, String> get waiting => !enabled
      ? {}
      : {
          for (final key in _prefs!.getKeys().where(
            (key) => key.startsWith(_wait),
          ))
            if (_prefs.get(key) case final String id)
              key.substring(_wait.length): id,
        };
  Future<void> queue(String series, String episode) async {
    if (!enabled || !validOfflineId(series) || !validOfflineId(episode)) return;
    await _prefs!.setString('$_wait$series', episode);
  }

  Future<void> dequeue(String series, String episode) async {
    if (_prefs?.get('$_wait$series') == episode) {
      await _prefs?.remove('$_wait$series');
    }
  }

  String _fileKey(String id) => '$_key.file.${_hash(id)}';
  String _attemptKey(String id) => '$_key.attempt.${_hash(id)}';

  /// Manual requests pin an existing copy, even when the queue coalesces
  /// them with work already submitted by smart downloads.
  Future<void> protect(String id) async {
    if (!enabled) return;
    _revision++;
    final prefs = _prefs!;
    await Future.wait([
      if (prefs.containsKey(_attemptKey(id))) prefs.remove(_attemptKey(id)),
      if (prefs.containsKey(_fileKey(id))) prefs.remove(_fileKey(id)),
    ]);
  }

  Future<bool> begin(String id, String after, String attempt) async {
    if (!enabled ||
        !validOfflineId(id) ||
        !validOfflineId(after) ||
        id == after) {
      return false;
    }
    return _prefs!.setStringList(_attemptKey(id), [
      attempt,
      after,
      state.cleanup.toString(),
    ]);
  }

  String? predecessor(String id, String attempt) {
    if (!enabled) return null;
    final record = _prefs!.get(_attemptKey(id));
    if (record is! List<String> ||
        record.length != 3 ||
        record.first != attempt ||
        !validOfflineId(record[1])) {
      return null;
    }
    return record[1];
  }

  static String? _fingerprint(Directory root, File file, String id) {
    if (!validOfflineId(id) ||
        !path.isAbsolute(root.path) ||
        !path.isAbsolute(file.path)) {
      return null;
    }
    final directory = file.parent;
    final relative = path.split(path.relative(directory.path, from: root.path));
    if (relative.length != 3 ||
        relative.last != id ||
        !relative.every(validOfflineId)) {
      return null;
    }
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final expected = path.joinAll([
      root.resolveSymbolicLinksSync(),
      ...relative,
      path.basename(file.path),
    ]);
    if (!path.equals(file.resolveSymbolicLinksSync(), expected)) return null;
    final stat = file.statSync();
    return stat.size <= 0
        ? null
        : _hash([expected, stat.size, stat.modified.microsecondsSinceEpoch]);
  }

  /// Only this video's bytes are retired. Retain metadata, viewing progress,
  /// subtitles and all other contents of the episode directory.
  Future<bool> completed({
    required Directory root,
    required String id,
    required String attempt,
    required File video,
    required File? previous,
    required bool Function() mayRemove,
  }) async {
    final after = predecessor(id, attempt);
    if (after == null) return false;
    final next = _fingerprint(root, video, id);
    if (next == null) return false;
    final prefs = _prefs!;
    final remove = prefs.getStringList(_attemptKey(id))!.last == 'true';
    final revision = _revision;
    if (!await prefs.setString(_fileKey(id), next)) return false;
    if (after != predecessor(id, attempt)) return false;
    await prefs.remove(_attemptKey(id));
    if (!enabled ||
        revision != _revision ||
        !remove ||
        !state.cleanup ||
        previous == null ||
        after == id ||
        !mayRemove()) {
      return false;
    }
    return retireWatched(root, after, previous, id, video);
  }

  /// Also covers the case where the next episode was prefetched earlier.
  Future<bool> retireWatched(
    Directory root,
    String after,
    File previous,
    String id,
    File video,
  ) async {
    if (!enabled || !state.cleanup || after == id) return false;
    final prefs = _prefs!;
    final next = prefs.get(_fileKey(id));
    if (next is! String) return false;
    final proof = prefs.get(_fileKey(after));
    if (proof is! String ||
        proof != _fingerprint(root, previous, after) ||
        next != _fingerprint(root, video, id)) {
      return false;
    }
    previous.deleteSync();
    await prefs.remove(_fileKey(after));
    return true;
  }
}
