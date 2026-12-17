import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_window_utils/window_manipulator.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:smtc_windows/smtc_windows.dart'
    if (dart.library.html) 'package:jms/stubs/web/smtc_web.dart';
import 'package:window_manager/window_manager.dart';

import 'package:jms/wrappers/multi_window_media_session.dart';
import 'package:jms/bootstrap/platform/base_app_wrapper.dart';
import 'package:jms/logic/application_menu.dart';
import 'package:jms/util/steam_deck_bridge.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/discord_presence_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/src/application_menu.g.dart';
import 'package:jms/util/macos_window_helpers.dart';
import 'package:jms/util/window_helper.dart';
import 'package:jms/util/jms_test_profile_policy.dart';

class DesktopAppWrapper extends BaseAppWrapper {
  const DesktopAppWrapper({super.key, required super.builder});

  @override
  ConsumerState<DesktopAppWrapper> createState() => _DesktopAppWrapperState();
}

class _DesktopAppWrapperState extends BaseAppWrapperState<DesktopAppWrapper>
    with WindowListener {
  @override
  bool get enableAppLinks =>
      !JmsTestProfilePolicy.enabled && !ref.read(argumentsStateProvider).newWindow;

  @override
  bool get enableNotifications => !JmsTestProfilePolicy.enabled;

  @override
  Future<void> onAppLinkReceived() async {
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  Future<void> platformInit() async {
    if (defaultTargetPlatform == TargetPlatform.windows &&
        !JmsTestProfilePolicy.enabled) {
      await SMTCWindows.initialize();
    }
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      await WindowManipulator.initialize(enableWindowDelegate: true);
    }

    ApplicationMenu.setUp(ApplicationMenuImp());

    if (!JmsTestProfilePolicy.enabled) {
      await MultiWindowMediaSession.instance.init(isHub: !ref.read(argumentsStateProvider).newWindow);
    }

    await WindowManager.instance.ensureInitialized();
    windowManager.addListener(this);

    final packageInfo = await PackageInfo.fromPlatform();
    final clientSettings = ref.read(clientSettingsProvider);
    final startupArguments = ref.read(argumentsStateProvider);
    await windowManager.setupJmsWindowChrome(startupArguments, clientSettings, packageInfo);
    await toggleMacTrafficLights(await windowManager.isFullScreen());
    if (!startupArguments.newWindow) await acknowledgeDeckLaunch();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() {
    ref.read(discordPresenceSettingsProvider).suspend();
    ref.read(videoPlayerProvider).stop();
    ref.read(clientSettingsProvider.notifier).closeDirectory();
    super.onWindowClose();
  }

  @override
  void onWindowResize() async {
    final size = await windowManager.getSize();
    ref.read(clientSettingsProvider.notifier).setWindowSize(size);
    super.onWindowResize();
  }

  @override
  void onWindowResized() async {
    final size = await windowManager.getSize();
    ref.read(clientSettingsProvider.notifier).setWindowSize(size);
    super.onWindowResized();
  }

  @override
  void onWindowMove() async {
    final position = await windowManager.getPosition();
    ref.read(clientSettingsProvider.notifier).setWindowPosition(position);
    super.onWindowMove();
  }

  @override
  void onWindowMoved() async {
    final position = await windowManager.getPosition();
    ref.read(clientSettingsProvider.notifier).setWindowPosition(position);
    super.onWindowMoved();
  }

  @override
  void onWindowEnterFullScreen() {
    ref
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(fullScreen: true));
    unawaited(toggleMacTrafficLights(true));
    super.onWindowEnterFullScreen();
  }

  @override
  void onWindowLeaveFullScreen() {
    unawaited(toggleMacTrafficLights(false));
    ref
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(fullScreen: false));
    super.onWindowLeaveFullScreen();
  }
}
