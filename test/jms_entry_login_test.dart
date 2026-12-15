import 'dart:async';
import 'dart:convert';

import 'package:chopper/chopper.dart';
import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/localization_delegates.dart';
import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/login_screen_model.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/auth_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/discovery_provider.dart';
import 'package:fladder/providers/image_provider.dart';
import 'package:fladder/providers/jms_entry_provider.dart';
import 'package:fladder/providers/seerr_api_provider.dart';
import 'package:fladder/providers/seerr_link_provider.dart';
import 'package:fladder/seerr/seerr_session_store.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/screens/login/login_screen_credentials.dart';
import 'package:fladder/screens/settings/widgets/jms_entry_config_tile.dart';
import 'package:fladder/services/jms_entry_cache.dart';
import 'package:fladder/services/jms_entry_discovery.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/fladder_config.dart';
import 'package:fladder/util/jms_service_config.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/seerr_test_scope.dart';

const _entryA = 'https://example.invalid/entry-a';
const _entryB = 'https://example.invalid/entry-b';
const _mediaA = 'https://example.invalid/media-a';
const _mediaB = 'https://example.invalid/media-b';
const _seerrA = 'https://example.invalid/requests-a';
const _seerrB = 'https://example.invalid/requests-b';
const _idA = 'fixture-server-a';
const _idB = 'fixture-server-b';

Response<T> _response<T>(T body) => Response(http.Response('{}', 200), body);

Response<T> _deniedResponse<T>(T body) =>
    Response(http.Response('{}', 403), body);

AccountModel _publicAccount(String url) => AccountModel(
      name: 'Fixture public user',
      id: 'fixture-public-user',
      avatar: '',
      lastUsed: DateTime.utc(2026),
      credentials: CredentialsModel(url: url),
    );

JmsServiceConfig _config(String media, String seerr) =>
    JmsServiceConfig.fromJson({
      'baseUrl': media,
      'seerrBaseUrl': seerr,
      'diagnosticsEndpoint': null,
    });

Response<AuthenticationResult> _authentication(String serverId) =>
    _response(AuthenticationResult(
      user: const UserDto(id: 'fixture-user', name: 'Fixture user'),
      accessToken: 'fixture-access-token',
      serverId: serverId,
    ));

class _Accounts implements SharedUtility {
  final accounts = <AccountModel>[];

  @override
  List<AccountModel> getAccounts() => accounts.toList();

  void _save(AccountModel account) {
    accounts.removeWhere((saved) =>
        saved.sameIdentity(account) &&
        saved.credentials.url == account.credentials.url);
    accounts.add(account);
  }

  @override
  Future<bool?> addAccount(AccountModel account) async {
    _save(account);
    return true;
  }

  @override
  Future<void> updateAccountInfo(AccountModel account) async => _save(account);

  @override
  Future<int> migrateJmsSeerrAccounts() async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
      'Unexpected account operation ${invocation.memberName}');
}

class _Images implements ImageNotifier {
  @override
  String getUserImageUrl(String id) => '';

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
      'Unexpected image operation ${invocation.memberName}');
}

class _NoDiscovery extends ServerDiscovery {
  @override
  Stream<List<DiscoveryInfo>> build() => Stream.value(const []);
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;

  @override
  JellyService build() => service;
}

class _Service implements JellyService {
  _Service(this.fixture, this.url);
  final _Fixture fixture;
  final String url;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #systemInfoPublicGet:
        fixture.infoUrls.add(url);
        if (fixture.publicInfo != null) return fixture.publicInfo!(url);
        return Future.value(_response(PublicSystemInfo(
          id: fixture.serverIds[url] ?? _idA,
          serverName: 'Synthetic media server',
        )));
      case #usersPublicGet:
        fixture.optionalCalls.add('users:$url');
        return fixture.publicUsers?.call(url) ??
            Future.value(_response(<AccountModel>[]));
      case #quickConnectEnabled:
        fixture.optionalCalls.add('quickConnect:$url');
        return fixture.quickConnectStatus?.call(url) ??
            Future.value(_response(false));
      case #getBranding:
        fixture.optionalCalls.add('branding:$url');
        return fixture.branding?.call(url) ??
            Future.value(_response(const BrandingOptionsDto()));
      case #usersAuthenticateByNamePost:
      case #quickConnectAuthenticate:
        fixture.authUrls.add(url);
        fixture.authStarted?.complete();
        return fixture.authentication?.call(url) ??
            Future.value(_authentication(fixture.serverIds[url] ?? _idA));
      default:
        throw UnsupportedError(
            'Unexpected Jellyfin operation ${invocation.memberName}');
    }
  }
}

class _DelayedSettings extends JmsEntrySettings {
  _DelayedSettings(super.preferences);
  final savingAccount = Completer<void>();
  final releaseSave = Completer<void>();

  @override
  Future<AccountModel> configureNewAccount(AccountModel account,
      {bool manual = false, String? manualSource}) async {
    savingAccount.complete();
    await releaseSave.future;
    return super.configureNewAccount(account,
        manual: manual, manualSource: manualSource);
  }
}

class _RejectingEntrySettings extends JmsEntrySettings {
  _RejectingEntrySettings(super.preferences, {required this.throwOnSave});
  final bool throwOnSave;

  @override
  Future<bool> accept(JmsEntryResolution resolution, String serverId) async {
    if (throwOnSave) throw StateError('fixture storage write failure');
    return false;
  }
}

class _Fixture {
  _Fixture(this.preferences, {JmsEntrySettings? settings, bool hostedWeb = false}) {
    if (kIsWeb) seerr.nextMeStatus = 401;
    discovery = JmsEntryDiscovery(
      client: MockClient((request) async {
        requests.add(request.url);
        if (request.url.path.endsWith('/jms-config.json')) {
          if (invalidConfig) {
            return http.Response('{', 200,
                headers: {'content-type': 'application/json'});
          }
          final config =
              request.url.path.startsWith('/entry-b/') ? configB : configA;
          return http.Response(jsonEncode(config.toJson()), 200,
              headers: {'content-type': 'application/json'});
        }
        if (request.url.path.endsWith('/System/Info/Public')) {
          return http.Response(
              jsonEncode({
                'ProductName': 'Jellyfin Server',
                'Version': '10.11.0',
                'Id': _idA,
              }),
              200,
              headers: {'content-type': 'application/json'});
        }
        throw StateError('Unexpected synthetic discovery route');
      }),
      cache: JmsEntryCache(preferences),
    );
    entrySettings = settings ?? JmsEntrySettings(preferences);
    container = ProviderContainer(overrides: [
      // Login fixtures model network responses themselves; do not start the
      // host connectivity plugin/watchdog in this externally owned container.
      offlineStateProvider.overrideWithValue(false),
      sharedPreferencesProvider.overrideWithValue(preferences),
      sharedUtilityProvider.overrideWithValue(accounts),
      imageUtilityProvider.overrideWithValue(_Images()),
      jmsEntryDiscoveryProvider.overrideWithValue(discovery),
      jmsEntrySettingsProvider.overrideWithValue(entrySettings),
      jmsHostedWebProvider.overrideWithValue(hostedWeb),
      jmsHostedWebEntryProvider.overrideWithValue(_entryA),
      seerrSessionStoreProvider.overrideWithValue(seerr.store),
      seerrHttpClientFactoryProvider.overrideWithValue(() => MockClient((call) {
        requestsToSeerr.add(call);
        final api = call.url.path.indexOf('/api/v1/');
        if (api < 0) throw StateError('Unexpected synthetic Seerr route');
        return seerr.handle(http.Request(call.method, call.url.replace(path: call.url.path.substring(api)))
          ..headers.addAll(call.headers)
          ..bodyBytes = call.bodyBytes);
      })),
      seerrJellyfinLinkFactoryProvider.overrideWithValue((account, {anonymous = false}) {
        if (anonymous) expect(account.credentials.token, isEmpty);
        return JellyfinOpenApi.create(
            baseUrl: Uri.parse(account.credentials.url),
            httpClient: MockClient((call) async {
              jellyfinProof.add((anonymous, call.url.path));
              if (call.url.path.endsWith('/System/Info/Public')) {
                return seerr.json({'Id': serverIds[account.credentials.url] ?? 'unknown'});
              }
              if (!anonymous && call.url.path.endsWith('/QuickConnect/Enabled')) return seerr.json(true);
              if (!anonymous && call.url.path.endsWith('/QuickConnect/Authorize')) {
                expect(call.url.queryParameters['code'], '123456');
                return seerr.json(true);
              }
              throw StateError('Unexpected synthetic Jellyfin proof route');
            }));
      }),
      jmsLoginConnectionProvider.overrideWithValue((credentials) {
        connectionUrls.add(credentials.url);
        return JmsLoginConnection(_Service(this, credentials.url),
            () => closedUrls.add(credentials.url));
      }),
      jellyApiProvider.overrideWith(() => _Api(_Service(this, _mediaA))),
      serverDiscoveryProvider.overrideWith(_NoDiscovery.new),
    ]);
  }

  final SharedPreferences preferences;
  final seerr = SeerrFixture()..userId = 'fixture-user';
  final requestsToSeerr = <http.Request>[];
  final jellyfinProof = <(bool, String)>[];
  final accounts = _Accounts();
  late final JmsEntryDiscovery discovery;
  late final JmsEntrySettings entrySettings;
  late final ProviderContainer container;
  JmsServiceConfig configA = _config(_mediaA, _seerrA);
  JmsServiceConfig configB = _config(_mediaB, _seerrB);
  bool invalidConfig = false;
  final requests = <Uri>[];
  final connectionUrls = <String>[];
  final closedUrls = <String>[];
  final infoUrls = <String>[];
  final authUrls = <String>[];
  final optionalCalls = <String>[];
  final serverIds = {_mediaA: _idA, _mediaB: _idB, _entryA: _idA};
  Completer<void>? authStarted;
  Future<Response<AuthenticationResult>> Function(String)? authentication;
  Future<Response<PublicSystemInfo>> Function(String)? publicInfo;
  Future<Response<List<AccountModel>>> Function(String)? publicUsers;
  Future<Response<bool>> Function(String)? quickConnectStatus;
  Future<Response<BrandingOptionsDto>> Function(String)? branding;
  AuthNotifier get auth => container.read(authProvider.notifier);

  Future<void> expectSeerr(String expected) async {
    final complete = Completer<void>();
    final subscription = container.listen(seerrLinkProvider, (_, state) {
      if (!complete.isCompleted && state == expected) complete.complete();
    }, fireImmediately: true);
    try {
      await complete.future.timeout(const Duration(seconds: 3));
    } finally {
      subscription.close();
    }
  }

  void dispose() {
    seerr.dispose();
    container.dispose();
    discovery.close();
  }
}

Future<_Fixture> _fixture({JmsEntrySettings? settings, bool hostedWeb = false}) async {
  final fixture = _Fixture(await SharedPreferences.getInstance(), settings: settings, hostedWeb: hostedWeb);
  addTearDown(fixture.dispose);
  return fixture;
}

Future<void> _pumpLogin(WidgetTester tester, _Fixture fixture, {
  Size size = const Size(1200, 1600),
  Locale locale = const Locale('en'),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: fixture.container,
    child: AdaptiveLayoutBuilder(
      child: (_) => MaterialApp(
        locale: locale,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        localizationsDelegates: FladderLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Center(
              child: SizedBox(width: 600, child: LoginScreenCredentials()),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _submitEntry(WidgetTester tester, String entry) async {
  await tester.enterText(find.byType(TextField).first, entry);
  await tester.testTextInput.receiveAction(TextInputAction.go);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String? originalBaseUrl;
  String? originalSeerr;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    originalBaseUrl = FladderConfig.baseUrl;
    originalSeerr = FladderConfig.seerrBaseUrl;
    FladderConfig.baseUrl = null;
    FladderConfig.seerrBaseUrl = null;
  });
  tearDown(() {
    FladderConfig.baseUrl = originalBaseUrl;
    FladderConfig.seerrBaseUrl = originalSeerr;
  });

  testWidgets('large text leaves room for the server address and auth link', (tester) async {
    final fixture = await _fixture();
    await _pumpLogin(tester, fixture, size: const Size(320, 568),
        locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'), textScale: 2);
    final context = tester.element(find.byType(LoginScreenCredentials));
    expect(tester.getSize(find.byType(TextField).first).width, greaterThanOrEqualTo(160));
    final label = find.text(AppLocalizations.of(context).connectWithAuthLink);
    final button = find.ancestor(of: label, matching: find.bySubtype<FilledButton>());
    await tester.ensureVisible(button);
    expect(tester.getRect(button).contains(tester.getRect(label).topLeft), isTrue);
    expect(tester.getRect(label).right, lessThanOrEqualTo(tester.getRect(button).right));
    expect(button.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hosted Web automatically connects without a server entry field', (tester) async {
    final fixture = await _fixture(hostedWeb: true);
    fixture.quickConnectStatus = (_) async => _response(true);
    await fixture.auth.initModel();
    await _pumpLogin(tester, fixture);

    expect(fixture.infoUrls, [_mediaA]);
    expect(fixture.requests.single.path, '/entry-a/jms-config.json');
    expect(fixture.container.read(authProvider).tempSeerrUrl, _seerrA);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('Using quick connect'), findsOneWidget);
    expect(find.byKey(const Key('jms-entry-direct')), findsNothing);
    expect(find.text('Connect with auth link'), findsNothing);
  });

  testWidgets('hosted Web failure has retry without editable source bypass', (tester) async {
    final fixture = await _fixture(hostedWeb: true);
    fixture.invalidConfig = true;
    await fixture.auth.initModel();
    await _pumpLogin(tester, fixture);

    expect(find.byKey(const Key('jms-entry-error')), findsOneWidget);
    expect(find.byKey(const Key('jms-entry-retry')), findsOneWidget);
    expect(find.byKey(const Key('jms-entry-direct')), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(fixture.infoUrls, isEmpty);

    fixture.invalidConfig = false;
    await tester.tap(find.byKey(const Key('jms-entry-retry')));
    await tester.pumpAndSettle();
    expect(fixture.infoUrls, [_mediaA]);
    expect(find.byType(TextField), findsNWidgets(2));
  });

  test('hosted Web ignores alternate input and direct connection requests', () async {
    final fixture = await _fixture(hostedWeb: true);
    await fixture.auth.setServer(_entryB, forceDirect: true);
    expect(fixture.requests.single.path, '/entry-a/jms-config.json');
    expect(fixture.infoUrls, [_mediaA]);
    expect(fixture.auth.entryInput, _entryA);
  });

  testWidgets('hosted Web runtime base URL keeps credential login available', (tester) async {
    FladderConfig.baseUrl = _mediaA;
    final fixture = await _fixture(hostedWeb: true);
    await fixture.auth.initModel();
    await _pumpLogin(tester, fixture);
    expect(fixture.requests, isEmpty);
    expect(fixture.infoUrls, [_mediaA]);
    expect(find.byType(TextField), findsNWidgets(2));
  });

  testWidgets('hosted Web hides the website entry settings operation', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [jmsHostedWebProvider.overrideWithValue(true)],
      child: const MaterialApp(home: JmsEntryConfigTile()),
    ));
    expect(find.byType(ListTile), findsNothing);
    expect(find.byKey(const Key('jms-entry-settings')), findsNothing);
  });

  testWidgets(
      'entry resolves services while login field preserves original input',
      (tester) async {
    final fixture = await _fixture();
    await _pumpLogin(tester, fixture);
    await _submitEntry(tester, _entryA);
    final model = fixture.container.read(authProvider);
    expect(model.serverLoginModel?.tempCredentials.url, _mediaA);
    expect(model.serverLoginModel?.tempCredentials.serverId, _idA);
    expect(model.tempSeerrUrl, _seerrA);
    expect(fixture.auth.entryInput, _entryA);
    expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        _entryA);
    expect(fixture.infoUrls, [_mediaA]);
    expect(fixture.closedUrls, [_mediaA]);
    expect(
        fixture.requests.map((uri) => uri.path), ['/entry-a/jms-config.json']);
    expect(tester.takeException(), isNull);
  });

  for (final endpoint in ['users', 'quickConnect', 'branding']) {
    for (final failure in [
      'timeout',
      'network',
      'invalid body',
      'invalid shape',
      'HTTP 403'
    ]) {
      test('optional $endpoint $failure keeps the proved manual login',
          () async {
        final fixture = await _fixture();
        final error = switch (failure) {
          'timeout' => TimeoutException('fixture optional timeout'),
          'network' => http.ClientException('fixture optional network failure'),
          'invalid shape' => TypeError(),
          _ => const FormatException('fixture optional invalid body'),
        };
        switch (endpoint) {
          case 'users':
            fixture.publicUsers = (_) async => failure == 'HTTP 403'
                ? _deniedResponse([_publicAccount(_mediaA)])
                : throw error;
          case 'quickConnect':
            fixture.quickConnectStatus = (_) async =>
                failure == 'HTTP 403' ? _deniedResponse(true) : throw error;
          case 'branding':
            fixture.branding = (_) async => failure == 'HTTP 403'
                ? _deniedResponse(const BrandingOptionsDto(
                    loginDisclaimer: 'Fixture denied disclaimer'))
                : throw error;
        }

        await fixture.auth.setServer(_entryA);

        final model = fixture.container.read(authProvider);
        expect(model.loading, isFalse);
        expect(model.errorMessage, isNull);
        expect(model.screen, LoginScreenType.login);
        expect(model.serverLoginModel?.tempCredentials.url, _mediaA);
        expect(model.serverLoginModel?.tempCredentials.serverId, _idA);
        expect(model.serverLoginModel?.tempCredentials.token, isEmpty);
        expect(model.serverLoginModel?.accounts, isEmpty);
        expect(model.serverLoginModel?.hasQuickConnect, isFalse);
        expect(model.serverLoginModel?.serverMessage, isNull);
        expect(model.tempSeerrUrl, _seerrA);
        expect(fixture.auth.entryInput, _entryA);
        expect(fixture.auth.pendingEntryChange, isNull);
        expect(
            fixture.entrySettings.forServer(_mediaA, _idA)?.config.seerrBaseUrl,
            _seerrA);
        expect(
            await JmsEntryCache(fixture.preferences)
                .read(JmsEntryDiscovery.normalizeEntry(_entryA)),
            fixture.configA);
        expect(fixture.closedUrls, [_mediaA]);
        expect(fixture.container.read(userProvider), isNull);
        expect(fixture.accounts.accounts, isEmpty);
      });
    }

    test('optional $endpoint cannot hide an unexpected scope guard failure',
        () async {
      final fixture = await _fixture();
      final error = StateError('fixture source scope guard');
      switch (endpoint) {
        case 'users':
          fixture.publicUsers = (_) async => throw error;
        case 'quickConnect':
          fixture.quickConnectStatus = (_) async => throw error;
        case 'branding':
          fixture.branding = (_) async => throw error;
      }
      await fixture.auth.setServer(_entryA);
      final model = fixture.container.read(authProvider);
      expect(model.serverLoginModel, isNull);
      expect(model.tempSeerrUrl, isNull);
      expect(model.loading, isFalse);
      expect(model.errorMessage, isNotEmpty);
      expect(fixture.closedUrls, [_mediaA]);
      expect(fixture.container.read(userProvider), isNull);
      expect(fixture.accounts.accounts, isEmpty);
    });

    test('late optional $endpoint response cannot replace a newer entry',
        () async {
      final fixture = await _fixture();
      final started = Completer<void>();
      final users = Completer<Response<List<AccountModel>>>();
      final quickConnect = Completer<Response<bool>>();
      final branding = Completer<Response<BrandingOptionsDto>>();
      switch (endpoint) {
        case 'users':
          fixture.publicUsers = (url) {
            if (url != _mediaA) {
              return Future.value(_response(<AccountModel>[]));
            }
            started.complete();
            return users.future;
          };
        case 'quickConnect':
          fixture.quickConnectStatus = (url) {
            if (url != _mediaA) return Future.value(_response(false));
            started.complete();
            return quickConnect.future;
          };
        case 'branding':
          fixture.branding = (url) {
            if (url != _mediaA) {
              return Future.value(_response(const BrandingOptionsDto()));
            }
            started.complete();
            return branding.future;
          };
      }
      final first = fixture.auth.setServer(_entryA);
      await started.future;
      await fixture.auth.setServer(_entryB);
      switch (endpoint) {
        case 'users':
          users.complete(_response([_publicAccount(_mediaA)]));
        case 'quickConnect':
          quickConnect.complete(_response(true));
        case 'branding':
          branding.complete(_response(const BrandingOptionsDto(
              loginDisclaimer: 'Fixture stale server disclaimer')));
      }
      await first;

      final model = fixture.container.read(authProvider);
      expect(model.serverLoginModel?.tempCredentials.url, _mediaB);
      expect(model.serverLoginModel?.tempCredentials.serverId, _idB);
      expect(model.serverLoginModel?.accounts, isEmpty);
      expect(model.serverLoginModel?.hasQuickConnect, isFalse);
      expect(model.serverLoginModel?.serverMessage, isNull);
      expect(model.screen, LoginScreenType.login);
      expect(model.errorMessage, isNull);
      expect(model.loading, isFalse);
      expect(model.tempSeerrUrl, _seerrB);
      expect(fixture.auth.entryInput, _entryB);
      expect(fixture.closedUrls, containsAll([_mediaA, _mediaB]));
    });
  }

  for (final failure in [
    'HTTP 503',
    'missing identity',
    'timeout',
    'invalid body'
  ]) {
    test('required public identity $failure never enters optional bootstrap',
        () async {
      final fixture = await _fixture();
      fixture.publicInfo = (_) async => switch (failure) {
            'HTTP 503' => Response(
                http.Response('{}', 503), const PublicSystemInfo(id: _idA)),
            'missing identity' => _response(const PublicSystemInfo()),
            'timeout' => throw TimeoutException('fixture required timeout'),
            _ => throw const FormatException('fixture required invalid body'),
          };
      await fixture.auth.setServer(_entryA);
      final model = fixture.container.read(authProvider);
      expect(model.serverLoginModel, isNull);
      expect(model.tempSeerrUrl, isNull);
      expect(model.loading, isFalse);
      expect(model.errorMessage, isNotEmpty);
      expect(fixture.optionalCalls, isEmpty);
      expect(fixture.entrySettings.forServer(_mediaA, _idA), isNull);
      expect(fixture.closedUrls, [_mediaA]);
      expect(fixture.container.read(userProvider), isNull);
      expect(fixture.accounts.accounts, isEmpty);
    });
  }

  test('required public identity must match the resolved server', () async {
    final fixture = await _fixture();
    await fixture.auth.connectEntryResolution(JmsEntryResolution(
      kind: JmsEntryResolutionKind.configured,
      entry: JmsEntryDiscovery.normalizeEntry(_entryA),
      config: fixture.configA,
      serverId: _idB,
    ));
    final model = fixture.container.read(authProvider);
    expect(model.serverLoginModel, isNull);
    expect(model.tempSeerrUrl, isNull);
    expect(model.loading, isFalse);
    expect(model.errorMessage, isNotEmpty);
    expect(fixture.optionalCalls, isEmpty);
    expect(fixture.entrySettings.forServer(_mediaA, _idA), isNull);
    expect(fixture.closedUrls, [_mediaA]);
    expect(fixture.accounts.accounts, isEmpty);
  });

  for (final throws in [false, true]) {
    test('entry persistence ${throws ? 'exception' : 'rejection'} blocks login',
        () async {
      final preferences = await SharedPreferences.getInstance();
      final fixture = await _fixture(
          settings: _RejectingEntrySettings(preferences, throwOnSave: throws));
      await fixture.auth.setServer(_entryA);
      final model = fixture.container.read(authProvider);
      expect(model.serverLoginModel, isNull);
      expect(model.tempSeerrUrl, isNull);
      expect(model.loading, isFalse);
      expect(model.errorMessage, isNotEmpty);
      expect(fixture.optionalCalls, isEmpty);
      expect(fixture.entrySettings.forServer(_mediaA, _idA), isNull);
      expect(fixture.closedUrls, [_mediaA]);
      expect(fixture.container.read(userProvider), isNull);
      expect(fixture.accounts.accounts, isEmpty);
    });
  }

  testWidgets('invalid config offers retry and explicit direct connection',
      (tester) async {
    final fixture = await _fixture()
      ..invalidConfig = true;
    await _pumpLogin(tester, fixture);
    await _submitEntry(tester, _entryA);
    expect(fixture.container.read(authProvider).serverLoginModel, isNull);
    expect(fixture.infoUrls, isEmpty);
    expect(find.byKey(const Key('jms-entry-retry')), findsOneWidget);
    await tester.tap(find.byKey(const Key('jms-entry-retry')));
    await tester.pumpAndSettle();
    expect(fixture.requests, hasLength(2));
    await tester.tap(find.byKey(const Key('jms-entry-direct')));
    await tester.pumpAndSettle();
    expect(fixture.requests.last.path, '/entry-a/System/Info/Public');
    expect(
        fixture.container
            .read(authProvider)
            .serverLoginModel
            ?.tempCredentials
            .url,
        _entryA);
    expect(fixture.auth.entryInput, _entryA);
    expect(fixture.container.read(authProvider).tempSeerrUrl, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changed services stay pending until the user confirms',
      (tester) async {
    final fixture = await _fixture();
    await JmsEntryCache(fixture.preferences)
        .write(JmsEntryDiscovery.normalizeEntry(_entryA), fixture.configA);
    fixture.configA = _config(_mediaB, _seerrB);
    await _pumpLogin(tester, fixture);
    await _submitEntry(tester, _entryA);
    expect(fixture.auth.pendingEntryChange, isNotNull);
    expect(fixture.infoUrls, isEmpty);
    expect(fixture.container.read(authProvider).serverLoginModel, isNull);
    await tester.tap(find.byKey(const Key('jms-entry-confirm-change')));
    await tester.pumpAndSettle();
    expect(find.text(_mediaB), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fixture.auth.pendingEntryChange, isNotNull);
    expect(
        (await JmsEntryCache(fixture.preferences)
                .read(JmsEntryDiscovery.normalizeEntry(_entryA)))
            ?.baseUrl,
        _mediaA);
    await tester.tap(find.byKey(const Key('jms-entry-confirm-change')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use these services'));
    await tester.pumpAndSettle();
    expect(fixture.auth.pendingEntryChange, isNull);
    expect(
        fixture.container
            .read(authProvider)
            .serverLoginModel
            ?.tempCredentials
            .url,
        _mediaB);
    expect(fixture.container.read(authProvider).tempSeerrUrl, _seerrB);
    expect(fixture.auth.entryInput, _entryA);
    expect(
        (await JmsEntryCache(fixture.preferences)
                .read(JmsEntryDiscovery.normalizeEntry(_entryA)))
            ?.baseUrl,
        _mediaB);
    expect(tester.takeException(), isNull);
  });

  test('an old confirmation cannot connect after a newer entry is selected',
      () async {
    final fixture = await _fixture();
    await JmsEntryCache(fixture.preferences)
        .write(JmsEntryDiscovery.normalizeEntry(_entryA), fixture.configA);
    fixture.configA = _config(_mediaB, _seerrB);
    await fixture.auth.setServer(_entryA);
    final oldPending = fixture.auth.pendingEntryChange!;
    await fixture.auth.setServer(_entryB);
    final previousCalls = fixture.connectionUrls.length;
    await fixture.auth.confirmEntryChange(expected: oldPending);
    expect(fixture.connectionUrls, hasLength(previousCalls));
    expect(fixture.auth.entryInput, _entryB);
    expect(
        fixture.container
            .read(authProvider)
            .serverLoginModel
            ?.tempCredentials
            .url,
        _mediaB);
  });

  test('confirmed entry initialization uses the immutable snapshot only once',
      () async {
    final fixture = await _fixture();
    final confirmed = await fixture.discovery.discover(_entryA);
    expect(confirmed.config?.baseUrl, _mediaA);
    expect(await fixture.auth.prepareEntryLogin(confirmed), isTrue);
    fixture.configA = _config(_mediaB, _seerrB);
    await fixture.auth.initModel();
    expect(
        fixture.container
            .read(authProvider)
            .serverLoginModel
            ?.tempCredentials
            .url,
        _mediaA);
    expect(fixture.container.read(authProvider).tempSeerrUrl, _seerrA);
    expect(fixture.infoUrls, [_mediaA]);
    expect(fixture.requests, hasLength(1));
    await fixture.auth.initModel();
    expect(fixture.infoUrls, [_mediaA]);
    expect(fixture.requests, hasLength(1));
    expect(fixture.container.read(userProvider), isNull);
  });

  test(
      'a different entry with the same Jellyfin and new Seerr needs confirmation',
      () async {
    final fixture = await _fixture();
    await fixture.auth.setServer(_entryA);
    fixture.configB = _config(_mediaA, _seerrB);
    await fixture.auth.setServer(_entryB);
    final pending = fixture.auth.pendingEntryChange;
    expect(pending, isNotNull);
    expect(fixture.container.read(authProvider).serverLoginModel, isNull);
    expect(fixture.entrySettings.forServer(_mediaA, _idA)?.config.seerrBaseUrl,
        _seerrA);
    expect(
        await JmsEntryCache(fixture.preferences)
            .read(JmsEntryDiscovery.normalizeEntry(_entryB)),
        isNull);
    await fixture.auth.confirmEntryChange(expected: pending);
    expect(fixture.auth.pendingEntryChange, isNull);
    expect(
        fixture.container
            .read(authProvider)
            .serverLoginModel
            ?.tempCredentials
            .url,
        _mediaA);
    expect(fixture.container.read(authProvider).tempSeerrUrl, _seerrB);
    expect(fixture.entrySettings.forServer(_mediaA, _idA)?.config.seerrBaseUrl,
        _seerrB);
    expect(fixture.auth.entryInput, _entryB);
  });

  test('returning to accounts rejects a late public server response', () async {
    final fixture = await _fixture();
    final probing = Completer<void>();
    final response = Completer<Response<PublicSystemInfo>>();
    fixture.publicInfo = (_) {
      probing.complete();
      return response.future;
    };
    final connecting = fixture.auth.setServer(_entryA);
    await probing.future;
    fixture.auth.goUserSelect();
    response.complete(_response(const PublicSystemInfo(
        id: _idA, serverName: 'Synthetic media server')));
    await connecting;
    final model = fixture.container.read(authProvider);
    expect(model.serverLoginModel, isNull);
    expect(model.screen, LoginScreenType.users);
    expect(model.loading, isFalse);
    expect(model.tempSeerrUrl, isNull);
    expect(fixture.auth.pendingEntryChange, isNull);
    expect(fixture.entrySettings.forServer(_mediaA, _idA), isNull);
    expect(fixture.closedUrls, [_mediaA]);
  });

  for (final quickConnect in [false, true]) {
    test(
        'late ${quickConnect ? 'Quick Connect' : 'password'} result cannot bind A token to B',
        () async {
      final fixture = await _fixture();
      await fixture.auth.setServer(_entryA);
      final result = Completer<Response<AuthenticationResult>>();
      fixture.authStarted = Completer<void>();
      fixture.authentication = (_) => result.future;
      final authentication = quickConnect
          ? fixture.auth.authenticateUsingSecret('fixture-quick-connect')
          : fixture.auth.authenticateByName('fixture-user', 'fixture-password');
      await fixture.authStarted!.future;
      await fixture.auth.setServer(_entryB);
      result.complete(_authentication(_idA));
      await authentication;
      expect(fixture.authUrls, [_mediaA]);
      expect(fixture.container.read(userProvider), isNull);
      expect(fixture.accounts.accounts, isEmpty);
      final credentials = fixture.container
          .read(authProvider)
          .serverLoginModel!
          .tempCredentials;
      expect(credentials.url, _mediaB);
      expect(credentials.serverId, _idB);
      expect(credentials.token, isEmpty);
      expect(fixture.container.read(authProvider).tempSeerrUrl, _seerrB);
    });
  }

  for (final timeout in [false, true]) {
    testWidgets(
        'password ${timeout ? 'timeout' : 'network failure'} restores the login button and closes the connection',
        (tester) async {
      final fixture = await _fixture();
      await _pumpLogin(tester, fixture);
      await _submitEntry(tester, _entryA);
      final pending = Completer<Response<AuthenticationResult>>();
      fixture.authentication = (_) => pending.future;
      await tester.enterText(find.byType(TextField).at(1), 'fixture-user');
      await tester.enterText(find.byType(TextField).at(2), 'fixture-password');
      await tester.pump();
      final loginButton = find.byType(FilledButton);
      expect(loginButton, findsOneWidget);
      await tester.tap(loginButton);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      if (timeout) {
        // Advance the actual AuthNotifier deadline without waiting in real time.
        await tester.pump(const Duration(seconds: 31));
      } else {
        pending.completeError(
            http.ClientException('Synthetic network unavailable'));
      }
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<FilledButton>(loginButton).onPressed, isNotNull);
      expect(fixture.authUrls, [_mediaA]);
      expect(fixture.closedUrls, [_mediaA, _mediaA]);
      expect(fixture.container.read(userProvider), isNull);
      expect(fixture.accounts.accounts, isEmpty);
      expect(
          fixture.container
              .read(authProvider)
              .serverLoginModel
              ?.tempCredentials
              .token,
          isEmpty);
      if (timeout) {
        pending.complete(_authentication(_idA));
        await tester.pump();
        expect(fixture.container.read(userProvider), isNull);
        expect(fixture.accounts.accounts, isEmpty);
      }
      // Let the actual error snackbar expire before disposing this widget tree.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  test('successful login stores the proved URL and its Seerr source', () async {
    final fixture = await _fixture();
    await fixture.auth.setServer(_entryA);
    final result = await fixture.auth
        .authenticateByName('fixture-user', 'fixture-password');
    expect(result?.body?.credentials.url, _mediaA);
    expect(result?.body?.credentials.serverId, _idA);
    expect(result?.body?.seerrCredentials?.serverUrl, _seerrA);
    expect(fixture.container.read(userProvider)?.credentials.url, _mediaA);
    expect(fixture.accounts.accounts.single.credentials.url, _mediaA);
    expect(fixture.authUrls, [_mediaA]);
    expect(fixture.infoUrls, [_mediaA, _mediaA]);
    await fixture.expectSeerr('connected');
    final login = fixture.requestsToSeerr.singleWhere((call) => call.method == 'POST');
    expect(login.url.toString(), '$_seerrA/api/v1/auth/jellyfin');
    expect(jsonDecode(login.body), {'username': 'fixture-user', 'password': 'fixture-password'});
    expect(fixture.jellyfinProof.single.$1, isTrue);
    expect(fixture.requestsToSeerr.every((r) => !r.headers.toString().contains('fixture-access-token')), isTrue);
    expect(jsonEncode(fixture.accounts.accounts.single.toJson()), isNot(contains('fixture-password')));
    expect(jsonEncode(fixture.accounts.accounts.single.toJson()), isNot(contains('connect.sid')));
  });

  test('the media session is usable while request-service login is still pending', () async {
    final fixture = await _fixture();
    final started = Completer<void>();
    final finish = Completer<void>();
    fixture.seerr.beforeLogin = () {
      started.complete();
      return finish.future;
    };
    await fixture.auth.setServer(_entryA);
    final response = await fixture.auth.authenticateByName('fixture-user', 'fixture-password');
    expect(response?.body?.id, 'fixture-user');
    await started.future.timeout(const Duration(seconds: 3));
    expect(fixture.container.read(seerrLinkProvider), 'connecting');
    await fixture.auth.switchUser();
    finish.complete();
    await Future<void>.delayed(Duration.zero);
    expect(fixture.container.read(userProvider), isNull);
    expect(fixture.seerr.store.values, isEmpty);
    expect(fixture.container.read(seerrLinkProvider), isNot('connected'));
  });

  test('an unverified cross-origin service never receives a silent password', () async {
    final fixture = await _fixture();
    fixture.configA = _config(_mediaA, 'https://other.invalid/requests');
    await fixture.auth.setServer(_entryA);
    final response = await fixture.auth.authenticateByName('fixture-user', 'fixture-password');
    expect(response?.body?.id, 'fixture-user');
    await fixture.expectSeerr('binding_unverified');
    expect(fixture.requestsToSeerr.where((call) => call.method == 'POST'), isEmpty);
  });

  test('an advertised different Jellyfin cannot use same-origin fallback', () async {
    final fixture = await _fixture();
    fixture.seerr.advertisedJellyfin = _mediaB;
    await fixture.auth.setServer(_entryA);
    await fixture.auth.authenticateByName('fixture-user', 'fixture-password');
    await fixture.expectSeerr('identity_mismatch');
    expect(fixture.requestsToSeerr.where((call) => call.method == 'POST'), isEmpty);
  });

  test('manual unbound sources cannot silently collect the JMS password', () async {
    final fixture = await _fixture();
    fixture.seerr.advertisedJellyfin = _mediaA;
    await fixture.auth.setServer(_entryA);
    fixture.auth.setTempSeerrUrl('https://override.invalid/requests');
    await fixture.auth.authenticateByName('fixture-user', 'fixture-password');
    await Future<void>.delayed(Duration.zero);
    expect(fixture.requestsToSeerr, isEmpty);
    expect(fixture.container.read(userProvider)?.id, 'fixture-user');
  });

  test('JMS Quick Connect uses a separate verified challenge without forwarding the login secret', () async {
    final fixture = await _fixture();
    await fixture.auth.setServer(_entryA);
    final login = await fixture.auth.authenticateUsingSecret('fixture-quick-connect');
    expect(login.isSuccess, isTrue);
    await fixture.expectSeerr('connected');
    expect(fixture.requestsToSeerr.where((call) => call.url.path.endsWith('/quickconnect/initiate')), hasLength(1));
    for (final call in fixture.requestsToSeerr) {
      expect('${call.url} ${call.body} ${call.headers}', isNot(contains('fixture-quick-connect')));
      expect(call.url.path, isNot(endsWith('/auth/jellyfin')));
    }
  });

  test('an unavailable request service does not block media login', () async {
    final fixture = await _fixture();
    fixture.seerr.statusStatus = 503;
    await fixture.auth.setServer(_entryA);
    await fixture.auth.authenticateByName('fixture-user', 'fixture-password');
    await fixture.expectSeerr('service_unavailable');
    expect(fixture.container.read(userProvider)?.id, 'fixture-user');
    expect(fixture.requestsToSeerr.where((call) => call.method == 'POST'), isEmpty);
  });

  test('stored identities are rechecked on sign-in, an expired cookie renews once', () async {
    final fixture = await _fixture();
    await fixture.auth.setServer(_entryA);
    await fixture.auth.authenticateByName('fixture-user', 'fixture-password');
    await fixture.expectSeerr('connected');
    final saved = fixture.container.read(userProvider)!;
    fixture.requestsToSeerr.clear();
    await fixture.auth.restoreSeerrSession(saved);
    expect(fixture.requestsToSeerr.single.url.path, endsWith('/auth/me'));
    fixture.seerr.nextMeStatus = 401;
    fixture.requestsToSeerr.clear();
    await fixture.auth.restoreSeerrSession(saved, username: 'fixture-user', password: 'fixture-password');
    expect(fixture.container.read(seerrLinkProvider), 'connected');
    expect(fixture.requestsToSeerr.where((call) => call.method == 'POST'), hasLength(1));
  });

  test('a server switch during account settings save rejects the stale account',
      () async {
    final prefs = await SharedPreferences.getInstance();
    final settings = _DelayedSettings(prefs);
    final fixture = await _fixture(settings: settings);
    await fixture.auth.setServer(_entryA);
    final authentication =
        fixture.auth.authenticateByName('fixture-user', 'fixture-password');
    await settings.savingAccount.future;
    await fixture.auth.setServer(_entryB);
    settings.releaseSave.complete();
    final result = await authentication;
    expect(result?.body, isNull);
    expect(fixture.container.read(userProvider), isNull);
    expect(fixture.accounts.accounts, isEmpty);
    expect(
        fixture.container
            .read(authProvider)
            .serverLoginModel
            ?.tempCredentials
            .url,
        _mediaB);
  });

  test('authentication from a different server identity is never stored',
      () async {
    final fixture = await _fixture();
    await fixture.auth.setServer(_entryA);
    fixture.authentication = (_) async => _authentication(_idB);
    final result = await fixture.auth
        .authenticateByName('fixture-user', 'fixture-password');
    expect(result?.body, isNull);
    expect(fixture.container.read(userProvider), isNull);
    expect(fixture.accounts.accounts, isEmpty);
    expect(fixture.infoUrls, [_mediaA]);
  });
}
