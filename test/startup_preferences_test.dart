import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:jms/models/last_seen_notifications_model.dart';
import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/settings/book_viewer_settings_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/settings/photo_view_settings_provider.dart';
import 'package:jms/providers/settings/subtitle_settings_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/update_notifications_provider.dart';
import 'package:jms/util/settings_backup.dart';

class _CountingStore extends InMemorySharedPreferencesStore {
  _CountingStore(Map<String, Object> data)
    : super.withData({for (final entry in data.entries) 'flutter.${entry.key}': entry.value});
  final writes = <String>[];
  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    writes.add(key);
    return super.setValue(valueType, key, value);
  }
}

Future<(_CountingStore, SharedPreferences, ProviderContainer)> _fixture(Map<String, Object> seed) async {
  final original = SharedPreferencesStorePlatform.instance;
  addTearDown(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = original;
  });
  SharedPreferences.setMockInitialValues({});
  final store = _CountingStore(seed);
  SharedPreferencesStorePlatform.instance = store;
  final prefs = await SharedPreferences.getInstance();
  return (store, prefs, ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]));
}

void main() {
  for (final fixture in ['fresh', 'legacy', 'bundle', 'malformed']) {
    testWidgets('loading $fixture settings never writes, preserves unknown keys and keeps later changes', (
      tester,
    ) async {
      final client = ClientSettingsModel.defaultModel().copyWith(posterSize: 0.75);
      final player = VideoPlayerSettingsModel().copyWith(fillScreen: true);
      final seed = switch (fixture) {
        'legacy' => {
          'clientSettings': jsonEncode({...client.toJson(), 'futureSetting': 'keep'}),
          'videoPlayerSettings': jsonEncode(player.toJson()),
          'photoViewSettings': PhotoViewSettingsModel(mute: true).toJson(),
          'bookViewSettings': BookViewerSettingsModel(readDirection: ReadDirection.rightToLeft).toJson(),
        },
        'bundle' => {
          SettingsBundleStore.key: jsonEncode({
            'schemaVersion': 1,
            'client': client.toJson(),
            'player': player.toJson(),
            'futureSetting': 'keep',
          }),
          'clientSettings': '{broken',
        },
        'malformed' => {
          for (final key in [
            'clientSettings',
            'homeSettings',
            'photoViewSettings',
            'videoPlayerSettings',
            'subtitleSettings',
            'bookViewSettings',
          ])
            key: '{bad',
        },
        _ => <String, Object>{},
      };
      final (store, prefs, container) = await _fixture(seed);
      try {
        final shared = container.read(sharedUtilityProvider);
        expect(await shared.loadSettings(), isTrue);
        await tester.pump(const Duration(seconds: 2));
        if (fixture == 'bundle' || fixture == 'legacy') {
          expect(container.read(clientSettingsProvider).posterSize, 0.75);
          expect(container.read(videoPlayerSettingsProvider).fillScreen, isTrue);
        }
        if (fixture == 'legacy') {
          expect(container.read(photoViewSettingsProvider).mute, isTrue);
          expect(container.read(bookViewerSettingsProvider).readDirection, ReadDirection.rightToLeft);
        }
        expect(store.writes, isEmpty);
        expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, seed);
        container.read(clientSettingsProvider.notifier).setPosterSize(1.25);
        container.read(videoPlayerSettingsProvider.notifier).setFillScreen(false);
        container
            .read(bookViewerSettingsProvider.notifier)
            .update((value) => value.copyWith(readDirection: ReadDirection.rightToLeft));
        container.read(photoViewSettingsProvider.notifier).update((value) => value.copyWith(mute: true));
        container.read(subtitleSettingsProvider.notifier).setFontSize(25);
        container.read(homeSettingsProvider.notifier).update((value) => value.copyWith(useClassicBannerStyle: true));
        await tester.pump(const Duration(seconds: 2));
        expect(store.writes, hasLength(6));
        expect(shared.clientSettings.posterSize, 1.25);
        expect(shared.videoPlayerSettings.fillScreen, isFalse);
        expect(shared.photoViewSettings.mute, isTrue);
        expect(shared.subtitleSettings.fontSize, 25);
        expect(shared.homeSettings.useClassicBannerStyle, isTrue);
        expect(shared.bookViewSettings.readDirection, ReadDirection.rightToLeft);
        if (fixture == 'bundle') expect(jsonDecode(prefs.getString(SettingsBundleStore.key)!)['futureSetting'], 'keep');
      } finally {
        container.dispose();
      }
    });
  }

  testWidgets('notification updates still reach the active app and combine a burst', (tester) async {
    final (_, _, container) = await _fixture({});
    try {
      final shared = container.read(sharedUtilityProvider);
      final updates = <DateTime?>[];
      container.listen(notificationsProvider, (_, next) => updates.add(next.updatedAt));
      for (var i = 1; i <= 4; i++) {
        await shared.setLastSeenNotifications(LastSeenNotificationsModel(updatedAt: DateTime.utc(2026, 1, i)));
        await tester.pump(const Duration(milliseconds: 45));
      }
      expect(updates, isEmpty);
      await tester.pump(const Duration(milliseconds: 600));
      expect(updates, [DateTime.utc(2026, 1, 4)]);
    } finally {
      container.dispose();
    }
  });

  testWidgets('disposing the settings owner cancels pending writes and notification listeners', (tester) async {
    final (store, _, container) = await _fixture({});
    final shared = container.read(sharedUtilityProvider);
    container
        .read(bookViewerSettingsProvider.notifier)
        .update((value) => value.copyWith(readDirection: ReadDirection.rightToLeft));
    await shared.setLastSeenNotifications(const LastSeenNotificationsModel());
    await tester.pump();
    container.dispose();
    await shared.setLastSeenNotifications(const LastSeenNotificationsModel());
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(store.writes, ['flutter.lastSeenNotifications', 'flutter.lastSeenNotifications']);
  });
}
