import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/models/items/special_feature_model.dart';
import 'package:jms/models/seerr/seerr_dashboard_model.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/related_provider.dart';
import 'package:jms/providers/seerr_api_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';

/// Each detail route only shares work while loading the same item in the
/// same session. A manual refresh after completion always starts a new read.
class DetailRequests {
  final Ref ref;
  final void Function() _reset;
  String? _itemId;
  (String, Completer<Response?>)? _pending;

  DetailRequests(this.ref, this._reset) {
    void clear() {
      _pending = null;
      _itemId = null;
      _reset();
    }

    ref.listen(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) => clear());
    ref.listen(serverUrlProvider, (_, _) => clear());
    ref.onAccountReset(clear);
    ref.onDispose(() => _pending = null);
  }

  Future<Response?> load(String id, Future<Response?> Function(JellyService api, bool Function() current) read) {
    if (!ref.mounted || id.isEmpty) return Future.value();
    final active = _pending;
    if (active != null && active.$1 == id) return active.$2.future;
    final changed = _itemId != null && _itemId != id;
    _itemId = id;
    final result = Completer<Response?>();
    _pending = (id, result);
    bool current() => ref.mounted && identical(result, _pending?.$2);
    Future<Response?> run() async {
      try {
        if (changed) _reset();
        if (!current()) return null;
        final response = await read(ref.read(jellyApiProvider), current);
        return current() ? response : null;
      } catch (_) {
        // Keep the last usable data. Transport exceptions can include private URLs.
        return null;
      } finally {
        if (current()) _pending = null;
      }
    }

    result.complete(run());
    return result.future;
  }
}

/// Optional rows can fail independently of the title and of each other.
Future<T?> detailOption<T>(Future<T> Function() read) async {
  try {
    return await read();
  } catch (_) {
    return null;
  }
}

Future<List<SpecialFeatureModel>> detailFeatures(Ref ref, JellyService api, String id, bool Function() current) async {
  final result = await detailOption(() => api.itemsItemIdSpecialFeaturesGet(itemId: id));
  return current() ? SpecialFeatureModel.specialFeaturesFromDto(result?.body ?? const [], ref) : const [];
}

typedef DetailExtras = ({
  List<SpecialFeatureModel> features,
  List<ItemBaseModel> related,
  List<SeerrDashboardPosterModel> similar,
  List<SeerrDashboardPosterModel> recommended,
  String? url,
});

Future<DetailExtras?> detailExtras(Ref ref, JellyService api, ItemBaseModel item, bool Function() current) async {
  final credentials = ref.read(userProvider)?.seerrCredentials;
  final id = item.tmdbId;
  final show = item is SeriesModel;
  Future<({List<SeerrDashboardPosterModel> similar, List<SeerrDashboardPosterModel> recommended, String? url})?>
  discover() async {
    if (id == null || credentials == null || !credentials.isConfigured) return null;
    final seerr = ref.read(seerrApiProvider);
    final (similar, recommended, poster) = await (
      detailOption(() => show ? seerr.discoverRelatedSeries(tmdbId: id) : seerr.discoverRelatedMovies(tmdbId: id)),
      detailOption(
        () => show ? seerr.discoverRecommendedSeries(tmdbId: id) : seerr.discoverRecommendedMovies(tmdbId: id),
      ),
      detailOption(
        () => seerr.fetchDashboardPosterFromIds(
          tmdbId: id,
          mediaType: show ? SeerrMediaType.tvshow : SeerrMediaType.movie,
        ),
      ),
    ).wait;
    final status = poster?.mediaInfo?.mediaStatus ?? poster?.mediaStatus;
    final source = credentials.serverUrl;
    final url = status == null || status == SeerrMediaStatus.unknown
        ? null
        : '$source${source.endsWith('/') ? '' : '/'}${show ? 'tv' : 'movie'}/$id';
    return (similar: similar ?? [], recommended: recommended ?? [], url: url);
  }

  final (features, related, seerr) = await (
    detailFeatures(ref, api, item.id, current),
    detailOption(() => ref.read(relatedUtilityProvider).relatedContent(item.id)),
    detailOption(discover),
  ).wait;
  if (!current()) return null;
  final links = credentials == ref.read(userProvider)?.seerrCredentials ? seerr : null;
  return (
    features: features,
    related: related?.body ?? [],
    similar: links?.similar ?? [],
    recommended: links?.recommended ?? [],
    url: links?.url,
  );
}
