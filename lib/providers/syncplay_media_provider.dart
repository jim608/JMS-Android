import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as jf;
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';

typedef SyncPlaySearch = ({String query, String? seriesId, int offset});
typedef SyncPlayPage = ({List<SyncPlayMedia> items, bool hasMore});
typedef SyncPlayEpisodeKey = ({String seriesId, String episodeId});

enum SyncPlayMediaKind { movie, series, episode }

class SyncPlayMedia {
  const SyncPlayMedia(this.id, this.kind, this.title, this.detail);

  final String id;
  final SyncPlayMediaKind kind;
  final String title;
  final String detail;

  static SyncPlayMedia? fromDto(jf.BaseItemDto dto) {
    final title = dto.name?.trim() ?? '';
    if (title.isEmpty ||
        dto.locationType == jf.LocationType.virtual ||
        dto.isPlaceHolder == true ||
        dto.playAccess == jf.PlayAccess.none) {
      return null;
    }
    final String id;
    try {
      id = syncPlayId(dto.id);
    } on FormatException {
      return null;
    }
    final year = dto.productionYear?.toString() ?? '';
    if (dto.type == jf.BaseItemKind.series) {
      return SyncPlayMedia(id, SyncPlayMediaKind.series, title, year);
    }
    if (dto.mediaType != jf.MediaType.video) return null;
    if (dto.type == jf.BaseItemKind.movie) {
      return SyncPlayMedia(id, SyncPlayMediaKind.movie, title, year);
    }
    if (dto.type != jf.BaseItemKind.episode) return null;
    final number = [
      if (dto.parentIndexNumber != null) 'S${dto.parentIndexNumber}',
      if (dto.indexNumber != null) 'E${dto.indexNumber}',
    ].join();
    final detail = [
      dto.seriesName?.trim() ?? '',
      number,
    ].where((s) => s.isNotEmpty).join(' · ');
    return SyncPlayMedia(id, SyncPlayMediaKind.episode, title, detail);
  }
}

// Keep requests bound to the captured login. Disposing a search cannot
// republish its results into a new user's picker.
final syncPlayCatalogProvider = Provider.autoDispose<SyncPlayCatalog>((ref) {
  final account = ref.watch(userProvider);
  if (account == null) throw const SyncPlayFailure(SyncPlayFailureCode.denied);
  final api = createJellyfinApiForAccount(
    ref,
    account.credentials.url,
    account.credentials.header(ref),
    privateLink: true,
  );
  ref.onDispose(() {
    api.client.httpClient.close();
    api.client.dispose();
  });
  return SyncPlayCatalog(api, account.id);
});

final syncPlaySearchProvider = FutureProvider.autoDispose
    .family<SyncPlayPage, SyncPlaySearch>(
      (ref, search) => ref.watch(syncPlayCatalogProvider).search(search),
    );

final syncPlayNextEpisodeProvider = FutureProvider.autoDispose
    .family<SyncPlayMedia?, SyncPlayEpisodeKey>(
      (ref, entry) => ref.watch(syncPlayCatalogProvider).nextEpisode(entry),
    );

class SyncPlayCatalog {
  const SyncPlayCatalog(this.api, this.userId);

  final jf.JellyfinOpenApi api;
  final String userId;
  static const pageSize = 25;
  static const _timeout = Duration(seconds: 10);

  Future<SyncPlayPage> search(SyncPlaySearch search) async {
    final term = search.query.trim();
    final seriesId = search.seriesId;
    final response =
        await (seriesId == null
                ? api.usersUserIdItemsGet(
                    userId: userId,
                    recursive: true,
                    isMissing: false,
                    isPlaceHolder: false,
                    searchTerm: term.isEmpty ? null : term,
                    includeItemTypes: [
                      jf.BaseItemKind.movie,
                      jf.BaseItemKind.episode,
                      if (term.isNotEmpty) jf.BaseItemKind.series,
                    ],
                    sortBy: term.isEmpty ? [jf.ItemSortBy.datecreated] : null,
                    sortOrder: term.isEmpty ? [jf.SortOrder.descending] : null,
                    startIndex: search.offset,
                    limit: pageSize,
                    enableImages: false,
                  )
                : api.showsSeriesIdEpisodesGet(
                    seriesId: syncPlayId(seriesId),
                    userId: userId,
                    isMissing: false,
                    startIndex: search.offset,
                    limit: pageSize,
                    enableImages: false,
                  ))
            .timeout(_timeout);
    final rows = response.body?.items;
    if (!response.isSuccessful || rows == null) {
      throw const SyncPlayFailure(SyncPlayFailureCode.server);
    }
    final items = rows
        .map(SyncPlayMedia.fromDto)
        .whereType<SyncPlayMedia>()
        .where(
          (item) => seriesId == null || item.kind == SyncPlayMediaKind.episode,
        )
        .toList(growable: false);
    final total = response.body?.totalRecordCount;
    return (
      items: items,
      hasMore:
          rows.isNotEmpty &&
          (total != null && total > 0
              ? search.offset + rows.length < total
              : rows.length == pageSize),
    );
  }

  Future<SyncPlayMedia?> nextEpisode(SyncPlayEpisodeKey entry) async {
    final seriesId = syncPlayId(entry.seriesId);
    final episodeId = syncPlayId(entry.episodeId);
    // Use series order, not watch history. Never guess the next episode by
    // incrementing a number or choosing an unrelated first result.
    final response = await api
        .showsSeriesIdEpisodesGet(
          seriesId: seriesId,
          userId: userId,
          isMissing: false,
          adjacentTo: episodeId,
          enableImages: false,
        )
        .timeout(_timeout);
    final rows = response.body?.items;
    if (!response.isSuccessful || rows == null) {
      throw const SyncPlayFailure(SyncPlayFailureCode.server);
    }
    final current = rows.indexWhere((dto) => dto.id == episodeId);
    if (current < 0 || current + 1 >= rows.length) return null;
    final next = rows[current + 1];
    if (next.seriesId != seriesId || next.id == episodeId) return null;
    final item = SyncPlayMedia.fromDto(next);
    return item?.kind == SyncPlayMediaKind.episode ? item : null;
  }
}
