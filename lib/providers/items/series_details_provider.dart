import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/season_model.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/providers/items/detail_requests.dart';

final seriesDetailsProvider = StateNotifierProvider.autoDispose.family<SeriesDetailViewNotifier, SeriesModel?, String>((
  ref,
  id,
) {
  return SeriesDetailViewNotifier(ref);
});

/// Build each season from its own episodes, preserving the server's order
/// for both the seasons and the episodes within them.
List<SeasonModel> seasonsWithEpisodes(List<SeasonModel> seasons, List<EpisodeModel> episodes) {
  final groups = <int, List<EpisodeModel>>{};
  for (final episode in episodes) {
    (groups[episode.season] ??= []).add(episode);
  }
  return seasons.map((season) {
    final rows = groups[season.season] ?? const [];
    // A failed episode request also yields no rows. Keep the server's watched flag.
    if (rows.isEmpty) return season.copyWith(episodes: rows, canDownload: false);
    final remaining = rows.where((e) => e.status == EpisodeStatus.available && !e.userData.played).length;
    return season.copyWith(
      episodes: rows,
      canDownload: rows.any((e) => e.canDownload == true),
      userData: season.userData.copyWith(unPlayedItemCount: remaining, played: remaining == 0),
    );
  }).toList();
}

class SeriesDetailViewNotifier extends StateNotifier<SeriesModel?> {
  SeriesDetailViewNotifier(this.ref) : super(null) {
    _requests = DetailRequests(ref, () => state = null);
  }

  final Ref ref;
  late final DetailRequests _requests;

  Future<Response?> fetchDetails(ItemBaseModel item) => _requests.load(item.id, (api, current) async {
    if (state == null && item is SeriesModel) state = item;
    if (!current()) return null;
    final initial = state?.availableEpisodes;
    final response = await api.usersUserIdItemsItemIdGet(itemId: item.id);
    final series = response.body;
    if (!current() || series is! SeriesModel || series.id != item.id) return null;
    final old = state;
    state = series.copyWith(
      related: old?.related ?? const [],
      specialFeatures: old?.specialFeatures,
      seerrRelated: old?.seerrRelated ?? const [],
      seerrRecommended: old?.seerrRecommended ?? const [],
      availableEpisodes: old?.availableEpisodes ?? const [],
      seasons: old?.seasons ?? const [],
      canDownload: old?.canDownload ?? false,
    );
    if (!current()) return null;
    final (seasons, episodes) = await (
      detailOption(() => api.showsSeriesIdSeasonsGet(seriesId: item.id, enableUserData: false)),
      detailOption(
        () => api.showsSeriesIdEpisodesGet(
          seriesId: item.id,
          enableUserData: true,
          fields: const [ItemFields.mediastreams, ItemFields.mediasources, ItemFields.overview, ItemFields.candownload],
        ),
      ),
    ).wait;
    if (!current()) return null;
    final latest = state?.availableEpisodes;
    final rows = episodes?.body == null
        ? latest ?? const <EpisodeModel>[]
        : EpisodeModel.episodesFromDto(episodes?.body?.items, ref);
    // Only build an edit index if the user changed the list while this request was in flight.
    if (episodes?.body != null && initial != null && latest != null && !identical(initial, latest)) {
      final before = {for (final row in initial) row.id: row.mediaStreams};
      final edits = {
        for (final row in latest)
          if (!identical(before[row.id], row.mediaStreams)) row.id: row.mediaStreams,
      };
      for (final (index, row) in rows.indexed) {
        final streams = edits[row.id];
        if (streams != null) rows[index] = row.copyWith(mediaStreams: streams);
      }
    }
    final groups = seasons?.body == null
        ? state?.seasons ?? const <SeasonModel>[]
        : SeasonModel.seasonsFromDto(seasons?.body?.items, ref);
    state = state?.copyWith(
      seasons: seasonsWithEpisodes(groups, rows),
      availableEpisodes: rows,
      canDownload: rows.any((row) => row.canDownload == true),
    );
    if (!current()) return null;
    final extras = await detailExtras(ref, api, series, current);
    if (!current() || extras == null) return null;
    state = state?.copyWith(
      related: extras.related,
      specialFeatures: extras.features,
      seerrRelated: extras.similar,
      seerrRecommended: extras.recommended,
      overview: state!.overview.copyWith(seerrUrl: extras.url),
    );
    return response;
  });

  void updateEpisodeInfo(EpisodeModel episode) {
    final series = state;
    final episodes = series?.availableEpisodes;
    if (series == null || episodes == null || (episode.parentId != null && episode.parentId != series.id)) return;
    final index = episodes.indexWhere((row) => row.id == episode.id);
    if (index < 0) return;
    final changed = episodes[index].copyWith(mediaStreams: episode.mediaStreams);
    state = series.copyWith(
      availableEpisodes: episodes.toList()..[index] = changed,
      seasons: series.seasons?.map((season) {
        if (season.season != changed.season) return season;
        final i = season.episodes.indexWhere((row) => row.id == changed.id);
        if (i < 0) return season;
        return season.copyWith(episodes: season.episodes.toList()..[i] = changed);
      }).toList(),
      selectedEpisode: series.selectedEpisode?.id == changed.id ? changed : series.selectedEpisode,
    );
  }

  void setCurrentEpisode(EpisodeModel? episodeModel) {
    state = state?.copyWith(selectedEpisode: episodeModel);
  }
}
