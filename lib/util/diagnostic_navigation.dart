import 'package:flutter/widgets.dart';

import 'package:jms/providers/diagnostics_provider.dart';
import 'package:jms/util/diagnostic_event.dart';

/// Never copy a route, path, argument or dialog label into a report.
DiagnosticPage diagnosticPageForRoute(String? name) => switch (name) {
  'DashboardRoute' || 'HomeRoute' => DiagnosticPage.home,
  'LibraryRoute' ||
  'FavouritesRoute' ||
  'SyncedRoute' ||
  'SeerrRoute' ||
  'LiveTvRoute' => DiagnosticPage.library,
  'LibrarySearchRoute' || 'SeerrSearchRoute' => DiagnosticPage.search,
  'DetailsRoute' ||
  'SeerrDetailsRoute' ||
  'PhotoViewerRoute' => DiagnosticPage.details,
  'SettingsRoute' ||
  'SettingsSelectionRoute' ||
  'ClientSettingsRoute' ||
  'ProfileSettingsRoute' ||
  'PlayerSettingsRoute' ||
  'AboutSettingsRoute' ||
  'ControlPanelRoute' => DiagnosticPage.settings,
  'JmsPlayback' => DiagnosticPage.player,
  'LoginRoute' || 'LockRoute' => DiagnosticPage.login,
  _ => DiagnosticPage.other,
};

/// Time the route animation through its last frame. This does not measure
/// network completion. Dialogs and bottom sheets keep the underlying page.
class DiagnosticNavigationObserver extends NavigatorObserver {
  DiagnosticNavigationObserver(this.settings);
  final DiagnosticsSettings settings;
  (int, DiagnosticPage)? _underPlayer;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _change(
      route,
      route,
      DiagnosticAction.navigate,
      initial: previousRoute == null,
    );
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) {
      _change(newRoute, newRoute, DiagnosticAction.navigate);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute && previousRoute != null) {
      _change(previousRoute, route, DiagnosticAction.back);
    }
  }

  void _change(
    Route<dynamic> target,
    Route<dynamic> moving,
    DiagnosticAction action, {
    bool initial = false,
  }) {
    if (target is! PageRoute || !settings.extendedEnabled) return;
    var page = diagnosticPageForRoute(target.settings.name);
    // A root player obscures a nested navigator. On return the root only
    // knows HomeRoute, so restore the classified leaf, never its arguments.
    if (page == DiagnosticPage.player && action == DiagnosticAction.navigate) {
      _underPlayer = (settings.generation, settings.activePage);
    } else if (action == DiagnosticAction.back &&
        moving.settings.name == 'JmsPlayback') {
      final saved = _underPlayer;
      _underPlayer = null;
      if (target.settings.name == 'HomeRoute' &&
          saved != null &&
          saved.$1 == settings.generation) {
        page = saved.$2;
      }
    }
    settings.enterPage(page, action);
    if (initial || moving is! TransitionRoute) return;
    final revision = settings.pageRevision;
    final generation = settings.generation;
    final timer = Stopwatch()..start();
    void finish() {
      if (settings.generation != generation ||
          settings.pageRevision != revision ||
          !settings.extendedEnabled ||
          !target.isCurrent ||
          timer.elapsed.inSeconds >= 60 ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      settings.record(
        DiagnosticEvent.transition(page, action, timer.elapsedMilliseconds),
      );
    }

    // At didPush the animation may still be dismissed until the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final animation = moving.animation;
      if (animation == null || !animation.isAnimating) {
        finish();
        return;
      }
      void onStatus(AnimationStatus status) {
        if (status.isAnimating) return;
        animation.removeStatusListener(onStatus);
        finish();
      }

      animation.addStatusListener(onStatus);
    });
  }
}
