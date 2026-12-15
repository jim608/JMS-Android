import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/settings/arguments_model.dart';
import 'package:fladder/providers/arguments_provider.dart';
import 'package:fladder/providers/auth_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/routes/auto_router.gr.dart';
import 'package:fladder/screens/splash_screen.dart';

import 'fixtures/seerr_test_scope.dart';

class _SavedAccount implements SharedUtility {
  _SavedAccount(this.value);
  final AccountModel value;

  @override
  Future<int> migrateJmsSeerrAccounts() async => 0;
  @override
  AccountModel getActiveAccount() => value;
  @override
  Future<void> updateAccountInfo(AccountModel account) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(invocation.memberName.toString());
}

class _DelayedLink extends AuthNotifier {
  _DelayedLink(super.ref);
  final requests = <AccountModel>[];
  final done = Completer<void>();

  @override
  Future<void> restoreSeerrSession(AccountModel account, {String? username, String? password}) {
    expect([username, password], everyElement(isNull));
    expect(ref.read(userProvider)?.sameIdentity(account), isTrue);
    requests.add(account);
    return done.future;
  }
}

void main() {
  for (final method in Authentication.values) {
    testWidgets('Startup with $method restores only unlocked sessions and never waits for Seerr', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fixture = seerrFixtureAccount();
      final saved = fixture.copyWith(
        authMethod: method,
        credentials: fixture.credentials.copyWith(token: 'synthetic'),
      );
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_DelayedLink.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          sharedUtilityProvider.overrideWithValue(_SavedAccount(saved)),
          argumentsStateProvider.overrideWith((ref) => ArgumentsModel()),
        ],
      );
      addTearDown(container.dispose);
      final auth = container.read(authProvider.notifier) as _DelayedLink;
      addTearDown(auth.done.complete);
      final router = RootStackRouter.build(
        routes: [
          NamedRouteDef(name: SplashRoute.name, path: '/', builder: (_, _) => const SplashScreen()),
          NamedRouteDef(name: DashboardRoute.name, path: '/home', builder: (_, _) => const Text('Home')),
          NamedRouteDef(name: LoginRoute.name, path: '/login', builder: (_, _) => const Text('Unlock')),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router.config()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 501));
      await tester.pumpAndSettle();

      final automatic = method == Authentication.autoLogin;
      expect(find.text(automatic ? 'Home' : 'Unlock'), findsOneWidget);
      expect(auth.done.isCompleted, isFalse);
      expect(auth.requests, automatic ? [saved] : isEmpty);
      if (automatic) expect(container.read(userProvider)?.credentials, saved.credentials);
      expect(tester.takeException(), isNull);
    });
  }
}
