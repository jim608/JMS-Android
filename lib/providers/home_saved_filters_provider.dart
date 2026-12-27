import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/library_filter_model.dart';
import 'package:jms/models/library_filters_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/library_search_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/request_limiter.dart';

const homeSavedFilterPreviewLimit = 12;

// Rows share the same request budget only for the current server and login.
final _previewReads = Provider.autoDispose((ref) {
  ref.watch(userProvider.select((user) => (user?.id, user?.credentials, user?.policy)));
  ref.watch(serverUrlProvider);
  ref.watch(offlineStateProvider);
  final reads = _PreviewReads(ref.watch(jellyApiProvider));
  ref.onDispose(() => reads.active = false);
  return reads;
});

class _PreviewReads {
  _PreviewReads(this.api);
  final JellyService api;
  bool active = true;
  final _slots = RequestLimiter(6);
  final _pending = <String?, List<_Page>>{};

  Future<List<ItemBaseModel>> load(String? parentId, LibraryFilterModel filters, _Row row) {
    final pages = _pending.putIfAbsent(parentId, () => []);
    if (filters.sortingOption != SortingOptions.random) {
      final shared = pages.firstWhereOrNull((page) => page.filters == filters);
      if (shared != null) {
        if (shared.canShare(row)) {
          shared.rows.add(row);
          return shared.items;
        }
        // Existing consumers can finish, but later rows must not join a superseded request.
        pages.remove(shared);
      }
    }

    final page = _Page(filters, row);
    pages.add(page);
    page.items = _slots.run(() async {
      try {
        if (!active || page.rows.every((row) => !row.active)) return const <ItemBaseModel>[];
        final response = await queryLibraryItems(
          api,
          filters,
          parentId: parentId,
          limit: homeSavedFilterPreviewLimit,
          enableTotalRecordCount: false,
          recursive: parentId == null ? true : null,
          includeChildCount: filters.hideEmptyShows,
        );
        if (response != null) return response.items;
      } catch (_) {
        // Transport errors may include the private URL. Treat them like denied pages.
      } finally {
        if (pages.remove(page) && pages.isEmpty) _pending.remove(parentId);
      }
      for (final row in page.rows) {
        row.active = false;
      }
      throw StateError('Unable to load saved filter preview');
    });
    return page.items;
  }
}

class _Page {
  _Page(this.filters, _Row row) : rows = [row];
  final LibraryFilterModel filters;
  final List<_Row> rows;
  late final Future<List<ItemBaseModel>> items;
  // A refresh starts a new request even when a second pin still needs the previous one.
  bool canShare(_Row next) => rows.any((row) => row.active) && rows.every((row) => row.id != next.id);
}

class _Row {
  _Row(this.id);
  final String id;
  bool active = true;
}

final homeSavedFilterPreviewProvider = FutureProvider.autoDispose.family<List<ItemBaseModel>, String>((ref, id) async {
  final saved = ref.watch(
    userProvider.select(
      (account) => account?.savedLibraryFilters.firstWhereOrNull(
        (saved) => saved.id == id && saved.placements[FilterSortKey.dashboard] == true,
      ),
    ),
  );
  if (saved == null || ref.watch(offlineStateProvider)) return const [];

  final reads = ref.watch(_previewReads);
  final filters = saved.filter;
  final parents = <String?>{if (saved.ids.isEmpty) null, ...saved.ids};
  final row = _Row(id);
  ref.onDispose(() => row.active = false);
  final responses = await Future.wait(parents.map((id) => reads.load(id, filters, row)), eagerError: true);
  if (!row.active || !reads.active) return const [];
  final items = <String, ItemBaseModel>{
    for (final response in responses)
      for (final item in response) item.id: item,
  }.values.toList().hideEmptyChildren(filters.hideEmptyShows);
  if (parents.length > 1) {
    if (filters.sortingOption == SortingOptions.random) {
      items.shuffle();
    } else {
      items.sort((a, b) => sortItems(a, b, filters.sortingOption, filters.sortOrder));
    }
  }
  return items.take(homeSavedFilterPreviewLimit).toList();
});
