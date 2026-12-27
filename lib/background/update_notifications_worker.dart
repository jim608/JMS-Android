import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:ui' show Locale, IsolateNameServer;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb, mapEquals;

import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/last_seen_notifications_model.dart';
import 'package:jms/models/notification_model.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/services/notification_service.dart';
import 'package:jms/util/notification_helpers.dart';
import 'package:jms/util/jms_test_profile_policy.dart';

const String updateTaskName = 'nl.jknaapen.fladder.update_notifications_check';
const String updateTaskNameDebug = 'nl.jknaapen.fladder.update_notifications_check_debug';
const String updateWorkerPortName = 'fladder_notification_update_worker_port';

@pragma('vm:entry-point')
void callbackDispatcher() {
  if (JmsTestProfilePolicy.enabled) return;
  Workmanager().executeTask((taskName, inputData) async {
    try {
      switch (taskName) {
        case updateTaskName:
          return await performHeadlessUpdateCheck() != null;
        case updateTaskNameDebug:
          return await performHeadlessUpdateCheck(debug: true) != null;
        default:
          return false;
      }
    } catch (e) {
      log('Notification worker failed: ${e.runtimeType}');
      return false;
    }
  });
}

Future<LastSeenNotificationsModel?>? _pending;

@pragma('vm:entry-point')
Future<LastSeenNotificationsModel?> performHeadlessUpdateCheck({
  int limit = 50,
  bool debug = false,
  bool includeHiddenViews = false,
}) {
  if (JmsTestProfilePolicy.enabled || kIsWeb) return Future.value();
  // Desktop timers, startup and manual checks can race in the same isolate.
  return _pending ??= _check(limit, debug, includeHiddenViews).whenComplete(() {
    _pending = null;
  });
}

Future<LastSeenNotificationsModel?> _check(int limit, bool debug, bool includeHiddenViews) async {
  try {
    final started = DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final helper = SharedHelper(sharedPreferences: prefs);
    final accounts = helper.getAccounts().where((a) => a.updateNotificationsEnabled || a.seerrRequestsEnabled);
    if (accounts.isEmpty) return null;

    var locale = const Locale('en');
    try {
      locale = helper.clientSettings.selectedLocale ?? locale;
    } catch (error) {
      log('Notification locale unavailable: ${error.runtimeType}');
    }
    final l10n = await AppLocalizations.delegate.load(locale);
    final previous = helper.lastSeenNotifications;
    final previousRows = previous.lastSeen;
    var rows = previousRows;
    var complete = true;
    var attempted = false;
    for (final account in accounts) {
      final shown = <NotificationModel>[];
      for (final seerr in [false, true]) {
        if (!_enabled(account, seerr)) continue;
        try {
          if (!await _current(helper, account, seerr)) continue;
          attempted = true;
          await _scan(
            helper,
            account,
            seerr,
            l10n,
            previous.updatedAt ?? started,
            started,
            shown,
            debug: debug,
            limit: limit,
            includeHiddenViews: includeHiddenViews,
          );
        } catch (error) {
          // An offline library or notification channel cannot consume another source's events.
          log('Notification source unavailable: ${error.runtimeType}');
          complete = false;
        }
      }
      if (shown.isNotEmpty) {
        rows = NotificationHelpers.replaceOrAppendLastSeen(
          rows,
          LastSeenModel(userId: account.id, lastNotifications: shown),
        );
      }
    }

    if (debug || !attempted || (!complete && identical(rows, previousRows))) return previous;
    final updated = previous.copyWith(lastSeen: rows, updatedAt: complete ? started : previous.updatedAt);
    await helper.setLastSeenNotifications(updated);
    try {
      IsolateNameServer.lookupPortByName(updateWorkerPortName)?.send(jsonEncode(updated));
    } catch (error) {
      log('Notification refresh unavailable: ${error.runtimeType}');
    }
    return updated;
  } catch (error) {
    log('Notification check failed: ${error.runtimeType}');
    return null;
  }
}

bool _enabled(AccountModel account, bool seerr) {
  if (account.id.isEmpty || account.credentials.serverId.isEmpty) return false;
  if (!seerr) return account.updateNotificationsEnabled && account.credentials.url.isNotEmpty;
  final service = account.seerrCredentials;
  return account.seerrRequestsEnabled &&
      service != null &&
      service.isConfigured &&
      (service.linkedServerId.isEmpty || service.linkedServerId == account.credentials.serverId);
}

Future<bool> _current(SharedHelper helper, AccountModel original, bool seerr) async {
  // The scheduled mobile worker has its own preferences cache.
  if (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) {
    await helper.sharedPreferences.reload();
  }
  return helper.getAccounts().any((account) {
    if (!account.sameIdentity(original) || !_enabled(account, seerr)) return false;
    if (!seerr) {
      return account.credentials.url == original.credentials.url &&
          account.credentials.token == original.credentials.token &&
          account.includeHiddenViews == original.includeHiddenViews;
    }
    final active = account.seerrCredentials!;
    final old = original.seerrCredentials!;
    return active.serverUrl == old.serverUrl &&
        active.apiKey == old.apiKey &&
        mapEquals(active.customHeaders, old.customHeaders);
  });
}

Future<void> _scan(
  SharedHelper helper,
  AccountModel account,
  bool seerr,
  AppLocalizations l10n,
  DateTime legacy,
  DateTime started,
  List<NotificationModel> shown, {
  required bool debug,
  required int limit,
  required bool includeHiddenViews,
}) async {
  final prefs = helper.sharedPreferences;
  final credentials = account.credentials;
  final group = NotificationHelpers.digest([
    credentials.serverId,
    account.id,
    seerr ? 'seerr' : 'jellyfin',
    if (seerr) account.seerrCredentials!.serverUrl,
  ]);
  // Keep legacy JSON readable. The sidecar holds only a successful watermark
  // and bounded event digests, not account names, service URLs or titles.
  final key = 'jms.notifications.v1.$group';
  final raw = prefs.get(key);
  var cursor = legacy;
  final sent = <String>{};
  if (raw is String) {
    try {
      final saved = jsonDecode(raw) as Map;
      cursor = DateTime.parse(saved['since'] as String);
      sent.addAll((saved['sent'] as List).whereType<String>());
    } catch (error) {
      log('Notification checkpoint unreadable: ${error.runtimeType}');
    }
  }
  if (cursor.isAfter(started)) cursor = started;
  // A server may round new arrivals down to the second of our previous poll.
  final overlap = raw == null ? Duration.zero : const Duration(seconds: 1);
  final since = cursor.subtract(debug ? Duration(days: seerr ? 12 : 3) : overlap);
  final first = shown.length;
  var done = false, retired = false;
  try {
    final messages = seerr
        ? await _requests(account, l10n, since)
        : await _items(account, l10n, since, limit, includeHiddenViews || account.includeHiddenViews);
    final seen = <String>{};
    final pending = {
      for (final message in messages)
        if (seen.add(message.digest) && (debug || !sent.contains(message.digest))) message.item: message.digest,
    };

    if (pending.isNotEmpty) {
      if (!await _current(helper, account, seerr)) {
        retired = true;
        throw StateError('Notification owner changed');
      }
      await NotificationService.showGroupedNotifications(
        group,
        credentials.serverName.isEmpty ? 'JMS' : credentials.serverName,
        pending.keys.toList(),
        seerr ? l10n.notificationNewRequests(pending.length) : l10n.notificationNewItems(pending.length),
        onShown: (item) {
          shown.add(item);
          sent.add(pending[item]!);
        },
      );
    }
    done = true;
  } finally {
    // Failure preserves the old cursor. A partially delivered group retains
    // only accepted children, so retrying the failed ones cannot replay them.
    if (!debug && !retired && (done || first < shown.length || raw == null)) {
      final saved = jsonEncode({
        'since': (done ? started : cursor).toUtc().toIso8601String(),
        'sent': sent.skip(sent.length > 512 ? sent.length - 512 : 0).toList(),
      });
      if (!await prefs.setString(key, saved)) throw StateError('Notification checkpoint failed');
    }
  }
}

typedef _Event = ({NotificationModel item, String digest});

_Event _event(NotificationModel item, DateTime? added) =>
    (item: item, digest: NotificationHelpers.digest([item.key, added?.microsecondsSinceEpoch]));

Future<List<_Event>> _items(AccountModel account, AppLocalizations l10n, DateTime since, int limit, bool hidden) async {
  final dtoItems = await NotificationHelpers.fetchLatestItems(
    account.credentials.url,
    account.id,
    account.credentials.token,
    limit,
    includeHiddenViews: hidden,
    since: since,
  );
  final notifications = NotificationModel.createList(
    dtoItems.map((d) => ItemBaseModel.fromBaseDto(d, null)).toList(),
    l10n,
    userId: account.id,
    serverId: account.credentials.serverId,
  );
  final dates = {for (final item in dtoItems) item.id: item.dateLastMediaAdded ?? item.dateCreated};
  return [for (final item in notifications) _event(item, dates[item.id])];
}

Future<List<_Event>> _requests(AccountModel account, AppLocalizations l10n, DateTime since) async {
  final api = NotificationHelpers.createSeerrClient(account.seerrCredentials!);
  try {
    final requests = await NotificationHelpers.fetchSeerrRequests(api, since, 10, account.id);
    final notifications = <_Event>[];
    for (final request in requests) {
      final tmdbId = request.media?.tmdbId;
      String? title;
      String? image;
      try {
        if (tmdbId != null) {
          const timeout = Duration(seconds: 8);
          if (request.media?.mediaType?.toLowerCase().contains('tv') == true) {
            final response = await api.getTvDetails(tmdbId).timeout(timeout);
            title = response.body?.name;
            image = response.body?.posterUrl;
          } else {
            final response = await api.getMovieDetails(tmdbId).timeout(timeout);
            title = response.body?.title;
            image = response.body?.posterUrl;
          }
        }
      } catch (error) {
        log('Notification details unavailable: ${error.runtimeType}');
      }
      final message = NotificationModel.fromSeerrRequest(
        request,
        l10n,
        title: title,
        image: image,
        userId: account.id,
        serverId: account.credentials.serverId,
      );
      if (message != null) notifications.add(_event(message, request.updatedAt ?? request.createdAt));
    }
    return notifications;
  } finally {
    api.client.dispose();
  }
}
