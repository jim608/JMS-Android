import 'dart:collection';
import 'dart:math';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/library_filter_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/util/map_bool_helper.dart';
import 'package:jms/util/request_limiter.dart';

/// Pages over several libraries share one global cursor. A small library drops
/// out of the rotation when exhausted. Keep only counts, never account media.
class LibraryMediaPages<T extends ItemBaseModel> {
  LibraryMediaPages(this.filters, this.parents, this.recursive, this.kind, this.shuffle);

  final LibraryFilterModel filters;
  final List<String?> parents;
  final bool? recursive;
  final BaseItemKind kind;
  final bool shuffle;
  static const _parallelism = 6;
  final _slots = RequestLimiter(_parallelism);
  late final _criteria = (
    genres: filters.genres.included,
    tags: filters.tags.included,
    ratings: filters.officialRatings.included,
    years: filters.years.included,
    studios: filters.studios.included.map((s) => s.id).toList(),
    flags: filters.itemFilters.included,
    // A new server-side shuffle for each offset would duplicate or lose rows.
    order: filters.sortingOption == SortingOptions.random
        ? [ItemSortBy.sortname, ItemSortBy.datecreated]
        : filters.sortingOption.toSortBy,
  );
  late final _fields = [
    ItemFields.primaryimageaspectratio,
    ItemFields.parentid,
    ItemFields.overview,
    if (kind == BaseItemKind.audio) ...[
      ItemFields.mediasources,
      ItemFields.mediastreams,
    ] else ...[
      ItemFields.genres,
      ItemFields.tags,
      ItemFields.datecreated,
      ItemFields.datelastmediaadded,
      ItemFields.originaltitle,
      ItemFields.customrating,
    ],
  ];
  List<int>? _counts;
  late final _seed = Random().nextInt(0x7fffffff);

  Future<({List<T> items, int totalCount})> fetch(JellyService Function() api, int start, int limit) async {
    if (start < 0 || limit < 0) throw ArgumentError('Invalid library range');
    if (parents.isEmpty) return (items: <T>[], totalCount: 0);
    final random = shuffle || filters.sortingOption == SortingOptions.random;
    final direct = parents.length == 1 && !random;
    var failed = false;
    Future<ServerQueryResult> request(int parent, int offset, int size, {bool count = false}) async {
      if (failed) throw StateError('Library page cancelled');
      try {
        final response = await api().itemsGet(
          parentId: parents[parent],
          searchTerm: filters.searchQuery.isEmpty ? null : filters.searchQuery,
          genres: _criteria.genres,
          tags: _criteria.tags,
          recursive: recursive,
          officialRatings: _criteria.ratings,
          years: _criteria.years,
          isMissing: false,
          limit: size,
          startIndex: offset,
          enableTotalRecordCount: count || size == 0 || (direct && _counts == null && kind == BaseItemKind.photo),
          collapseBoxSetItems: false,
          studioIds: _criteria.studios,
          sortBy: _criteria.order,
          sortOrder: [filters.sortOrder.sortOrder],
          fields: size == 0 ? const [] : _fields,
          isFavorite: filters.favourites,
          filters: _criteria.flags,
          includeItemTypes: [kind],
          enableImages: size > 0,
          enableUserData: size > 0,
          imageTypeLimit: 1,
        );
        if (response.isSuccessful && response.body != null) return response.body!;
      } catch (_) {
        // Do not forward private transport details to the loading UI.
      }
      failed = true;
      throw StateError('Library page unavailable');
    }

    // Keep at most one worker per slot, even for hundreds of sources.
    Future<void> parallel(int length, Future<void> Function(int) job) async {
      if (length == 1) return _slots.run(() => job(0));
      var next = 0;
      Future<void> worker() async {
        while (!failed && next < length) {
          try {
            await job(next++);
          } catch (_) {
            failed = true;
            rethrow;
          }
        }
      }

      await Future.wait([for (var i = 0; i < min(_parallelism, length); i++) _slots.run(worker)]);
    }

    // A proxy may cap Limit below the requested window. Advance by the
    // actual rows returned and keep each continuation under the same limiter.
    Future<List<T>> rows(int parent, int offset, int size, [ServerQueryResult? head]) async {
      final items = <T>[];
      Set<(String, String?)>? seen;
      var known = _counts?[parent];
      do {
        final cursor = offset + items.length;
        final remaining = size - items.length;
        final page = head ?? await request(parent, cursor, remaining);
        head = null;
        final values = page.items;
        if (values.isEmpty || size == 0) {
          if (direct) {
            if (size == 0) {
              known ??= page.totalRecordCount;
            } else {
              final count = page.totalRecordCount;
              known = items.isEmpty && (count ?? 0) > 0 ? min(cursor, count!) : cursor;
            }
          }
          break;
        }
        if ((page.startIndex ?? 0) > 0 && page.startIndex != cursor) {
          _counts = null;
          throw StateError('Library page did not advance');
        }
        // Even a correct cursor can overlap after a concurrent insertion.
        // Check within this source only, preserving distinct playlist entries.
        if (items.isNotEmpty) seen ??= {for (final item in items) (item.id, item.playlistId)};
        final n = min(values.length, remaining);
        for (var j = 0; j < n; j++) {
          final item = values[j];
          if (item is! T) throw StateError('Unexpected library media');
          if (seen != null && !seen.add((item.id, item.playlistId))) {
            _counts = null;
            throw StateError('Library changed while loading');
          }
          items.add(item);
        }
        if (direct) {
          final end = offset + items.length;
          if (known == null || known < end) {
            known = (page.totalRecordCount ?? 0) >= end ? page.totalRecordCount : null;
          }
          if (known == end) break;
        }
      } while (items.length < size);
      if (direct) {
        _counts = known == null ? null : [known];
      } else if (items.length != size) {
        // A concurrent removal changed the plan. Retry with fresh counts.
        _counts = null;
        throw StateError('Library changed while loading');
      }
      return items;
    }

    if (direct) {
      final items = await _slots.run(() => rows(0, start, limit));
      final total = _counts?.single ?? (start + items.length + (limit > 0 && items.length == limit ? 1 : 0));
      return (items: items, totalCount: total);
    }

    // Each source contributes at least its share of the first round, unless
    // it runs out. Reuse these rows with the count, then fetch only gaps.
    final heads = _counts == null && start == 0 && !random && limit >= parents.length
        ? List<ServerQueryResult?>.filled(parents.length, null)
        : null;
    if (_counts == null) {
      final totals = List<int>.filled(parents.length, 0);
      await parallel(parents.length, (i) async {
        final size = heads == null ? 0 : limit ~/ parents.length + (i < limit % parents.length ? 1 : 0);
        final page = await request(i, 0, size, count: true);
        // Preserve the count-only path when a server omits totals on content queries.
        final counts = size > 0 && page.totalRecordCount == null ? await request(i, 0, 0) : page;
        var total = counts.totalRecordCount;
        if (total == null && counts.items.isNotEmpty) {
          // Limit=0 can mean all rows or a server-default page. Verify the
          // end before trusting a page length as an exact library count.
          final length = counts.items.length;
          final probe = await request(i, length, 1, count: true);
          total = probe.totalRecordCount ?? (probe.items.isEmpty ? length : null);
          if (total != null && total < length + probe.items.length) throw StateError('Invalid library size');
        }
        if (total == null || total < 0 || (size > 0 && total < page.items.length)) {
          failed = true;
          throw StateError('Unknown library size');
        }
        if (heads != null) heads[i] = page;
        totals[i] = total;
      });
      _counts = totals;
    }
    final counts = _counts!;
    final total = counts.fold(0, (n, v) => n + v);
    if (start >= total || limit == 0) return (items: <T>[], totalCount: total);

    Future<List<T>> range(int offset, int length) async {
      final plan = _PagePlan(counts, offset, length);
      final pages = List<List<T>?>.filled(counts.length, null);
      Future<void> fill(int i) async {
        pages[i] = await rows(i, plan.starts[i], plan.lengths[i], heads?[i]);
      }

      final sources = [
        for (int i = 0; i < counts.length; i++)
          if (plan.lengths[i] > 0) i,
      ];
      await parallel(sources.length, (j) => fill(sources[j]));
      final cursors = List.filled(counts.length, 0);
      final result = <T>[];
      for (final source in plan.order) {
        final index = cursors[source]++;
        result.add(pages[source]![index]);
      }
      return result;
    }

    // Pick one rotation per queue, then shuffle inside each fetched page.
    // Every source row is visited exactly once, even at the wrap boundary.
    final length = min(limit, total - start);
    final offset = random ? (start + (_seed % total)) % total : start;
    final first = min(length, total - offset);
    final items = await range(offset, first);
    if (length > first) items.addAll(await range(0, length - first));
    if (random) items.shuffle(Random(_seed + start));
    return (items: items, totalCount: total);
  }
}

class _PagePlan {
  _PagePlan(List<int> counts, int start, int length)
    : starts = List.filled(counts.length, 0),
      lengths = List.filled(counts.length, 0) {
    // Binary search the number of complete rounds, then skip the partial
    // round. Work depends on the number of libraries, not the scroll depth.
    int consumed(int rounds) => counts.fold(0, (n, count) => n + min(rounds, count));
    var low = 0, high = start + 1;
    while (low + 1 < high) {
      final mid = (low + high) ~/ 2;
      if (consumed(mid) <= start) {
        low = mid;
      } else {
        high = mid;
      }
    }
    var skip = start - consumed(low);
    final active = ListQueue<int>();
    final advanced = <int>[];
    for (int i = 0; i < counts.length; i++) {
      starts[i] = min(counts[i], low);
      if (starts[i] >= counts[i]) continue;
      if (skip > 0) {
        skip--;
        starts[i]++;
        if (starts[i] < counts[i]) advanced.add(i);
      } else {
        active.add(i);
      }
    }
    active.addAll(advanced);
    while (order.length < length && active.isNotEmpty) {
      final i = active.removeFirst();
      order.add(i);
      lengths[i]++;
      if (starts[i] + lengths[i] < counts[i]) active.addLast(i);
    }
  }
  final List<int> starts, lengths;
  final order = <int>[];
}
