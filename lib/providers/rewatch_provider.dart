import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/season_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/playback/playback_queue_state.dart';
import 'package:fladder/providers/incognito_mode_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/user_provider.dart';

/// Null season means all regular seasons. Never modify Jellyfin's played flags.
typedef RewatchProgress = ({int? season, String episodeId, Duration position});

extension RewatchCursor on RewatchProgress {
  bool includes(EpisodeModel episode) => episode.season > 0 && (season == null || season == episode.season);

  /// Only the card's resume indicator changes. The server's history, favourites
  /// and played status stay on the original episode and in the season list.
  EpisodeModel display(EpisodeModel episode) {
    final duration = episode.overview.runTime?.inMilliseconds ?? 0;
    final progress = duration > 0 ? (100 * position.inMilliseconds / duration).clamp(0.0, 100.0) : 0.0;
    if (episode.progress == progress && episode.userData.playBackPosition == position) return episode;
    return episode.copyWith(
      userData: episode.userData.copyWith(
        progress: progress,
        playbackPositionTicks: position.inMicroseconds * 10,
      ),
    );
  }
}

final rewatchProvider = StateNotifierProvider<RewatchNotifier, Map<String, RewatchProgress>>((ref) {
  if (ref.watch(incognitoProvider)) return RewatchNotifier.disabled();
  final account = ref.watch(
    userProvider.select(
      (user) => user == null || user.policy?.enableMediaPlayback == false || user.policy?.isDisabled == true
          ? null
          : (user.credentials.serverId, user.id),
    ),
  );
  if (account == null || account.$1.isEmpty || account.$2.isEmpty) {
    return RewatchNotifier.disabled();
  }
  return RewatchNotifier(ref.read(sharedPreferencesProvider), account.$1, account.$2);
});

String? rewatchSeriesId(ItemBaseModel? item) => switch (item) {
  SeriesModel series => series.id,
  SeasonModel season => season.seriesId,
  EpisodeModel episode => episode.parentId,
  _ => null,
};

List<EpisodeModel> rewatchEpisodes(Iterable<ItemBaseModel> items, String seriesId, {int? season}) {
  final episodes = items
      .whereType<EpisodeModel>()
      .where(
        (e) =>
            e.parentId == seriesId &&
            e.id.isNotEmpty &&
            e.status == EpisodeStatus.available &&
            (season == null ? e.season > 0 : e.season == season),
      )
      .toList();
  episodes.sort(
    (a, b) => a.season == b.season ? a.episode.compareTo(b.episode) : a.season.compareTo(b.season),
  );
  return episodes;
}

bool shouldOfferRewatch(EpisodeModel item, Iterable<ItemBaseModel> queue) {
  final series = item.parentId;
  if (series == null || series.isEmpty || item.season <= 0 || !item.userData.played) {
    return false;
  }
  final season = rewatchEpisodes(queue, series, season: item.season);
  return season.any((e) => e.id == item.id) && season.allPlayed;
}

class RewatchNotifier extends StateNotifier<Map<String, RewatchProgress>> {
  final SharedPreferences? _prefs;
  final String _key;
  bool get enabled => _prefs != null;

  RewatchNotifier.disabled() : _prefs = null, _key = '', super(const {});

  factory RewatchNotifier(SharedPreferences prefs, String server, String user) =>
      RewatchNotifier._(prefs, 'jms.rewatch.v1.${Uri.encodeComponent(server)}/${Uri.encodeComponent(user)}');

  RewatchNotifier._(SharedPreferences prefs, String key)
    : _prefs = prefs,
      _key = key,
      super(_read(prefs.get(key)));

  static Map<String, RewatchProgress> _read(Object? raw) {
    if (raw is! String) return const {};
    final result = <String, RewatchProgress>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        for (final entry in decoded.entries) {
          if (entry.value case [
            int? season,
            String episodeId,
            int ms,
          ] when episodeId.isNotEmpty && ms >= 0 && entry.key.isNotEmpty && (season == null || season >= 0)) {
            result[entry.key] = (season: season, episodeId: episodeId, position: Duration(milliseconds: ms));
          }
        }
      }
    } on FormatException {
      return const {};
    }
    return result;
  }

  Future<void> _save(String id, RewatchProgress? progress) async {
    final prefs = _prefs;
    if (!mounted || prefs == null || id.isEmpty || state[id] == progress) {
      return;
    }
    final updated = {...state}..remove(id);
    state = {if (progress != null) id: progress, ...updated};
    try {
      if (state.isEmpty) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(
          _key,
          jsonEncode(
            state.map(
              (key, entry) => MapEntry(key, [entry.season, entry.episodeId, entry.position.inMilliseconds]),
            ),
          ),
        );
      }
    } on Exception {
      // Keep the in-memory cursor usable if the platform store is unavailable.
    }
  }

  Future<void> start(EpisodeModel episode, {required bool wholeSeries}) => _save(episode.parentId ?? '', (
    season: wholeSeries ? null : episode.season,
    episodeId: episode.id,
    position: Duration.zero,
  ));

  Future<void> exit(String series) => _save(series, null);

  Future<void> onOpened(EpisodeModel episode, PlaybackQueueState queue) async {
    final id = episode.parentId;
    if (!mounted || id == null || queue.rewatchSeriesId != id) return;
    final cursor = state[id];
    if (cursor != null && cursor.episodeId != episode.id && cursor.includes(episode)) {
      await start(episode, wholeSeries: cursor.season == null);
    }
  }

  /// Only the active episode may advance the cursor. A late stop from the
  /// previous episode must not skip the new episode after autoplay.
  Future<void> record(
    EpisodeModel episode,
    PlaybackQueueState queue, {
    required Duration position,
    Duration? duration,
    bool completed = false,
  }) async {
    final id = episode.parentId;
    if (!mounted || id == null || queue.rewatchSeriesId != id) return;
    final cursor = state[id];
    if (cursor == null || cursor.episodeId != episode.id || !cursor.includes(episode)) return;
    if (!completed &&
        (duration == null || duration <= Duration.zero || UserData.isPlayed(position, duration) != true)) {
      if (position > Duration.zero) {
        await _save(id, (season: cursor.season, episodeId: episode.id, position: position));
      }
      return;
    }
    final episodes = rewatchEpisodes(queue.queue, id, season: cursor.season);
    final index = episodes.indexWhere((item) => item.id == episode.id);
    if (index < 0) return;
    if (index + 1 == episodes.length) return exit(id);
    await _save(id, (season: cursor.season, episodeId: episodes[index + 1].id, position: Duration.zero));
  }

  /// One id-filtered lookup even for multiple rewatches. Scope to the current
  /// library when called from its recommendations instead of the dashboard.
  Future<List<EpisodeModel>> fetch(JellyService api, {String? parentId, List<ItemFields>? fields}) async {
    if (state.isEmpty) return const [];
    try {
      final response = await api.itemsGet(
        ids: state.values.map((e) => e.episodeId).toList(),
        parentId: parentId,
        recursive: true,
        enableUserData: true,
        fields: fields,
      );
      if (!mounted) return const [];
      return selectEpisodes(response.body?.items ?? []);
    } on Exception {
      return const [];
    }
  }

  List<EpisodeModel> selectEpisodes(Iterable<ItemBaseModel> items) {
    final byId = {for (final episode in items.whereType<EpisodeModel>()) episode.id: episode};
    return [
      for (final entry in state.entries)
        if (byId[entry.value.episodeId] case final episode?
            when episode.parentId == entry.key && entry.value.includes(episode) && episode.playAble)
          entry.value.display(episode),
    ];
  }
}

List<ItemBaseModel> mergeRewatch(
  List<EpisodeModel> active,
  List<ItemBaseModel> normal, {
  bool resume = false,
}) {
  if (active.isEmpty) return normal;
  final series = active.map((episode) => episode.parentId).toSet();
  return [
    if (!resume) ...active,
    for (final item in normal)
      if (item is! EpisodeModel ||
          !series.contains(item.parentId) ||
          (resume && !item.userData.played && active.every((episode) => episode.id != item.id)))
        item,
  ];
}
