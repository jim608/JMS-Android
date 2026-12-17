import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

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
