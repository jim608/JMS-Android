import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/providers/auth_provider.dart';
import 'package:jms/providers/dashboard_provider.dart';
import 'package:jms/providers/views_provider.dart';
import 'package:jms/providers/favourites_provider.dart';
import 'package:jms/providers/library_screen_provider.dart';
import 'package:jms/providers/music_dashboard_provider.dart';
import 'package:jms/providers/seerr_dashboard_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('preparing login does not instantiate data views or open a reverse dependency into authentication', () async {
    final scope = ProviderContainer.test();
    final auth = scope.read(authProvider.notifier);
    await auth.switchUser();
    await auth.switchUser();
    expect(scope.read(dashboardProvider.exists), isFalse);
    expect(scope.read(viewsProvider.exists), isFalse);
    expect(scope.read(libraryScreenProvider.exists), isFalse);
    expect(scope.read(favouritesProvider.exists), isFalse);
    expect(scope.read(musicDashboardProvider.exists), isFalse);
    expect(scope.read(seerrDashboardProvider.exists), isFalse);
  });

  test('already initialized panes clear synchronously without clearing a second app scope', () async {
    final scope = ProviderContainer.test(), other = ProviderContainer.test();
    final initial = scope.read(dashboardProvider);
    final views = scope.read(viewsProvider);
    final library = scope.read(libraryScreenProvider);
    final favourites = scope.read(favouritesProvider);
    final independent = other.read(dashboardProvider);
    scope.read(authProvider.notifier).clearAllProviders();
    expect(scope.read(dashboardProvider), isNot(same(initial)));
    expect(scope.read(viewsProvider), isNot(same(views)));
    expect(scope.read(libraryScreenProvider), isNot(same(library)));
    expect(scope.read(favouritesProvider), isNot(same(favourites)));
    expect(other.read(dashboardProvider), same(independent));
    await scope.read(authProvider.notifier).switchUser();
    expect(scope.read(viewsProvider).views, isEmpty);
  });
}
