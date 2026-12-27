import 'dart:async';
import 'dart:convert' show jsonDecode;

import 'package:chopper/chopper.dart' show JsonConverter, Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart' show offlineStateProvider;
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/services/viewing_history.dart';

/// Only observed while the statistics tab is open. Bind all pages to the
/// original login, even if another server becomes active during a request.
final viewingHistoryProvider = FutureProvider.autoDispose<ViewingHistory?>((ref) async {
  final account = ref.watch(
    userProvider.select(
      (user) => user == null || user.policy?.isDisabled == true || user.policy?.enableMediaPlayback == false
          ? null
          : (user.id, user.credentials),
    ),
  );
  if (account == null ||
      account.$1.isEmpty ||
      account.$2.serverId.isEmpty ||
      account.$2.url.isEmpty ||
      account.$2.token.isEmpty ||
      ref.watch(incognitoProvider) ||
      ref.watch(offlineStateProvider)) {
    return null;
  }
  final api = createJellyfinApiForAccount(
    ref,
    account.$2.url,
    account.$2.header(ref),
    privateLink: true,
    converter: const _HistoryPages(),
  );
  // The private-link transport injects its own HTTP client into Chopper.
  // Close it on navigation or account change, even with a page in flight.
  var closed = false;
  void close() {
    if (closed) return;
    closed = true;
    api.client.httpClient.close();
    api.client.dispose();
  }

  ref.onDispose(close);
  try {
    final history = await ViewingHistory.load(api, account.$1, () => ref.mounted);
    if (!ref.mounted) return null;
    // A bounded reuse window for a completed snapshot. Never retain partial
    // requests or errors. Dependency changes and manual refresh still dispose it.
    final lease = ref.keepAlive();
    final expiry = Timer(const Duration(seconds: 45), lease.close);
    ref.onDispose(expiry.cancel);
    return history;
  } catch (_) {
    if (!ref.mounted) return null;
    // Never pass response bodies, account URLs or title data to error reports.
    throw StateError('Jellyfin viewing history unavailable');
  } finally {
    close();
  }
}, retry: (_, _) => null);

// This converter is installed only on the history provider's private client.
// Preserve the generated request, item kinds and user-data semantics without
// decoding playback streams, artwork and chapters for every item in the library.
class _HistoryPages extends JsonConverter {
  const _HistoryPages();

  @override
  Object? tryDecodeJson(String data) => jsonDecode(data);

  @override
  Future<Response<Body>> convertResponse<Body, Item>(Response response) async {
    if (Body != BaseItemDtoQueryResult) throw StateError('Unexpected history request');
    final page = (await super.convertResponse(response)).body as Map<String, dynamic>;
    final rows = page['Items'] as List;
    final result = BaseItemDtoQueryResult(
      totalRecordCount: (page['TotalRecordCount'] as num?)?.toInt(),
      startIndex: (page['StartIndex'] as num?)?.toInt(),
      items: [for (final row in rows) _item(row as Map<String, dynamic>)],
    );
    return response.copyWith<Body>(body: result as Body);
  }

  static BaseItemDto _item(Map<String, dynamic> row) => BaseItemDto(
    id: row['Id'] as String?,
    type: baseItemKindNullableFromJson(row['Type']),
    name: row['Name'] as String?,
    seriesId: row['SeriesId'] as String?,
    seriesName: row['SeriesName'] as String?,
    runTimeTicks: (row['RunTimeTicks'] as num?)?.toInt(),
    genres: row['Genres'] == null ? const [] : List<String>.from(row['Genres'] as List),
    userData: row['UserData'] == null ? null : UserItemDataDto.fromJson(row['UserData'] as Map<String, dynamic>),
  );
}
