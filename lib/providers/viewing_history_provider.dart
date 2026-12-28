import 'dart:async';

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
  final processor = HistoryProcessor(libraryPath: const String.fromEnvironment('JMS_HISTORY_RUST_LIBRARY'));
  var closed = false;
  void close() {
    if (closed) return;
    closed = true;
    processor.close();
    api.client.httpClient.close();
    api.client.dispose();
  }

  ref.onDispose(close);
  try {
    final history = await ViewingHistory.load(api, account.$1, () => ref.mounted, processor);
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
// Pass through the raw response. Decoding here would block the UI before
// the history worker could receive the bytes.
class _HistoryPages extends JsonConverter {
  const _HistoryPages();

  @override
  Future<Response<Body>> convertResponse<Body, Item>(Response response) async {
    if (Body != BaseItemDtoQueryResult) throw StateError('Unexpected history request');
    return Response<Body>(response.base, null);
  }
}
