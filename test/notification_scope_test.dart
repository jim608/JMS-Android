import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/background/update_notifications_worker.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/last_seen_notifications_model.dart';
import 'package:jms/models/notification_model.dart';
import 'package:jms/models/seerr_credentials_model.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/util/deep_link_helper.dart';

const _user = 'same-user';
const _serverA = 'first';
const _serverB = 'second';
final _before = DateTime.now().toUtc().subtract(const Duration(hours: 4));
final _added = _before.add(const Duration(hours: 2));

AccountModel _account(String server, {bool hidden = false, bool enabled = true}) => AccountModel(
  id: _user,
  name: 'Synthetic account',
  avatar: '',
  lastUsed: _before,
  credentials: CredentialsModel(serverId: server, url: 'https://$server.example.invalid', serverName: 'Fixture'),
  updateNotificationsEnabled: enabled,
  includeHiddenViews: hidden,
);

http.Response _json(Object value) =>
    http.Response(jsonEncode(value), 200, headers: {'content-type': 'application/json'});

Map<String, Object> _movie(String id, [DateTime? date]) => {
  'Id': id,
  'Name': 'Synthetic $id',
  'Type': 'Movie',
  'DateCreated': (date ?? _added).toIso8601String(),
};

typedef _Handler = FutureOr<http.Response> Function(Uri);
Future<LastSeenNotificationsModel?> _check(_Handler handler, {bool debug = false}) => http.runWithClient(
  () => performHeadlessUpdateCheck(debug: debug),
  () => MockClient((request) async {
    expect(request.url.host, endsWith('.example.invalid'));
    return handler(request.url);
  }),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AndroidFlutterLocalNotificationsPlugin.registerWith();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late SharedHelper shared;
  final shown = <({String id, DeepLinkTarget link, int nativeId, String group})>[];
  bool Function(DeepLinkTarget)? reject;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    shared = SharedHelper(sharedPreferences: await SharedPreferences.getInstance());
    await shared.saveAccounts([_account(_serverA)]);
    await shared.setLastSeenNotifications(LastSeenNotificationsModel(updatedAt: _before));
    shown.clear();
    reject = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'show') return;
      final args = call.arguments as Map;
      final payload = args['payload'] as String;
      if (payload.isEmpty) return;
      final link = DeepLinkTarget.parse(Uri.parse(payload))!;
      if (reject?.call(link) == true) throw PlatformException(code: 'fixture unavailable');
      shown.add((
        id: link.itemId ?? 'seerr',
        link: link,
        nativeId: args['id'] as int,
        group: args['platformSpecifics']['groupKey'] as String,
      ));
      return null;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('equal account and item IDs stay distinct between servers in storage, links and OS grouping', () async {
    await shared.saveAccounts([_account(_serverA), _account(_serverB)]);
    await _check((_) => _json([_movie('common')]));
    final saved = shared.lastSeenNotifications.lastSeen;
    expect(saved.length, 2);
    expect(saved.map((entry) => entry.userId), everyElement(_user));
    expect(shown.map((n) => n.link.serverId), unorderedEquals([_serverA, _serverB]));
    expect(shown.map((n) => n.link.userId), everyElement(_user));
    expect(shown.map((n) => n.nativeId).toSet().length, 2);
    expect(shown.map((n) => n.group).toSet().length, 2);
  });

  test('an unscoped legacy entry is not silently reassigned when a second server checks in', () async {
    const legacy = NotificationModel(key: 'old', id: 'old', title: 'Legacy', payLoad: 'jms:///seerr');
    await shared.setLastSeenNotifications(
      LastSeenNotificationsModel(
        updatedAt: _before,
        lastSeen: const [
          LastSeenModel(userId: _user, lastNotifications: [legacy]),
        ],
      ),
    );
    await _check((_) => _json([_movie('new')]));
    final entries = shared.lastSeenNotifications.lastSeen;
    expect(entries.map((e) => e.lastNotifications.single.id), unorderedEquals(['old', 'new']));
  });

  for (final type in ['tv', 'movie', 'unknown']) {
    test('Seerr $type fallback retains both parts of the notification identity', () async {
      final media = type == 'unknown' ? null : SeerrMedia(mediaType: type, tmdbId: 43);
      final notification = NotificationModel.fromSeerrRequest(
        SeerrMediaRequest(id: 17, media: media),
        await AppLocalizations.delegate.load(const Locale('en')),
        userId: _user,
        serverId: _serverB,
      )!;
      final target = DeepLinkTarget.parse(Uri.parse(notification.payLoad))!;
      expect((target.userId, target.serverId), (_user, _serverB));
    });
  }

  test('a failed server catches up after recovery without replaying another server', () async {
    await shared.saveAccounts([_account(_serverA), _account(_serverB)]);
    var online = false;
    http.Response fetch(Uri url) {
      if (url.host.startsWith('first.') && !online) return http.Response('unavailable', 503);
      return _json([_movie(url.host.split('.').first)]);
    }

    await _check(fetch);
    expect(shown.map((e) => e.id), [_serverB]);
    online = true;
    await _check(fetch);
    await _check(fetch);
    expect(shown.map((e) => e.id), [_serverB, _serverA]);
  });

  test('a valid empty scan advances only its own source even if the other source is offline', () async {
    await shared.saveAccounts([_account(_serverA), _account(_serverB)]);
    await _check((url) => url.host.startsWith('first.') ? http.Response('unavailable', 503) : _json([]));
    await _check((url) => _json([_movie(url.host.split('.').first)]));
    expect(shown.map((e) => e.id), [_serverA]);
  });

  test('a late result is discarded when background notifications are disabled during the fetch', () async {
    final response = Completer<http.Response>();
    final entered = Completer<void>();
    final check = _check((_) {
      entered.complete();
      return response.future;
    });
    await entered.future.timeout(const Duration(seconds: 3));
    await shared.saveAccounts([_account(_serverA, enabled: false)]);
    response.complete(_json([_movie('stale')]));
    await check;
    expect(shown, isEmpty);
  });

  test('all hidden-view fallbacks still respect the last successful check', () async {
    await shared.saveAccounts([_account(_serverA, hidden: true)]);
    await _check(
      (url) => url.path.endsWith('/UserViews')
          ? _json({'Items': [], 'TotalRecordCount': 0})
          : _json([_movie('fresh'), _movie('stale', _before.subtract(const Duration(days: 1)))]),
    );
    expect(shown.map((e) => e.id), ['fresh']);
  });

  test('a failed hidden library cannot lose its arrivals on the next scan', () async {
    await shared.saveAccounts([_account(_serverA, hidden: true)]);
    var online = false;
    http.Response fetch(Uri url) {
      if (url.path.endsWith('/UserViews')) {
        return _json({
          'Items': [
            {'Id': 'west'},
            {'Id': 'east'},
          ],
          'TotalRecordCount': 2,
        });
      }
      final id = url.queryParameters['parentId']!;
      if (id == 'east' && !online) return http.Response('offline', 503);
      return _json([_movie(id)]);
    }

    await _check(fetch);
    online = true;
    await _check(fetch);
    await _check(fetch);
    expect(shown.map((e) => e.id), unorderedEquals(['west', 'east']));
  });

  test('only failed children are retried after a partial system notification failure', () async {
    reject = (link) => link.itemId == 'not-yet';
    http.Response fetch(Uri _) => _json([_movie('ok'), _movie('not-yet')]);
    await _check(fetch);
    expect(shown.map((e) => e.id), ['ok']);
    reject = null;
    await _check(fetch);
    await _check(fetch);
    expect(shown.map((e) => e.id), ['ok', 'not-yet']);
  });

  test('overlapping foreground and timer checks share one scan and one delivery', () async {
    var requests = 0;
    http.Response fetch(Uri _) {
      requests++;
      return _json([_movie('only')]);
    }

    await Future.wait([_check(fetch), _check(fetch), _check(fetch)]);
    expect(requests, 1);
    expect(shown.length, 1);
  });

  test('the same server event seen ahead of the local clock is delivered once', () async {
    final dated = DateTime.now().toUtc().add(const Duration(seconds: 20));
    http.Response fetch(Uri _) => _json([_movie('same', dated)]);
    await _check(fetch);
    await _check(fetch);
    expect(shown.map((e) => e.id), ['same']);
  });

  test('debug notifications do not consume real arrivals', () async {
    http.Response fetch(Uri _) => _json([_movie('debug')]);
    await _check(fetch, debug: true);
    await _check(fetch);
    expect(shown.map((e) => e.id), ['debug', 'debug']);
  });

  test('Seerr failure does not consume its own updates or replay Jellyfin arrivals', () async {
    await shared.saveAccounts([
      _account(_serverA).copyWith(
        seerrRequestsEnabled: true,
        seerrCredentials: const SeerrCredentialsModel(
          serverUrl: 'https://requests.example.invalid',
          linkedServerId: _serverA,
          apiKey: 'synthetic',
        ),
      ),
    ]);
    var available = false;
    http.Response fetch(Uri url) {
      if (url.host.startsWith('first.')) return _json([_movie('jellyfin')]);
      if (url.path.endsWith('/auth/me')) return _json({'id': 2, 'jellyfinUserId': _user});
      if (url.path.endsWith('/request')) {
        if (!available) return http.Response('offline', 503);
        return _json({
          'results': [
            {
              'id': 7,
              'status': 1,
              'requestedBy': {'id': 5},
              'media': {'tmdbId': 31, 'mediaType': 'tv'},
              'updatedAt': _added.toIso8601String(),
            },
          ],
        });
      }
      return _json({'id': 31, 'name': 'Synthetic show'});
    }

    await _check(fetch);
    available = true;
    await _check(fetch);
    await _check(fetch);
    expect(shown.map((e) => e.id), ['jellyfin', 'seerr']);
    expect((shown.last.link.userId, shown.last.link.serverId), (_user, _serverA));
  });

  test('the first failed check establishes a starting point so a new arrival is not lost', () async {
    await shared.setLastSeenNotifications(const LastSeenNotificationsModel());
    await _check((_) => http.Response('offline', 503));
    final added = DateTime.now().toUtc();
    await _check((_) => _json([_movie('recovery', added)]));
    expect(shown.map((e) => e.id), ['recovery']);
  });

  test('an arrival rounded to the previous poll second is neither missed nor repeated', () async {
    await _check((_) => _json([]));
    final last = shared.lastSeenNotifications.updatedAt!.toUtc();
    final rounded = DateTime.utc(last.year, last.month, last.day, last.hour, last.minute, last.second);
    http.Response fetch(Uri _) => _json([_movie('boundary', rounded)]);
    await _check(fetch);
    await _check(fetch);
    expect(shown.map((e) => e.id), ['boundary']);
  });

  test('stale legacy link bytes cannot block notifications for the right account', () async {
    const legacy = NotificationModel(
      key: 'old',
      id: 'old',
      title: 'Legacy',
      payLoad: 'jms://details?id=old&serverId=%FF&userId=same-user',
    );
    await shared.setLastSeenNotifications(
      LastSeenNotificationsModel(
        updatedAt: _before,
        lastSeen: const [
          LastSeenModel(userId: _user, lastNotifications: [legacy]),
        ],
      ),
    );
    final result = await _check((_) => _json([_movie('new')]));
    expect(result?.lastSeen.length, 2);
    expect(shown.map((e) => e.id), ['new']);
  });

  test('an account removed while queued never sends a request', () async {
    await shared.saveAccounts([_account(_serverA), _account(_serverB)]);
    final hosts = <String>[];
    await _check((url) async {
      hosts.add(url.host);
      if (url.host.startsWith('first.')) await shared.saveAccounts([_account(_serverA)]);
      return _json([]);
    });
    expect(hosts, ['first.example.invalid']);
  });

  test('a source linked to another Jellyfin account never receives request metadata', () async {
    await shared.saveAccounts([
      _account(_serverB, enabled: false).copyWith(
        seerrRequestsEnabled: true,
        seerrCredentials: const SeerrCredentialsModel(
          serverUrl: 'https://requests.example.invalid',
          linkedServerId: _serverB,
          apiKey: 'synthetic',
        ),
      ),
    ]);
    final paths = <String>[];
    await _check((url) {
      paths.add(url.path);
      if (url.path.endsWith('/auth/me')) return _json({'id': 2, 'jellyfinUserId': 'another-user'});
      return _json({'results': []});
    });
    expect(paths, ['/api/v1/auth/me']);
  });

  test('duplicate Seerr responses still produce just one alert when only that source is enabled', () async {
    await shared.saveAccounts([
      _account(_serverB, enabled: false).copyWith(
        seerrRequestsEnabled: true,
        seerrCredentials: const SeerrCredentialsModel(
          serverUrl: 'https://requests.example.invalid',
          linkedServerId: _serverB,
          apiKey: 'synthetic',
        ),
      ),
    ]);
    final row = {
      'id': 7,
      'status': 1,
      'requestedBy': {'id': 5},
      'updatedAt': _added.toIso8601String(),
    };
    final hosts = <String>{};
    await _check((url) {
      hosts.add(url.host);
      if (url.path.endsWith('/auth/me')) return _json({'id': 2, 'jellyfinUserId': _user});
      return _json({
        'results': [row, row],
      });
    });
    expect(hosts, {'requests.example.invalid'});
    expect(shown.map((e) => e.id), ['seerr']);
    expect(shown.single.link.serverId, _serverB);
  });

  test('idle views share the request budget while a busy view can recover its complete window', () async {
    await shared.saveAccounts([_account(_serverA, hidden: true)]);
    final requests = <String, List<int>>{};
    await _check((url) {
      if (url.path.endsWith('/UserViews')) {
        return _json({
          'Items': [
            for (var i = 0; i < 5; i++) {'Id': 'view$i'},
          ],
          'TotalRecordCount': 5,
        });
      }
      final limit = int.parse(url.queryParameters['limit']!);
      final id = url.queryParameters['parentId']!;
      (requests[id] ??= []).add(limit);
      if (id != 'view0') return _json([]);
      return _json([for (var i = 0; i < 11 && i < limit; i++) _movie('busy$i')]);
    });
    expect(shown.map((item) => item.id).toSet(), {for (var i = 0; i < 11; i++) 'busy$i'});
    for (var i = 1; i < 5; i++) {
      expect(requests['view$i']!.single, lessThanOrEqualTo(10));
    }
    expect(requests['view0']!.length, lessThanOrEqualTo(2));
    expect(requests['view0'], everyElement(lessThanOrEqualTo(50)));
  });
}
