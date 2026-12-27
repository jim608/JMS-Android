import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/providers/items/detail_requests.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';

class EpisodeDetailModel {
  final SeriesModel? series;
  final List<EpisodeModel> episodes;
  final EpisodeModel? episode;
  final List<Person> guestActors;
  EpisodeDetailModel({this.series, this.episodes = const [], this.episode, this.guestActors = const []});

  EpisodeDetailModel copyWith({
    SeriesModel? series,
    List<EpisodeModel>? episodes,
    EpisodeModel? episode,
    List<Person>? guestActors,
  }) {
    return EpisodeDetailModel(
      series: series ?? this.series,
      episodes: episodes ?? this.episodes,
      episode: episode ?? this.episode,
      guestActors: guestActors ?? this.guestActors,
    );
  }
}

final episodeDetailsProvider = StateNotifierProvider.autoDispose
    .family<EpisodeDetailsProvider, EpisodeDetailModel, String>((ref, id) {
      return EpisodeDetailsProvider(ref);
    });

class EpisodeDetailsProvider extends StateNotifier<EpisodeDetailModel> {
  EpisodeDetailsProvider(this.ref) : super(EpisodeDetailModel()) {
    _requests = DetailRequests(ref, () => state = EpisodeDetailModel());
  }
  final Ref ref;
  late final DetailRequests _requests;

  Future<Response?> fetchDetails(ItemBaseModel item) => _requests.load(item.id, (api, current) async {
    final streams = state.episode?.mediaStreams;
    final response = await detailOption(() => api.usersUserIdItemsItemIdGet(itemId: item.id));
    if (!current()) return null;
    final fetched = response?.body;
    if (fetched is! EpisodeModel || fetched.id != item.id) {
      await _loadOffline(item.id, current);
      return null;
    }
    final episode = state.episode;
    final selected = episode != null && episode.id == fetched.id && !identical(streams, episode.mediaStreams)
        ? fetched.copyWith(mediaStreams: episode.mediaStreams)
        : fetched;
    final parent = selected.parentBaseModel;
    state = EpisodeDetailModel(
      episode: selected,
      series: state.series?.id == parent.id ? state.series : parent,
      episodes: state.series?.id == parent.id && episode?.season == selected.season ? state.episodes : const [],
    );
    if (!current() || parent.id.isEmpty) return response;
    final (series, siblings) = await (
      detailOption(() => api.usersUserIdItemsItemIdGet(itemId: parent.id)),
      detailOption(() => api.showsSeriesIdEpisodesGet(seriesId: parent.id, season: selected.season)),
    ).wait;
    if (!current()) return null;
    final show = series?.body;
    final items = siblings?.body?.items;
    state = state.copyWith(
      series: show is SeriesModel && show.id == parent.id ? show : null,
      episodes: items == null
          ? null
          : EpisodeModel.episodesFromDto(items, ref)
                .where((row) => row.season == selected.season && (row.parentId == null || row.parentId == parent.id))
                .toList(),
    );
    return response;
  });

  Future<void> _loadOffline(String id, bool Function() current) async {
    final userId = ref.read(userProvider)?.id;
    if (userId == null || userId.isEmpty) return;
    final sync = ref.read(syncProvider.notifier);
    final local = await sync.getSyncedItem(id);
    final episode = local?.itemModel;
    if (!current() || local?.userId != userId || episode is! EpisodeModel || episode.id != id) return;
    final parent = episode.parentBaseModel;
    state = EpisodeDetailModel(episode: episode, series: parent);
    if (!current() || parent.id.isEmpty) return;
    final container = await sync.getSyncedItem(parent.id);
    final series = container?.itemModel;
    if (!current() || container?.userId != userId || series is! SeriesModel || series.id != parent.id) return;
    final entries = await sync.getNestedChildren(container);
    if (!current()) return;
    state = state.copyWith(
      series: series,
      episodes: entries
          .where((row) => row.userId == userId)
          .map((row) => row.itemModel)
          .whereType<EpisodeModel>()
          .where((row) => row.season == episode.season && row.parentId == series.id)
          .toList(),
    );
  }

  void updateEpisode(EpisodeModel episode) {
    final current = state.episode;
    if (current != null && current.id == episode.id) {
      state = state.copyWith(episode: current.copyWith(mediaStreams: episode.mediaStreams));
    }
  }
}
