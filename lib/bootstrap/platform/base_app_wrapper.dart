import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:app_links/app_links.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import 'package:jms/bootstrap/startup_settings.dart';
import 'package:jms/providers/continuity_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/providers/deep_link_provider.dart';
import 'package:jms/background/update_notifications_worker.dart' as update_worker;
import 'package:jms/models/account_model.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/discord_presence_provider.dart';
import 'package:jms/providers/discord_browsing_provider.dart';
import 'package:jms/providers/remote_play_now_provider.dart';
import 'package:jms/services/discord/discord_activity.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/update_notifications_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/routes/auto_router.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/login/lock_screen.dart';
import 'package:jms/services/notification_service.dart';
import 'package:jms/wrappers/players/native_player.dart';

typedef PlatformAppBuilder = Widget Function(
  BuildContext context,
  AutoRouter autoRouter,
);

const _defaultImageCacheBytes = 100 << 20;
const _lowResourceImageCacheBytes = 48 << 20;

abstract class BaseAppWrapper extends ConsumerStatefulWidget {
  const BaseAppWrapper({super.key, required this.builder});

  final PlatformAppBuilder builder;
}

abstract class BaseAppWrapperState<T extends BaseAppWrapper> extends ConsumerState<T> with WidgetsBindingObserver {
  late final AutoRouter autoRouter = AutoRouter(ref: ref);

  DateTime _lastPaused = DateTime.now();
  bool _hidden = false;
  int _discordRouteGeneration = 0;

  StreamSubscription<String?>? _notificationSub;
  StreamSubscription<Uri>? _appLinkSub;
  late final DiscordPresenceSettings _discordPresence;
  bool get enableNotifications => true;

  bool get enableAppLinks => true;

  late final DeepLinkNotifier _deepLinks = ref.read(deepLinkProvider.notifier);
  late final RemotePlayNowNavigator _remoteNavigator = ref.read(remotePlayNowNavigatorProvider);
  final _settingsReady = Completer<void>();
  bool _platformReady = false;

  @override
  void initState() {
    super.initState();
    _discordPresence = ref.read(discordPresenceSettingsProvider);
    autoRouter.addListener(_updateDiscordBrowsing);
    WidgetsBinding.instance.addObserver(this);
    _deepLinks.attach(autoRouter, ref);
    _remoteNavigator.attach(autoRouter.navigatorKey);
    _initializeAppLinks();
    ref.listenManual(
      lowResourceModeProvider,
      (_, lowResourceMode) => PaintingBinding.instance.imageCache.maximumSizeBytes =
          lowResourceMode ? _lowResourceImageCacheBytes : _defaultImageCacheBytes,
      fireImmediately: true,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _updateDiscordBrowsing();
      final seeded = ref.read(startupAppearanceSeededProvider);
      final settings = ref.read(sharedUtilityProvider).loadSettings(appearanceSeeded: seeded);
      _settingsReady.complete(settings.then<void>((_) {}));
      await platformInit();
      if (!mounted) return;
      _platformReady = true;
      await _initializeNotifications();
    });
  }

  void _updateDiscordBrowsing() {
    final generation = ++_discordRouteGeneration;
    // Nested routers notify the root; read their final active path after the
    // navigation completes, outside any route widget's build.
    scheduleMicrotask(() {
      if (!mounted || generation != _discordRouteGeneration) return;
      final segments = autoRouter.currentSegments;
      final route = segments.lastOrNull;
      final scope = discordAccountScope(ref.read(userProvider));
      final blocked = segments.any((segment) => const {
            LoginRoute.name,
            SplashRoute.name,
            LockRoute.name,
          }.contains(segment.name));
      DiscordBrowsingSnapshot? browsing;
      if (route != null && !blocked) {
        browsing = const DiscordBrowsingSnapshot.selecting();
        final args = route.args;
        if (route.name == DetailsRoute.name) {
          final item = args is DetailsRouteArgs ? args.item : null;
          browsing = DiscordBrowsingSnapshot.details(
            title: item?.title ?? '',
            artworkItemId: discordArtworkItemId(item),
          );
        } else if (route.name == SeerrDetailsRoute.name) {
          final poster = args is SeerrDetailsRouteArgs ? args.poster : null;
          browsing = DiscordBrowsingSnapshot.details(
            title: poster?.title ?? '',
            artworkUrl: poster?.images.primary?.path,
          );
        }
      }
      ref
          .read(discordBrowsingProvider.notifier)
          .activate(routeId: route?.id, scope: scope, snapshot: browsing, blocked: blocked);
    });
  }

  Future<void> platformInit() async {}

  Future<void> onAppLinkReceived() async {}

  void _initializeAppLinks() {
    if (!enableAppLinks) return;
    try {
      _appLinkSub = AppLinks().uriLinkStream.listen(
        (uri) {
          if (_platformReady) onAppLinkReceived();
          _deepLinks.handle(uri);
        },
        onError: (Object e) => log('App link error: $e'),
      );
      final launchLink = ref.read(argumentsStateProvider).launchLink;
      if (!kIsWeb && Platform.isLinux && launchLink != null) {
        _deepLinks.handleLink(launchLink);
      }
    } catch (e) {
      log('Failed to initialize app links: $e');
    }
  }

  Future<void> _initializeNotifications() async {
    if (!enableNotifications) return;

    if (ref.read(argumentsStateProvider).skipNotifications) return;

    await NotificationService.init();

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        await Workmanager().initialize(update_worker.callbackDispatcher);
      } catch (e) {
        log('Failed to initialize Workmanager for background tasks: $e');
      }
    }

    _notificationSub = NotificationService.notificationTapStream.listen(_deepLinks.handleLink);

    NotificationService.getInitialNotificationPayload().then(_deepLinks.handleLink);

    try {
      await ref.read(updateNotificationsProvider).registerBackgroundTask();
    } catch (e) {
      log('Failed to register background task for update notifications: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ignoreLifeCycle = ref.read(lockScreenActiveProvider) ||
        ref.read(userProvider) == null ||
        ref.read(videoPlayerProvider).lastState?.playing == true ||
        nativeActivityStarted;

    if (ignoreLifeCycle) {
      _lastPaused = DateTime.now();
      _hidden = false;
      return;
    }

    switch (state) {
      case AppLifecycleState.resumed:
        ref.read(connectivityStatusProvider.notifier).checkConnectivity();
        if (_hidden) {
          _enableTimeOut();
          _hidden = false;
        }
        break;
      case AppLifecycleState.paused:
        _hidden = true;
        _lastPaused = DateTime.now();
        break;
      default:
        break;
    }
  }

  Future<void> _enableTimeOut() async {
    final timeOut = ref.read(clientSettingsProvider).timeOut;
    if (timeOut == null) return;

    final difference = DateTime.now().difference(_lastPaused);
    final lockMethod = ref.read(userProvider.select((value) => value?.authMethod));
    final shouldLock = Authentication.secureOptions.contains(lockMethod);

    if (difference > timeOut && shouldLock) {
      _lastPaused = DateTime.now();
      autoRouter.push(const LockRoute());
    }
  }

  @override
  void dispose() {
    if (!_settingsReady.isCompleted) _settingsReady.complete();
    _discordRouteGeneration++;
    autoRouter.removeListener(_updateDiscordBrowsing);
    _discordPresence.suspend();
    _notificationSub?.cancel();
    _appLinkSub?.cancel();
    _deepLinks.detach(autoRouter);
    _remoteNavigator.detach(autoRouter.navigatorKey);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep recording across account changes without rebuilding the router.
    ref.listen(viewingActivityProvider, (_, _) {});
    // Keep sync listeners active without rebuilding the app on every status update.
    ref.watch(continuityProvider.notifier);
    return StartupSettings(
      ready: _settingsReady.future,
      child: widget.builder(context, autoRouter),
    );
  }
}
