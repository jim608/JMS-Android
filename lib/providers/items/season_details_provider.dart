import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/season_model.dart';
import 'package:jms/providers/items/detail_requests.dart';

final seasonDetailsProvider = StateNotifierProvider.autoDispose.family<SeasonDetailsNotifier, SeasonModel?, String>((
  ref,
  id,
) {
  return SeasonDetailsNotifier(ref);
});

class SeasonDetailsNotifier extends StateNotifier<SeasonModel?> {
  SeasonDetailsNotifier(this.ref) : super(null) {
    _requests = DetailRequests(ref, () => state = null);
  }
  final Ref ref;
  late final DetailRequests _requests;

  Future<Response?> fetchDetails(String seasonId) => _requests.load(seasonId, (api, current) async {
    final response = await api.usersUserIdItemsItemIdGet(itemId: seasonId);
    final season = response.body;
    if (!current() || season is! SeasonModel || season.id != seasonId || season.seriesId.isEmpty) return null;
    Future<void> loadEpisodes() async {
      final episodes = await detailOption(
        () => api.showsSeriesIdEpisodesGet(
          seriesId: season.seriesId,
          seasonId: season.id,
          season: season.season,
          fields: const [ItemFields.overview, ItemFields.candelete, ItemFields.candownload, ItemFields.parentid],
        ),
      );
      if (!current()) return;
      state = season.copyWith(
        episodes: episodes?.body == null
            ? state?.episodes ?? season.episodes
            : EpisodeModel.episodesFromDto(episodes?.body?.items, ref),
        specialFeatures: state?.specialFeatures,
      );
    }

    final (_, features) = await (loadEpisodes(), detailFeatures(ref, api, seasonId, current)).wait;
    if (!current()) return null;
    state = state?.copyWith(specialFeatures: features);
    return response;
  });
}
