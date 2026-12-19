import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:jms/providers/discord_presence_provider.dart';
import 'package:jms/util/steam_deck_bridge.dart';
import 'package:jms/util/steam_deck_update.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/connectivity_provider.dart' as net;
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:jms/services/flatpak_update_portal.dart';
import 'package:jms/util/flatpak_update_controller.dart';
import 'package:jms/util/update_checker.dart';
import 'package:jms/util/update_controller.dart';
import 'package:jms/util/update_source.dart';
import 'package:jms/util/windows_update_bridge.dart';
import 'package:jms/util/linux_update_bridge.dart';
import 'package:jms/util/jms_test_profile_policy.dart';
import 'package:jms/util/jms_edition.dart';

final updateBridgeProvider = Provider<UpdateBridge>((ref) {
  final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  final linux = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
  return JmsTestProfilePolicy.enabled
      ? TestProfileUpdateBridge()
      : windows
      ? createWindowsUpdateBridge()
      : linux
      ? createLinuxUpdateBridge()
      : AndroidUpdateBridge();
});

final updateProvider = ChangeNotifierProvider<UpdateController>((ref) {
  final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  final linux = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
  final portable = linux && portableDeckLaunch;
  final bridge = ref.watch(updateBridgeProvider);
  final controller = UpdateController(
    checker: UpdateChecker(
      source: UpdateSource.forPlatform(defaultTargetPlatform.name),
    ),
    bridge: bridge,
    earlyEdition: jmsEarlyEdition && !portable && !bridge.flatpakManaged,
    supported:
        !kIsWeb &&
        !portable &&
        (windows || linux || defaultTargetPlatform == TargetPlatform.android),
  );
  if (JmsTestProfilePolicy.enabled) return controller;
  if (controller.earlyEdition) {
    ref.listen(mediaPlaybackProvider.select((value) => value.state), (_, next) {
      controller.setPlayback(next != VideoPlayerState.disposed);
    }, fireImmediately: true);
    return controller;
  }
  if (portable) {
    ref.watch(deckUpdateProvider.select((value) => value != null));
    return controller;
  }
  if (controller.bridge.flatpakManaged) {
    var disposed = false;
    ref.onDispose(() => disposed = true);
    final flatpak = ref.read(flatpakUpdateProvider);
    // Use the existing saved app preference. No monitor is opened while it is
    // disabled, and the optional startup check never blocks the first frame.
    scheduleMicrotask(() {
      if (!disposed) {
        unawaited(
          flatpak.setAutomatic(
            ref.read(clientSettingsProvider).checkForUpdates,
          ),
        );
      }
    });
    ref.listen(
      clientSettingsProvider.select((value) => value.checkForUpdates),
      (_, enabled) => unawaited(flatpak.setAutomatic(enabled)),
    );
    return controller;
  }
  controller.automatic = ref.read(clientSettingsProvider).checkForUpdates;
  controller.playback =
      ref.read(mediaPlaybackProvider).state != VideoPlayerState.disposed;
  ref.listen(mediaPlaybackProvider.select((value) => value.state), (
    previous,
    next,
  ) {
    controller.setPlayback(next != VideoPlayerState.disposed);
  });
  if (controller.supported) {
    ref.listen(
      autoDownloadAllowedProvider,
      (_, allowed) => controller.setAutoDownloadAllowed(allowed),
      fireImmediately: true,
    );
  }
  // Initialization and the optional startup query never block the first frame.
  unawaited(
    controller.initialize().then((_) async {
      if (controller.ready) await controller.check(manual: false);
    }),
  );
  return controller;
});

final hasNewUpdateProvider = Provider<bool>((ref) {
  if (kIsWeb) return false;
  final deck = ref.watch(deckUpdateProvider);
  if (deck != null) {
    return deck.phase == DeckUpdatePhase.available ||
        deck.phase == DeckUpdatePhase.pending;
  }
  final updates = ref.watch(updateProvider);
  return updates.bridge.flatpakManaged
      ? ref.watch(flatpakUpdateProvider).canRequestUpdate
      : updates.hasNewUpdate;
});

/// Construction is passive. A saved automatic-check preference or an explicit
/// user check opens only the app's standard portal monitor.
final flatpakUpdateProvider = ChangeNotifierProvider<FlatpakUpdateController>((
  ref,
) {
  final controller = FlatpakUpdateController(
    portalFactory: createFlatpakUpdatePortal,
  );
  void refreshActivity() {
    final room = ref.read(syncPlayProvider);
    controller.setActivity(
      playback:
          ref.read(mediaPlaybackProvider).state != VideoPlayerState.disposed,
      syncPlay: _inRoom(room),
    );
  }

  refreshActivity();
  ref.listen(
    mediaPlaybackProvider.select((value) => value.state),
    (_, _) => refreshActivity(),
  );
  ref.listen(syncPlayProvider, (_, _) => refreshActivity());
  return controller;
});

/// Local opt-in. Never inferred from the existing "check for updates" switch.
final autoDownloadUpdatesProvider = NotifierProvider<AutoDownloadUpdates, bool>(
  AutoDownloadUpdates.new,
);

class AutoDownloadUpdates extends Notifier<bool> {
  static const key = 'jms.update.autoDownload';
  int _revision = 0;

  @override
  bool build() {
    final revision = ++_revision;
    if (!kIsWeb && !JmsTestProfilePolicy.enabled) {
      unawaited(_restore(revision));
    }
    return false;
  }

  Future<void> _restore(int revision) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ref.mounted && revision == _revision) {
        state = prefs.getBool(key) == true;
      }
    } catch (_) {
      // Keep downloads opt-in on platforms where preferences are unavailable.
    }
  }

  Future<void> setEnabled(bool enabled) async {
    if (kIsWeb || JmsTestProfilePolicy.enabled) return;
    final revision = ++_revision;
    if (!enabled) state = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || revision != _revision) return;
      final saved = await prefs.setBool(key, enabled);
      if (ref.mounted && revision == _revision) state = saved && enabled;
    } catch (_) {
      if (ref.mounted && revision == _revision) state = false;
    }
  }
}

bool _inRoom(SyncPlayViewState room) =>
    room.busy ||
    room.preparingPlayback ||
    !const {
      SyncPlayStatus.idle,
      SyncPlayStatus.disposed,
    }.contains(room.room.status);

// Subscribe to existing connectivity and room monitors only after opt-in.
final autoDownloadAllowedProvider = Provider<bool>((ref) {
  if (kIsWeb ||
      JmsTestProfilePolicy.enabled ||
      !ref.watch(autoDownloadUpdatesProvider)) {
    return false;
  }
  final network = ref.watch(net.connectivityStatusProvider);
  if (network != net.ConnectionState.wifi &&
      network != net.ConnectionState.ethernet) {
    return false;
  }
  return !ref.watch(syncPlayProvider.select(_inRoom));
});

final deckBridgeProvider = Provider<DeckUpdateBridge?>((ref) {
  if (kIsWeb ||
      JmsTestProfilePolicy.enabled ||
      defaultTargetPlatform != TargetPlatform.linux) {
    return null;
  }
  return createDeckUpdateBridge();
});

final deckUpdateProvider = ChangeNotifierProvider<DeckUpdateController?>((ref) {
  final bridge = ref.watch(deckBridgeProvider);
  if (bridge == null) return null;
  final controller = DeckUpdateController(bridge: bridge);
  bool automatic() => ref.read(clientSettingsProvider).checkForUpdates;
  var active =
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  var checkRequested = automatic() && !bridge.rolledBack;
  var scheduled = false;

  void reconcile() {
    if (scheduled) return;
    scheduled = true;
    scheduleMicrotask(() {
      scheduled = false;
      if (!ref.mounted) return;
      final allowed =
          active &&
          automatic() &&
          ref.read(autoDownloadAllowedProvider) &&
          !controller.blocked &&
          !controller.rolledBack;
      if (!allowed) controller.cancelPrefetch();
      if (!active || !automatic() || controller.blocked || controller.busy) {
        return;
      }
      if (checkRequested) {
        checkRequested = false;
        unawaited(controller.check());
      } else if (allowed &&
          controller.phase == DeckUpdatePhase.available &&
          !controller.cached) {
        unawaited(controller.prefetch());
      }
    });
  }

  void activity() {
    controller.setActivity(
      playback:
          !active ||
          ref.read(mediaPlaybackProvider).state != VideoPlayerState.disposed,
      syncPlay: _inRoom(ref.read(syncPlayProvider)),
    );
    reconcile();
  }

  final lifecycle = AppLifecycleListener(
    onStateChange: (next) {
      active = next == AppLifecycleState.resumed;
      activity();
    },
  );
  ref.onDispose(lifecycle.dispose);
  controller.addListener(reconcile);
  ref.listen(
    mediaPlaybackProvider.select((value) => value.state),
    (_, _) => activity(),
  );
  ref.listen(syncPlayProvider.select(_inRoom), (_, _) => activity());
  ref.listen(autoDownloadAllowedProvider, (_, _) => reconcile());
  ref.listen(clientSettingsProvider.select((value) => value.checkForUpdates), (
    _,
    enabled,
  ) {
    checkRequested = enabled;
    reconcile();
  });
  activity();
  return controller;
});

final deckRestartProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    final controller = ref.read(deckUpdateProvider);
    if (controller == null ||
        controller.blocked ||
        controller.phase != DeckUpdatePhase.pending) {
      return;
    }
    ref.read(discordPresenceSettingsProvider).suspend();
    try {
      await ref.read(clientSettingsProvider.notifier).closeDirectory();
    } catch (_) {
      // Keep the pending update intact. A normal exit will apply it on launch.
      return;
    }
    if (ref.mounted && !controller.blocked) await restartDeck();
  };
});
