import 'dart:convert';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/seerr_credentials_model.dart';
import 'package:fladder/providers/seerr_api_provider.dart';
import 'package:fladder/providers/seerr_service_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/seerr/seerr_chopper_service.dart';
import 'package:fladder/seerr/seerr_cookie_jar.dart';
import 'package:fladder/seerr/seerr_json_converter.dart';
import 'package:fladder/seerr/seerr_session_store.dart';
import 'package:fladder/seerr/seerr_source.dart';

AccountModel seerrFixtureAccount({String id = 'aabbcc', bool bound = true}) =>
    AccountModel(
      name: '測試使用者',
      id: id,
      avatar: '',
      lastUsed: DateTime(2026),
      credentials: CredentialsModel(
          serverId: 'fixture-server', url: 'https://example.invalid/jellyfin'),
      seerrCredentials: SeerrCredentialsModel(
          serverUrl: jmsSeerrSource,
          linkedServerId: bound ? 'fixture-server' : ''),
    );

class SeerrFixtureUser extends User {
  SeerrFixtureUser(this.account);
  final AccountModel account;
  @override
  AccountModel? build() => account;
  @override
  set userState(AccountModel? value) => state = value;
}

class SeerrFixtureStore extends SeerrSessionStore {
  final values = <String, String>{};
  final jars = <String, SeerrCookieJar>{};
  final staged = <String, SeerrCookieJar>{};
  @override
  Future<String?> read(AccountModel account) async =>
      values[SeerrSessionStore.key(account)];

  @override
  Future<String?> readForRequest(AccountModel account, Uri requestUri) async {
    final source = Uri.tryParse(account.seerrCredentials?.serverUrl ?? '');
    if (source?.hasAuthority != true || source!.origin != requestUri.origin) {
      return null;
    }
    final scope = SeerrSessionStore.key(account, origin: requestUri);
    final pending = staged[scope];
    if (pending != null) return pending.headerFor(requestUri);
    final jar = jars[scope];
    if (jar != null) return jar.headerFor(requestUri);
    final cookie = values[scope];
    if (cookie == null) return null;
    final restored = SeerrCookieJar(requestUri);
    restored.ingest(requestUri, [
      for (final pair in cookie.split(';')) '${pair.trim()}; Path=/; Secure'
    ]);
    jars[scope] = restored;
    return restored.headerFor(requestUri);
  }

  @override
  String? readStagedForRequest(AccountModel account, Uri requestUri) {
    final source = Uri.tryParse(account.seerrCredentials?.serverUrl ?? '');
    if (source?.hasAuthority != true || source!.origin != requestUri.origin) {
      return null;
    }
    return staged[SeerrSessionStore.key(account, origin: requestUri)]
        ?.headerFor(requestUri);
  }

  @override
  Future<bool> stageFromResponse(
      AccountModel account, Uri responseUri, List<String> setCookieHeaders,
      {bool replaceExisting = false}) async {
    final source = Uri.tryParse(account.seerrCredentials?.serverUrl ?? '');
    if (source?.hasAuthority != true || source!.origin != responseUri.origin) {
      return false;
    }
    final scope = SeerrSessionStore.key(account, origin: responseUri);
    final jar = replaceExisting
        ? SeerrCookieJar(responseUri)
        : staged[scope] ?? jars[scope] ?? SeerrCookieJar(responseUri);
    final received = jar.ingest(responseUri, setCookieHeaders);
    if (jar.isEmpty) {
      staged.remove(scope);
    } else {
      staged[scope] = jar;
    }
    return received;
  }

  @override
  Future<bool> commitStaged(AccountModel account, Uri uri) async {
    final scope = SeerrSessionStore.key(account, origin: uri);
    final jar = staged.remove(scope);
    if (jar == null) return false;
    final cookie = jar.headerFor(uri.replace(path: '/api/v1/auth/me'));
    if (cookie == null) return false;
    jars[scope] = jar;
    values[scope] = cookie;
    return true;
  }

  @override
  void discardStaged(AccountModel account, Uri uri) {
    staged.remove(SeerrSessionStore.key(account, origin: uri));
  }

  @override
  Future<bool> writeFromResponse(AccountModel account, Uri responseUri,
      List<String> setCookieHeaders) async {
    final source = Uri.tryParse(account.seerrCredentials?.serverUrl ?? '');
    if (source?.hasAuthority != true || source!.origin != responseUri.origin) {
      return false;
    }
    final scope = SeerrSessionStore.key(account, origin: responseUri);
    final jar = jars.putIfAbsent(scope, () => SeerrCookieJar(responseUri));
    final received = jar.ingest(responseUri, setCookieHeaders);
    final cookie = jar.headerFor(responseUri.replace(path: '/api/v1/auth/me'));
    if (cookie == null) {
      values.remove(scope);
    } else {
      values[scope] = cookie;
    }
    return received;
  }

  @override
  Future<void> write(AccountModel account, String? cookie) async {
    jars.remove(SeerrSessionStore.key(account));
    staged.remove(SeerrSessionStore.key(account));
    if (cookie?.isNotEmpty == true) {
      values[SeerrSessionStore.key(account)] = cookie!;
    } else {
      values.remove(SeerrSessionStore.key(account));
    }
  }
}

class SeerrFixture {
  SharedPreferences? preferences;

  Future<void> initializePreferences() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  }

  final calls = <http.Request>[];
  http.Response? Function(http.Request)? respond;
  final clients = <ChopperClient>[];
  final store = SeerrFixtureStore();
  String userId = 'aabbcc';
  String version = '2.7.3';
  int authStatus = 200;
  int? nextMeStatus;
  String? meSetCookie;
  bool authSendsCookie = true;
  int statusStatus = 200;
  int issueStatus = 200;
  int quickConnectInitiateStatus = 200;
  bool quickConnectSendsCookieOnError = false;
  String advertisedJellyfin = '';
  Future<void> Function()? beforeLogin;
  Future<void> Function()? beforeQuickConnectInitiate;
  bool requested = false;
  bool reported = false;
  int issueType = 3;
  String issueMessage = '第 3 集 00:12:34 字幕動畫未顯示（合成測試）';

  Map<String, dynamic> get user => {
        'id': 1,
        'displayName': '測試使用者',
        'jellyfinUserId': userId,
        'permissions': 4194304 | 32
      };
  Map<String, dynamic> get media =>
      {'id': 7, 'tmdbId': 42, 'mediaType': 'movie', 'status': 3};
  Map<String, dynamic> get request => {
        'id': 10,
        'media': media,
        'status': 2,
        'requestedBy': user,
        'is4k': false
      };
  Map<String, dynamic> get issue => {
        'id': 91,
        'issueType': issueType,
        'status': 1,
        'media': media,
        'createdBy': user,
        'createdAt': '2026-09-23T01:00:00Z',
        'updatedAt': '2026-09-23T02:00:00Z',
        'comments': [
          {
            'id': 1,
            'user': user,
            'message': issueMessage,
            'createdAt': '2026-09-23T01:00:00Z'
          }
        ]
      };

  http.Response json(Object data,
          {int status = 200, bool cookie = false, String? setCookie}) =>
      http.Response(jsonEncode(data), status, headers: {
        'content-type': 'application/json',
        if (cookie)
          'set-cookie': 'connect.sid=TEST_ONLY; Path=/; HttpOnly; Secure',
        if (setCookie != null) 'set-cookie': setCookie
      });

  Future<http.Response> handle(http.Request call) async {
    calls.add(call);
    final response = respond?.call(call);
    if (response != null) return response;
    final path = call.url.path;
    if (path == '/api/v1/auth/me') {
      final status = nextMeStatus ?? authStatus;
      nextMeStatus = null;
      return json(
          status == 403
              ? {
                  'status': 403,
                  'error': 'You do not have permission to access this endpoint'
                }
              : user,
          status: status,
          setCookie: meSetCookie);
    }
    if (path == '/api/v1/status') {
      return json({'version': version}, status: statusStatus);
    }
    if (path == '/api/v1/settings/public') {
      return json({
        'initialized': true,
        'mediaServerType': 2,
        'mediaServerLogin': true,
        'jellyfinExternalHost': advertisedJellyfin
      });
    }
    if (path == '/api/v1/auth/jellyfin') {
      await beforeLogin?.call();
      return json(
          authStatus == 403
              ? {'status': 403, 'message': 'Access denied.'}
              : user,
          status: authStatus,
          cookie: authStatus == 200 && authSendsCookie);
    }
    if (path.endsWith('/quickconnect/initiate')) {
      await beforeQuickConnectInitiate?.call();
      return json({'code': '123456', 'secret': 'aabbccddeeff00112233'},
          status: quickConnectInitiateStatus,
          cookie: quickConnectSendsCookieOnError &&
              quickConnectInitiateStatus >= 400);
    }
    if (path.endsWith('/quickconnect/check')) {
      return json({'authenticated': true});
    }
    if (path.endsWith('/quickconnect/authenticate')) {
      return json(user, cookie: true);
    }
    if (path == '/api/v1/issue' && call.method == 'POST') {
      reported = true;
      final body = jsonDecode(call.body) as Map<String, dynamic>;
      issueType = body['issueType'] as int;
      issueMessage = body['message'] as String;
      return json(issue, status: 201);
    }
    if (path == '/api/v1/issue') {
      if (issueStatus == 403) {
        return json({
          'status': 403,
          'error': 'You do not have permission to access this endpoint'
        }, status: 403);
      }
      return json({
        'results': reported ? [issue] : [],
        'pageInfo': {'pages': 1, 'results': reported ? 1 : 0}
      });
    }
    if (path.startsWith('/api/v1/issue/91')) return json(issue);
    if (path == '/api/v1/request' && call.method == 'POST') {
      requested = true;
      return json(request, status: 201);
    }
    if (path == '/api/v1/user/1/requests' || path == '/api/v1/request') {
      return json({
        'results': requested ? [request] : [],
        'pageInfo': {'pages': 1}
      });
    }
    if (path == '/api/v1/user/1/quota') {
      return json({
        'movie': {'remaining': 5, 'restricted': false, 'limit': 5, 'days': 7},
        'tv': {'remaining': 5, 'restricted': false, 'limit': 5, 'days': 7}
      });
    }
    if (path == '/api/v1/movie/42' || path == '/api/v1/tv/42') {
      return json({
        'id': 42,
        'title': '測試影片',
        'name': '測試影集',
        'overview': '這是隔離測試的合成媒體，沒有送出正式點片。',
        'mediaInfo': {
          ...media,
          'mediaType': path.contains('/tv/') ? 'tv' : 'movie',
          'requests': requested ? [request] : []
        },
        'seasons': [
          {'seasonNumber': 1, 'episodeCount': 12},
          {'seasonNumber': 2, 'episodeCount': 8}
        ]
      });
    }
    if (path == '/api/v1/search') {
      return json({
        'page': 1,
        'totalPages': 1,
        'totalResults': 1,
        'results': [
          {
            'id': 42,
            'mediaType': 'movie',
            'title': '測試影片',
            'overview': '隔離測試資料',
            'mediaInfo': media
          }
        ]
      });
    }
    if (path.endsWith('/watchproviders/regions') || path.endsWith('/regions')) {
      return json([]);
    }
    if (path.contains('/ratings')) return json({});
    if (path.contains('/recommendations') || path.contains('/similar')) {
      return json({'results': []});
    }
    return json({}, status: 404);
  }

  List<Override> overrides({AccountModel? account}) => [
        if (preferences != null)
          sharedPreferencesProvider.overrideWithValue(preferences!),
        userProvider.overrideWith(
            () => SeerrFixtureUser(account ?? seerrFixtureAccount())),
        seerrSessionStoreProvider.overrideWithValue(store),
        seerrApiProvider.overrideWith(() => _FixtureApi(this)),
      ];

  void dispose() {
    for (final client in clients) {
      client.dispose();
    }
  }
}

class _FixtureApi extends SeerrApi {
  _FixtureApi(this.fixture);
  final SeerrFixture fixture;
  @override
  SeerrService build() {
    final account =
        ref.watch(userProvider.select((value) => value?.seerrCredentials));
    var active = true;
    ref.onDispose(() => active = false);
    final client = ChopperClient(
        client: MockClient(fixture.handle),
        converter: const SeerrJsonConverter(),
        interceptors: [
          SeerrRequest(
              account?.serverUrl ?? jmsSeerrSource,
              {
                if (account?.sessionCookie.isNotEmpty == true)
                  'Cookie': account!.sessionCookie
              },
              {},
              () => active,
              account: ref.read(userProvider),
              sessionStore: fixture.store,
              expectedJellyfinUserId: ref.read(userProvider)?.id,
              onDiagnostic: (diagnostic) {
            if (active) {
              ref.read(seerrDiagnosticProvider.notifier).state = diagnostic;
            }
          })
        ]);
    fixture.clients.add(client);
    return SeerrService(ref, SeerrChopperService.create(client));
  }
}
