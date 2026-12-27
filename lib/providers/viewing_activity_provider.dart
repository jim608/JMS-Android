import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show LocationType;
import 'package:jms/models/items/series_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart' show offlineStateProvider;
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/viewing_activity.dart';
import 'package:jms/util/request_limiter.dart';

final _scope = Provider<String?>((ref) {
  if (ref.watch(incognitoProvider)) return null;
  final account = ref.watch(
    userProvider.select(
      (u) => u == null || u.policy?.isDisabled == true || u.policy?.enableMediaPlayback == false
          ? null
          : (u.credentials.serverId, u.id),
    ),
  );
  if (account == null || account.$1.isEmpty || account.$2.isEmpty) return null;
  return jsonEncode([account.$1, account.$2]);
});

final homePinsProvider = StateNotifierProvider<HomePins, List<String>>((ref) {
  final scope = ref.watch(_scope);
  if (scope == null) return HomePins(null, '');
  return HomePins(ref.read(sharedPreferencesProvider), 'jms.pins.$scope');
});

class HomePins extends StateNotifier<List<String>> {
  static const limit = 12;
  final SharedPreferences? _prefs;
  final String _key;
  bool get available => _prefs != null;
  HomePins(this._prefs, this._key)
      : super(List.unmodifiable((_prefs?.getStringList(_key) ?? const <String>[])
            .where((id) => id.isNotEmpty).toSet().take(limit)));

  Future<bool> toggle(String id) async {
    if (!mounted || !available || id.isEmpty) return false;
    final ids = [...state];
    if (!ids.remove(id)) {
      if (ids.length >= limit) return false;
      ids.insert(0, id);
    }
    final before = state;
    final next = List<String>.unmodifiable(ids);
    state = next;
    try {
      if (await _prefs!.setStringList(_key, next)) return true;
    } catch (_) {
      // Roll back only this write; the user might already have changed another pin.
    }
    if (mounted && identical(state, next)) state = before;
    return false;
  }
}

final pinnedSeriesProvider = FutureProvider.autoDispose<List<SeriesModel>>((ref) async {
  final ids = ref.watch(homePinsProvider);
  if (ids.isEmpty || ref.watch(offlineStateProvider)) return const [];
  final response = await ref.read(jellyApiProvider).itemsGet(ids: ids, recursive: true, enableUserData: true);
  if (!ref.mounted || response.statusCode != 200) return const [];
  final byId = {for (final series in (response.body?.items ?? []).whereType<SeriesModel>()) series.id: series};
  return [for (final id in ids) if (byId[id] case final series?) series];
});

final viewingActivityProvider = Provider<ViewingActivity?>((ref) {
  final scope = ref.watch(_scope);
  if (scope == null) return null;
  final activity = ViewingActivity(ref.read(sharedPreferencesProvider), 'jms.viewing.$scope');
  final clock = Stopwatch()..start();
  Duration lastFlush = Duration.zero;
  var tracking = false;
  void finish() {
    if (!tracking) return;
    activity.reset();
    unawaited(activity.flush());
    tracking = false;
  }

  ref.listen(
    mediaPlaybackProvider.select(
      (v) => (
        playing: v.playing,
        buffering: v.buffering,
        completed: v.completed,
        errorPlaying: v.errorPlaying,
        state: v.state,
        position: v.position,
      ),
    ),
    (_, m) {
      final playback = ref.read(playBackModel);
      if (!activity.enabled ||
          !m.playing ||
          m.completed ||
          m.errorPlaying ||
          m.buffering ||
          m.state == VideoPlayerState.disposed ||
          playback == null ||
          playback.isAudioPlayback ||
          playback.reportingScope?.isCurrent == false ||
          (playback is OfflinePlaybackModel && playback.syncedItem.userId != ref.read(userProvider)?.id)) {
        finish();
        return;
      }
      final item = playback.item;
      tracking = true;
      final tick = clock.elapsed;
      activity.observe(
        id: item.id,
        genres: item.overview.genres,
        position: m.position,
        elapsed: tick,
        now: DateTime.now(),
      );
      if (tick - lastFlush >= const Duration(seconds: 30)) {
        lastFlush = tick;
        unawaited(activity.flush());
      }
    },
  );
  ref.onDispose(finish);
  return activity;
});

final seriesTrackerProvider = Provider<SeriesTracker?>((ref) {
  final scope = ref.watch(_scope);
  if (scope == null) return null;
  // Keep the persisted follows, but never carry over in-flight work or
  // episode metadata after a new login or a server address change.
  ref.watch(userProvider.select((user) => user?.credentials));
  return SeriesTracker(ref, FollowStore(ref.read(sharedPreferencesProvider), 'jms.follows.$scope'));
});

class SeriesTracker {
  SeriesTracker(this.ref, this.store, {DateTime Function() now = DateTime.now}) : _now = now;
  final Ref ref;
  final FollowStore store;
  final DateTime Function() _now;
  final Map<String, FollowCalendar> calendars = {};
  final Map<String, String> names = {};
  final Set<String> failures = {};
  static const _interval = Duration(minutes: 10);
  final _updatedAt = <String, DateTime>{};
  final _pending = <String, Future<int>>{};
  final _requests = RequestLimiter(3);
  DateTime? _last;
  int _cursor = 0;
  bool get _current => ref.mounted && !ref.read(offlineStateProvider);
  Future<void> toggle(String id, String name) async {
    if (!ref.mounted) return;
    final added = !store.ids.contains(id);
    await store.toggle(id);
    calendars.remove(id);
    _updatedAt.remove(id);
    failures.remove(id);
    names.remove(id);
    if (added && ref.mounted) {
      names[id] = name;
      await _request(id, force: true);
    }
  }

  Future<void> refreshSeries(String id) async {
    if (!_current) {
      failures.add(id);
      return;
    }
    // Confirm a selected gap with a new server response, even during a hub refresh.
    await _request(id, force: true);
    if (!_current) failures.add(id);
  }

  Future<int> _request(String series, {required bool force}) async {
    // The dashboard and the hub can request the same series concurrently.
    // Only the original caller counts newly arrived episodes.
    while (_pending.containsKey(series)) {
      await _pending[series]!;
      if (!force) return 0;
    }
    if (!_current) return 0;
    final request = _requests.run(() => _fetch(series));
    _pending[series] = request;
    try {
      return await request;
    } finally {
      _pending.remove(series);
    }
  }

  Future<int> _fetch(String series) async {
    bool current() => _current && store.ids.contains(series);
    try {
      if (!current()) return 0;
      final response = await ref.read(jellyApiProvider).showsSeriesIdEpisodesGet(
        seriesId: series,
        enableImages: false,
        enableUserData: true,
        allowOfflineFallback: false,
      );
      if (!current()) return 0;
      final data = response.body?.items;
      if (response.statusCode != 200 ||
          data == null ||
          (response.body?.startIndex ?? 0) != 0 ||
          (response.body?.totalRecordCount ?? data.length) != data.length) {
        failures.add(series);
        return 0;
      }
      final entries = <FollowEpisode>[];
      final seen = <String>{};
      String? name;
      for (final dto in data) {
        final id = dto.id;
        if (dto.seriesId != series || id == null || id.isEmpty || !seen.add(id)) {
          failures.add(series);
          return 0;
        }
        // Only the fields rendered on the schedule are needed. Avoid building
        // overview, chapter, image and media-stream models for every episode.
        if (dto.seriesName?.isNotEmpty == true) name = dto.seriesName;
        final broadcast = FollowEpisode.broadcast(dto.premiereDate, dto.airTime);
        final ticks = dto.runTimeTicks ?? 0;
        final progress = dto.userData?.playedPercentage ??
            (ticks > 0 ? (dto.userData?.playbackPositionTicks ?? 0) * 100 / ticks : 0.0);
        final number = dto.indexNumber ?? 0;
        entries.add(
          FollowEpisode(
            series,
            id,
            dto.parentIndexNumber ?? 0,
            number,
            dto.indexNumberEnd ?? number,
            broadcast.date,
            dto.locationType == LocationType.filesystem && dto.isPlaceHolder != true,
            dto.name ?? '',
            availabilityKnown: dto.locationType?.value != null,
            hasAirTime: broadcast.timed,
            played: dto.userData?.played ?? false,
            progress: progress.isFinite ? progress.clamp(0.0, 100.0) : 0.0,
          ),
        );
      }
      final count = await store.update(series, entries);
      if (!current()) return 0;
      if (name != null) names[series] = name;
      calendars[series] = FollowCalendar(List.unmodifiable(entries));
      failures.remove(series);
      _updatedAt[series] = _now();
      return count;
    } catch (_) {
      if (ref.mounted && store.ids.contains(series)) failures.add(series);
      return 0;
    }
  }

  Future<int> refresh({bool all = false, bool force = false, void Function()? onProgress}) async {
    if (!_current) return 0;
    final ids = store.ids.toList();
    if (ids.isEmpty) return 0;
    final now = _now();
    if (!all && _last != null && now.difference(_last!) < _interval) return 0;
    _last = now;
    final total = all ? ids.length : ids.length.clamp(0, 4);
    Future<int> check(String id) async {
      final updated = _updatedAt[id];
      if (!force && updated != null && !failures.contains(id) && now.difference(updated) < _interval) return 0;
      final count = await _request(id, force: force);
      if (ref.mounted) onProgress?.call();
      return count;
    }

    final counts = await Future.wait([
      for (var i = 0; i < total; i++) check(ids[all ? i : _cursor++ % ids.length]),
    ]);
    return counts.fold<int>(0, (sum, value) => sum + value);
  }
}
