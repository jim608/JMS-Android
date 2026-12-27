import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto, BaseItemKind;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/auth_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/deep_link_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/login/lock_screen.dart';
import 'package:jms/screens/shared/passcode_input.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/deep_link_helper.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/jms_test_profile_policy.dart';

AccountModel _account(String user, String server) => AccountModel(
  name: 'Member $user at $server',
  id: user,
  avatar: '',
  lastUsed: DateTime.utc(2026),
  credentials: CredentialsModel(serverId: server, url: 'https://$server.invalid'),
);

class _Routes extends RootStackRouter {
  VoidCallback? afterHome;

  @override
  Future<void> replaceAll(
    List<PageRouteInfo> routes, {
    OnNavigationFailure? onFailure,
    bool updateExistingRoutes = true,
  }) async {
    await super.replaceAll(routes, onFailure: onFailure, updateExistingRoutes: updateExistingRoutes);
    if (routes.first.routeName == DashboardRoute.name) afterHome?.call();
  }

  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      page: PageInfo(DashboardRoute.name, builder: (_) => const Scaffold(body: Text('home'))),
      path: '/',
    ),
    for (final name in [DetailsRoute.name, SeerrRoute.name, SeerrDetailsRoute.name, LoginRoute.name, LockRoute.name])
      AutoRoute(
        page: PageInfo(name, builder: (_) => Scaffold(body: Text(name))),
        path: name == DetailsRoute.name ? '/details' : '/$name',
      ),
  ];
}

class _Saved implements SharedUtility {
  final accounts = <AccountModel>[];
  Completer<void>? saving;

  @override
  List<AccountModel> getAccounts() => accounts.toList();

  @override
  Future<void> updateAccountInfo(AccountModel account) async {
    await saving?.future;
  }

  @override
  dynamic noSuchMethod(Invocation call) => throw UnsupportedError(call.memberName.toString());
}

class _Auth extends AuthNotifier {
  _Auth(super.ref);

  @override
  Future<void> restoreSeerrSession(AccountModel owner, {String? username, String? password}) async {}
}

class _Service implements JellyService {
  int checks = 0;
  int status = 200;
  Completer<void>? hold;

  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) async {
    checks++;
    await hold?.future;
    return Response(
      http.Response('', status),
      status == 200
          ? MovieModel.fromBaseDto(BaseItemDto(id: itemId, name: 'film', type: BaseItemKind.movie), null)
          : null,
    );
  }

  @override
  dynamic noSuchMethod(Invocation call) => throw UnsupportedError(call.memberName.toString());
}

class _Api extends JellyApi {
  _Api(this.api);
  final _Service api;
  @override
  JellyService build() => api;
}

void main() {
  final a = _account('a', 's1');
  final b = _account('b', 's2');
  const owned = 'jms://details?id=same&userId=a&serverId=s1';
  const seerr = 'jms://seerr/movie/23?userId=a&serverId=s1';
  late _Saved saved;
  late _Routes router;
  late _Service api;
  late ProviderContainer container;
  late DeepLinkNotifier links;
  late List<String> probes;

  void login(AccountModel? user) => container.read(userProvider.notifier).loginUser(user);
  void lock(bool value) => container.read(lockScreenActiveProvider.notifier).state = value;

  Future<void> mount(WidgetTester tester, AccountModel? active, {bool offline = false, String? launch}) async {
    if (launch != null) {
      tester.platformDispatcher.defaultRouteNameTestValue = launch;
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    }
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    router = _Routes();
    api = _Service();
    probes = [];
    saved = _Saved();
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        sharedUtilityProvider.overrideWithValue(saved),
        authProvider.overrideWith(_Auth.new),
        offlineStateProvider.overrideWithValue(offline),
        jellyApiProvider.overrideWith(() => _Api(api)),
        jellyfinPrivateClientFactoryProvider.overrideWithValue(
          () => MockClient((request) async {
            probes.add(request.url.host);
            return http.Response(
              '{"Id":"same","Name":"film","Type":"Movie"}',
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      ],
    );
    links = container.read(deepLinkProvider.notifier);
    addTearDown(() {
      links.detach(router);
      router.dispose();
      container.dispose();
    });
    login(active);
    late WidgetRef owner;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, ref, _) {
            owner = ref;
            return MaterialApp.router(
              localizationsDelegates: JmsLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => AdaptiveLayout(
                data: const AdaptiveLayoutModel(
                  viewSize: ViewSize.phone,
                  inputDevice: InputDevice.touch,
                  isDesktop: false,
                  layoutMode: LayoutMode.single,
                  platform: TargetPlatform.android,
                  posterDefaults: PosterDefaults(size: 240, ratio: .55),
                  controller: {},
                  sideBarWidth: 0,
                  topBarHeight: 0,
                  statusBarHeight: 0,
                ),
                child: child!,
              ),
              routerConfig: router.config(
                deepLinkBuilder: (link) => deepLinkBuilder(link.uri, initial: link.initial, onScoped: links.handle),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    links.attach(router, owner);
    expect(find.text('home'), findsOneWidget);
  }

  Future<void> open(WidgetTester tester, String value) async {
    links.handleLink(value);
    await tester.pumpAndSettle();
  }

  void untouched() {
    expect(router.current.name, DashboardRoute.name);
    expect(find.byType(AlertDialog), findsNothing);
    expect(probes, isEmpty);
  }

  for (final link in [owned, seerr, 'jms:///seerr?userId=a&serverId=s1']) {
    for (final offline in [false, true]) {
      testWidgets('a deleted account cannot open $link as someone else, offline=$offline', (tester) async {
        await mount(tester, b, offline: offline);
        saved.accounts.addAll([b, _account('a', 's2'), _account('b', 's1')]);
        await open(tester, link);
        untouched();
        expect(api.checks, 0);
      });
    }
  }

  for (final identity in ['userId=a', 'serverId=s1', 'userId=&serverId=', 'userId=a&userId=b&serverId=s1']) {
    testWidgets('a partial or ambiguous account is never an unscoped share, $identity', (tester) async {
      await mount(tester, b);
      saved.accounts.addAll([a, b]);
      await open(tester, 'jms://details?id=same&$identity');
      untouched();
      expect(api.checks, 0);
    });
  }

  testWidgets('duplicate saved identities cannot pick the first server or credential', (tester) async {
    await mount(tester, b);
    saved.accounts.addAll([a, a.copyWith(credentials: a.credentials.copyWith(url: 'https://other.invalid'))]);
    await open(tester, owned);
    untouched();
  });

  testWidgets('the active account can open its own item without being saved', (tester) async {
    await mount(tester, a);
    await open(tester, owned);
    expect(router.current.name, DetailsRoute.name);
    expect(api.checks, 1);
    expect(probes, isEmpty);
  });

  testWidgets('offline details and a public share still open without remote checks', (tester) async {
    await mount(tester, a, offline: true);
    await open(tester, owned);
    expect(router.current.name, DetailsRoute.name);
    router.pop();
    await tester.pumpAndSettle();
    await open(tester, 'jms://seerr/movie/23');
    expect(router.current.name, SeerrDetailsRoute.name);
    expect(api.checks, 0);
    expect(probes, isEmpty);
  });

  testWidgets('normal shared media can still offer another saved account after a denial', (tester) async {
    await mount(tester, b);
    saved.accounts.addAll([a, b]);
    api.status = 403;
    await open(tester, 'jms://details?id=same');
    expect(api.checks, 1);
    expect(probes, ['s1.invalid']);
    expect(find.text(a.name), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(container.read(userProvider)?.id, 'b');
    expect(router.current.name, DashboardRoute.name);
  });

  testWidgets('an inaccessible owned item never probes another account', (tester) async {
    await mount(tester, a);
    saved.accounts.add(b);
    api.status = 403;
    await open(tester, owned);
    untouched();
    expect(api.checks, 1);
  });

  testWidgets('signed-out links wait for login and unlock', (tester) async {
    await mount(tester, null);
    lock(true);
    await open(tester, owned);
    login(a);
    await tester.pumpAndSettle();
    untouched();
    expect(api.checks, 0);
    lock(false);
    await tester.pumpAndSettle();
    expect(router.current.name, DetailsRoute.name);
  });

  for (final change in ['logout', 'switch', 'return', 'relock', 'token', 'detach']) {
    testWidgets('a pending access check cannot navigate after $change', (tester) async {
      await mount(tester, a);
      api.hold = Completer<void>();
      await open(tester, owned);
      expect(api.checks, 1);
      switch (change) {
        case 'logout':
          login(null);
        case 'switch':
          login(_account('a', 's2'));
        case 'return':
          login(b);
          login(a);
        case 'relock':
          lock(true);
        case 'token':
          login(a.copyWith(credentials: a.credentials.copyWith(token: 'changed')));
        case 'detach':
          links.detach(router);
      }
      api.hold!.complete();
      await tester.pumpAndSettle();
      untouched();
    });
  }

  testWidgets('a switch is explicit and can return to the correct home', (tester) async {
    await mount(tester, b);
    saved.accounts.addAll([a, b]);
    await open(tester, seerr);
    expect(find.text(a.name), findsOneWidget);
    expect(container.read(userProvider)?.id, b.id);
    await tester.tap(find.text(a.name));
    await tester.pumpAndSettle();
    expect(router.current.name, SeerrDetailsRoute.name);
    expect(container.read(userProvider)?.id, a.id);
    router.pop();
    await tester.pumpAndSettle();
    expect(router.current.name, DashboardRoute.name);
    expect(probes, isEmpty);
  });

  for (final change in ['removed', 'changed', 'locked', 'logout']) {
    testWidgets('retired account selection cannot start a login after $change', (tester) async {
      await mount(tester, b);
      saved.accounts.addAll([a, b]);
      await open(tester, seerr);
      expect(find.text(a.name), findsOneWidget);
      switch (change) {
        case 'removed':
          saved.accounts.remove(a);
        case 'changed':
          saved.accounts[0] = a.copyWith(credentials: a.credentials.copyWith(token: 'new'));
        case 'locked':
          lock(true);
        case 'logout':
          login(null);
      }
      await tester.pump();
      if (find.text(a.name).evaluate().isNotEmpty) await tester.tap(find.text(a.name));
      await tester.pumpAndSettle();
      untouched();
      expect(container.read(userProvider)?.id, change == 'logout' ? null : b.id);
    });
  }

  testWidgets('locking the app retires only the account chooser, preserving an unrelated dialog', (tester) async {
    await mount(tester, b);
    saved.accounts.addAll([a, b]);
    await open(tester, owned);
    expect(find.text(a.name), findsOneWidget);
    unawaited(
      showDialog<void>(
        context: router.navigatorKey.currentContext!,
        builder: (_) => const AlertDialog(title: Text('unrelated')),
      ),
    );
    await tester.pumpAndSettle();
    lock(true);
    await tester.pumpAndSettle();
    expect(find.text('unrelated'), findsOneWidget);
    router.navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    untouched();
  });

  testWidgets('a newer login during switching wins over an earlier account save', (tester) async {
    await mount(tester, b);
    saved.accounts.addAll([a, b]);
    saved.saving = Completer<void>();
    await open(tester, seerr);
    await tester.tap(find.text(a.name));
    await tester.pumpAndSettle();
    final c = _account('c', 's3');
    login(c);
    saved.saving!.complete();
    await tester.pumpAndSettle();
    untouched();
    expect(container.read(userProvider)?.id, c.id);
  });

  testWidgets('an account removed during the login write cannot be restored by a link', (tester) async {
    await mount(tester, b);
    saved.accounts.addAll([a, b]);
    saved.saving = Completer<void>();
    await open(tester, owned);
    await tester.tap(find.text(a.name));
    await tester.pumpAndSettle();
    saved.accounts.remove(a);
    saved.saving!.complete();
    await tester.pumpAndSettle();
    untouched();
    expect(container.read(userProvider)?.id, b.id);
  });

  testWidgets('a later login while returning home prevents the previous redirect', (tester) async {
    await mount(tester, b);
    saved.accounts.addAll([a, b]);
    router.afterHome = () => login(b);
    await open(tester, owned);
    await tester.tap(find.text(a.name));
    await tester.pumpAndSettle();
    untouched();
    expect(container.read(userProvider)?.id, b.id);
  });

  for (final stale in [false, true]) {
    testWidgets('the selected account must still be valid after local verification, changed=$stale', (tester) async {
      await mount(tester, b);
      saved.accounts.addAll([a.copyWith(authMethod: Authentication.passcode, localPin: '1234'), b]);
      await open(tester, seerr);
      await tester.tap(find.text(a.name));
      await tester.pumpAndSettle();
      expect(find.byType(PinInput), findsOneWidget);
      expect(container.read(userProvider)?.id, b.id);
      if (stale) saved.accounts[0] = saved.accounts[0].copyWith(localPin: '9999');
      for (final digit in ['1', '2', '3', '4']) {
        await tester.tap(find.widgetWithText(FocusButton, digit).hitTestable());
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(container.read(userProvider)?.id, stale ? b.id : a.id);
      expect(router.current.name, stale ? DashboardRoute.name : SeerrDetailsRoute.name);
    });
  }

  testWidgets('a scoped platform launch waits on the default route until signed in', (tester) async {
    await mount(tester, null, launch: '/details?id=same&userId=a&serverId=s1');
    untouched();
    expect(api.checks, 0);
    login(a);
    await tester.pumpAndSettle();
    expect(router.current.name, DetailsRoute.name);
    expect(api.checks, 1);
  });

  testWidgets('a running web app cannot strip the owner from a scoped URL', (tester) async {
    await mount(tester, b);
    Future<void> navigate(String path) async {
      final info = RouteInformation(uri: Uri.parse(path));
      final state = await router.defaultRouteParser().parseRouteInformation(info);
      await router.delegate().setNewRoutePath(state);
    }

    await navigate('/details?id=same&userId=a&serverId=s1');
    await tester.pumpAndSettle();
    untouched();
    expect(api.checks, 0);
    await navigate('/details?id=shared');
    await tester.pumpAndSettle();
    expect(router.current.name, DetailsRoute.name);
  });

  testWidgets('the isolated profile never accepts outside invitations', (tester) async {
    await mount(tester, a);
    JmsTestProfilePolicy.enableRuntimeIsolation();
    addTearDown(JmsTestProfilePolicy.resetRuntimeIsolationForTesting);
    await open(tester, owned);
    untouched();
    expect(api.checks, 0);
  });

  test('a direct route cannot discard scoped identity before sign-in', () {
    expect(payloadToRoute(Uri.parse('jms:///details?id=same&userId=a&serverId=s1')), isNull);
    expect(payloadToRoute(Uri.parse('/seerr/movie/23?userId=a&serverId=s1')), isNull);
    expect(payloadToRoute(Uri.parse('/details?id=same')), isA<DetailsRoute>());
  });
}
