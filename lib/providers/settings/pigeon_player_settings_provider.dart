import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/services/playback/native_settings_sync.dart';
import 'package:jms/src/player_settings_helper.g.dart' as pigeon;

/// Decode only known native choices. An unknown entry in an older backup must
/// never override the user's opening preference.
Map<pigeon.SegmentType, pigeon.SegmentSkip> nativeSegmentSkipSettings(
  Map<MediaSegmentType, SegmentSkip> saved,
) => {
  for (final type in pigeon.SegmentType.values)
    type: switch (saved[MediaSegmentType.values.byName(type.name)] ??
        SegmentSkip.askToSkip) {
      SegmentSkip.none => pigeon.SegmentSkip.none,
      SegmentSkip.askToSkip => pigeon.SegmentSkip.ask,
      SegmentSkip.skipOnce => pigeon.SegmentSkip.skipOnce,
      SegmentSkip.skip => pigeon.SegmentSkip.skip,
    },
};

final pigeonPlayerSettingsSyncProvider = Provider<void>((ref) {
  if (kIsWeb || !Platform.isAndroid) return;
  final sync = NativeSettingsSync<pigeon.PlayerSettings>(
    pigeon.PlayerSettingsPigeon().sendPlayerSettings,
  );
  ref.onDispose(sync.dispose);

  void sendSettings() {
    final userData = ref.read(userProvider);
    final color = ref.read(
      clientSettingsProvider.select(
        (value) => value.themeColor?.color.toARGB32(),
      ),
    );

    final value = ref.read(videoPlayerSettingsProvider);

    sync.submit(
      pigeon.PlayerSettings(
        enableTunneling: value.enableTunneling,
        lowResourceMode: ref.read(lowResourceModeProvider),
        screensaver: switch (value.screensaver) {
          Screensaver.disabled => pigeon.Screensaver.disabled,
          Screensaver.dvd => pigeon.Screensaver.dvd,
          Screensaver.logo => pigeon.Screensaver.logo,
          Screensaver.time => pigeon.Screensaver.time,
          Screensaver.black => pigeon.Screensaver.black,
        },
        skipTypes: nativeSegmentSkipSettings(value.segmentSkipSettings),
        themeColor: color,
        autoNextType: switch (value.nextVideoType) {
          AutoNextType.off => pigeon.AutoNextType.off,
          AutoNextType.static => pigeon.AutoNextType.static,
          AutoNextType.smart => pigeon.AutoNextType.smart,
        },
        skipBackward:
            (userData?.userSettings?.skipBackDuration ??
                    const Duration(seconds: 15))
                .inMilliseconds,
        skipForward:
            (userData?.userSettings?.skipForwardDuration ??
                    const Duration(seconds: 30))
                .inMilliseconds,
        fillScreen: value.fillScreen,
        videoFit: switch (value.videoFit) {
          BoxFit.fill => pigeon.VideoPlayerFit.fill,
          BoxFit.contain => pigeon.VideoPlayerFit.contain,
          BoxFit.cover => pigeon.VideoPlayerFit.cover,
          BoxFit.fitWidth => pigeon.VideoPlayerFit.fitWidth,
          BoxFit.fitHeight => pigeon.VideoPlayerFit.fitHeight,
          BoxFit.none => pigeon.VideoPlayerFit.none,
          BoxFit.scaleDown => pigeon.VideoPlayerFit.scaleDown,
        },
        acceptedOrientations:
            (value.allowedOrientations?.toList() ?? DeviceOrientation.values)
                .map(
                  (e) => switch (e) {
                    DeviceOrientation.portraitUp =>
                      pigeon.PlayerOrientations.portraitUp,
                    DeviceOrientation.portraitDown =>
                      pigeon.PlayerOrientations.portraitDown,
                    DeviceOrientation.landscapeLeft =>
                      pigeon.PlayerOrientations.landScapeLeft,
                    DeviceOrientation.landscapeRight =>
                      pigeon.PlayerOrientations.landScapeRight,
                  },
                )
                .toList(),
        refreshRateSwitching: value.refreshRateSwitching,
      ),
    );
  }

  ref.listen(
    userProvider.select(
      (user) => (
        user?.userSettings?.skipBackDuration,
        user?.userSettings?.skipForwardDuration,
      ),
    ),
    (_, _) => sendSettings(),
  );
  ref.listen(
    clientSettingsProvider.select(
      (value) => value.themeColor?.color.toARGB32(),
    ),
    (_, _) => sendSettings(),
  );
  ref.listen(videoPlayerSettingsProvider, (_, _) => sendSettings());
  ref.listen(lowResourceModeProvider, (_, _) => sendSettings());

  sendSettings();
});
