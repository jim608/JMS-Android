import 'package:chopper/chopper.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/items/detail_requests.dart';

part 'movies_details_provider.g.dart';

@riverpod
class MovieDetails extends _$MovieDetails {
  late DetailRequests _requests;

  @override
  MovieModel? build(String arg) {
    _requests = DetailRequests(ref, () => state = null);
    return null;
  }

  @override
  bool updateShouldNotify(MovieModel? previous, MovieModel? next) => !identical(previous, next);

  Future<Response?> fetchDetails(ItemBaseModel item) => _requests.load(item.id, (api, current) async {
    if (state == null && item is MovieModel) state = item;
    if (!current()) return null;
    final streams = state?.mediaStreams;
    final response = await api.usersUserIdItemsItemIdGet(itemId: item.id);
    final movie = response.body;
    if (!current() || movie is! MovieModel || movie.id != item.id) return null;
    state = movie.copyWith(
      mediaStreams: identical(streams, state?.mediaStreams) ? movie.mediaStreams : state!.mediaStreams,
      related: state?.related ?? const [],
      specialFeatures: state?.specialFeatures,
      seerrRelated: state?.seerrRelated ?? const [],
      seerrRecommended: state?.seerrRecommended ?? const [],
    );
    if (!current()) return null;
    final extras = await detailExtras(ref, api, movie, current);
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

  void setMediaStreamHelper(MediaStreamsModel changed) {
    state = state?.copyWith(mediaStreams: changed);
  }
}
