import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jms/models/items/series_model.dart';

import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart' show offlineStateProvider;
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/viewing_activity.dart';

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
  return SeriesTracker(ref, FollowStore(ref.read(sharedPreferencesProvider), 'jms.follows.$scope'));
});

class SeriesTracker {
  SeriesTracker(this.ref, this.store);
  final Ref ref;
  final FollowStore store;
  final Map<String, FollowCalendar> calendars = {};
  final Map<String, String> names = {};
  final Set<String> failures = {};
  Future<int>? _running;
  DateTime? _last;
  int _cursor = 0;
  bool get _current => ref.mounted && !ref.read(offlineStateProvider);
  Future<void> toggle(String id, String name) async {
    if (!ref.mounted) return;
    final added = !store.ids.contains(id);
    await store.toggle(id);
    calendars.remove(id);
    failures.remove(id);
    names.remove(id);
    if (added && ref.mounted) {
      names[id] = name;
      await _fetch(id);
    }
  }

  Future<void> refreshSeries(String id) async {
    final running = _running;
    if (running != null) await running;
    if (!_current) {
      failures.add(id);
      return;
    }
    await _fetch(id);
  }

  Future<int> _fetch(String series) async {
    if (!_current || !store.ids.contains(series)) return 0;
    try {
      final response = await ref.read(jellyApiProvider).showsSeriesIdEpisodesGet(seriesId: series, enableImages: false);
      if (!_current || !store.ids.contains(series)) return 0;
      final data = response.body?.items;
      if (response.statusCode != 200 || data == null || (response.body?.totalRecordCount ?? 0) > data.length) {
        failures.add(series);
        return 0;
      }
      final entries = <FollowEpisode>[];
      for (final dto in data) {
        if (dto.seriesId != series || dto.id == null) continue;
        final item = EpisodeModel.fromBaseDto(dto, null);
        if (item.seriesName?.isNotEmpty == true) names[series] = item.seriesName!;
        entries.add(
          FollowEpisode(
            series,
            item.id,
            item.season,
            item.episode,
            item.episodeEnd ?? item.episode,
            item.dateAired?.toLocal(),
            item.status == EpisodeStatus.available,
            item.name,
          ),
        );
      }
      failures.remove(series);
      calendars[series] = FollowCalendar(entries);
      return await store.update(series, entries);
    } catch (_) {
      if (ref.mounted) failures.add(series);
      return 0;
    }
  }

  Future<int> refresh({bool all = false}) async {
    final running = _running;
    if (running != null) {
      if (!all) return 0;
      await running;
    }
    if (!_current || store.ids.isEmpty) return 0;
    final now = DateTime.now();
    if (!all && _last != null && now.difference(_last!) < const Duration(minutes: 10)) return 0;
    _last = now;
    final ids = store.ids.toList();
    Future<int> run() async {
      var count = 0;
      // Keep background refresh bounded even on long watchlists.
      final total = all ? ids.length : ids.length.clamp(0, 4);
      for (int i = 0; i < total && _current; i++) {
        final index = all ? i : (_cursor++ % ids.length);
        count += await _fetch(ids[index]);
      }
      return count;
    }

    try {
      return await (_running = run());
    } finally {
      _running = null;
    }
  }
}
