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
  final _slots = RequestLimiter(6);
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
    Future<ServerQueryResult> request(int parent, int offset, int size) => _slots.run(() async {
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
          enableTotalRecordCount: size == 0 || (direct && _counts == null && kind == BaseItemKind.photo),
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
    });

    if (direct) {
      final page = await request(0, start, limit);
      final items = page.items.whereType<T>().toList();
      final end = start + items.length;
      final known = _counts?.single ?? page.totalRecordCount;
      if (known != null && known >= end) _counts ??= [known];
      final total = known != null && known >= end ? known : (items.length == limit ? end + 1 : end);
      return (items: items, totalCount: total);
    }

    _counts ??= await Future.wait(
      List.generate(parents.length, (i) async {
        final page = await request(i, 0, 0);
        final total = page.totalRecordCount ?? (page.items.isNotEmpty ? page.items.length : null);
        if (total == null || total < 0) throw StateError('Unknown library size');
        return total;
      }),
    );
    final counts = _counts!;
    final total = counts.fold(0, (n, v) => n + v);
    if (start >= total || limit == 0) return (items: <T>[], totalCount: total);

    Future<List<T>> range(int offset, int length) async {
      final plan = _PagePlan(counts, offset, length);
      final pages = List<List<T>?>.filled(counts.length, null);
      Future<void> fill(int i) async {
        final page = await request(i, plan.starts[i], plan.lengths[i]);
        pages[i] = page.items.whereType<T>().toList();
      }

      await Future.wait([
        for (int i = 0; i < counts.length; i++)
          if (plan.lengths[i] > 0) fill(i),
      ]);
      final cursors = List.filled(counts.length, 0);
      final result = <T>[];
      for (final source in plan.order) {
        final index = cursors[source]++;
        final rows = pages[source]!;
        if (index >= rows.length) {
          // A concurrent removal changed the plan. Retry with fresh counts.
          _counts = null;
          throw StateError('Library changed while loading');
        }
        result.add(rows[index]);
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
