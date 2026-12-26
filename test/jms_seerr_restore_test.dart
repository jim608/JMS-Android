import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/bootstrap/startup_settings.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/settings/arguments_model.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/auth_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/splash_screen.dart';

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

class _PendingMigration implements SharedUtility {
  final started = Completer<void>();
  final finish = Completer<int>();
  int reads = 0;

  @override
  Future<int> migrateJmsSeerrAccounts() {
    started.complete();
    return finish.future;
  }

  @override
  AccountModel? getActiveAccount() {
    reads++;
    return null;
  }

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
  for (final disposeAt in ['preferences', 'migration', 'never', 'migration error']) {
    testWidgets('Startup waits for local settings and respects disposal during $disposeAt', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final migration = _PendingMigration();
      final settings = Completer<void>();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          sharedUtilityProvider.overrideWithValue(migration),
          argumentsStateProvider.overrideWith((ref) => ArgumentsModel()),
        ],
      );
      addTearDown(container.dispose);
      final router = RootStackRouter.build(
        routes: [
          NamedRouteDef(name: SplashRoute.name, path: '/', builder: (_, _) => const SplashScreen()),
          NamedRouteDef(name: LoginRoute.name, path: '/login', builder: (_, _) => const Text('Sign in')),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: StartupSettings(
            ready: settings.future,
            child: MaterialApp.router(routerConfig: router.config()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(migration.started.isCompleted, isFalse);
      expect(migration.reads, 0);
      if (disposeAt == 'preferences') await tester.pumpWidget(const SizedBox());
      settings.complete();
      await tester.pump();
      expect(migration.started.isCompleted, disposeAt != 'preferences');
      expect(migration.reads, 0);
      if (disposeAt == 'migration') await tester.pumpWidget(const SizedBox());
      if (disposeAt == 'migration error') {
        migration.finish.completeError(const FormatException());
      } else {
        migration.finish.complete(0);
      }
      await tester.pumpAndSettle();
      final active = disposeAt == 'never' || disposeAt == 'migration error';
      expect(migration.reads, active ? 1 : 0);
      expect(find.text('Sign in'), active ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (method, change) in [
    for (final method in Authentication.values) (method, ''),
    for (final change in ['logout', 'passcode', 'server', 'account', 'token', 'url', 'new window'])
      (Authentication.autoLogin, change),
  ]) {
    final scenario = change.isEmpty ? '$method' : 'a pending $change';
    testWidgets('Startup with $scenario restores only unlocked sessions and never waits for Seerr', (tester) async {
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
          argumentsStateProvider.overrideWith((ref) => ArgumentsModel(newWindow: change == 'new window')),
        ],
      );
      addTearDown(container.dispose);
      final auth = container.read(authProvider.notifier) as _DelayedLink;
      addTearDown(auth.done.complete);
      final replacement = switch (change) {
        'logout' => null,
        'passcode' => saved.copyWith(authMethod: Authentication.passcode),
        'account' => saved.copyWith(id: 'another-user'),
        'server' => saved.copyWith(credentials: saved.credentials.copyWith(serverId: 'another-server')),
        'token' => saved.copyWith(credentials: saved.credentials.copyWith(token: 'updated')),
        'url' => saved.copyWith(credentials: saved.credentials.copyWith(url: 'https://changed.example.invalid')),
        _ => saved,
      };
      final switching = !identical(replacement, saved);
      var changed = false;
      if (switching) {
        final listener = container.listen(userProvider, (previous, next) {
          if (next == null || changed) return;
          changed = true;
          scheduleMicrotask(() => container.read(userProvider.notifier).loginUser(replacement));
        });
        addTearDown(listener.close);
      }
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
      // With local preferences ready, startup must not wait on a splash timer.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      if (switching) {
        expect(changed, isTrue);
        expect(container.read(userProvider), replacement);
      } else {
        expect(container.read(userProvider)?.sameIdentity(saved), isTrue);
      }
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 501));
      await tester.pumpAndSettle();

      final automatic = method == Authentication.autoLogin && change.isEmpty;
      expect(find.text(automatic ? 'Home' : 'Unlock'), findsOneWidget);
      expect(auth.done.isCompleted, isFalse);
      expect(auth.requests, automatic ? [saved] : isEmpty);
      if (automatic) expect(container.read(userProvider)?.credentials, saved.credentials);
      expect(tester.takeException(), isNull);
    });
  }
}
