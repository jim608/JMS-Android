import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/bootstrap/app_bootstrap.dart';
import 'package:jms/models/settings/arguments_model.dart';
import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/models/settings/key_combinations.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/update_notifications_provider.dart';
import 'package:jms/src/directory_bookmark.g.dart';
import 'package:jms/util/custom_color_themes.dart';
import 'package:jms/util/debouncer.dart';

final clientSettingsProvider = StateNotifierProvider<ClientSettingsNotifier, ClientSettingsModel>((ref) {
  return ClientSettingsNotifier(ref);
});

class ClientSettingsNotifier extends StateNotifier<ClientSettingsModel> {
  ClientSettingsNotifier(this.ref) : super(ClientSettingsModel.defaultModel());

  final Ref ref;

  final Debouncer _debouncer = Debouncer(const Duration(seconds: 1));

  @override
  void dispose() {
    _debouncer.cancel();
    super.dispose();
  }

  Future<bool> flushForRestore() {
    _debouncer.cancel();
    return ref.read(sharedUtilityProvider).saveClientSettings(state);
  }

  void applyRestoredSettings(ClientSettingsModel value) => super.state = value;

  @override
  set state(ClientSettingsModel value) {
    super.state = value;
    _debouncer.run(() => ref.read(sharedUtilityProvider).clientSettings = state);
  }

  Future<void> initialize(ClientSettingsModel value) async {
    _debouncer.cancel();
    final initial = state;
    // Bootstrap has resolved the device and the effective saved preference.
    // Native TV mode is an input constraint, not a user edit to persist.
    ClientSettingsModel newState = ref.read(argumentsStateProvider).leanBackMode && !value.forceLeanBackMode
        ? value.copyWith(forceLeanBackMode: true)
        : value;
    try {
      if (!kIsWeb && Platform.isMacOS) {
        final bookmarkPath = await DirectoryBookmark().resolveDirectory(syncPathKey);
        newState = newState.copyWith(syncPath: bookmarkPath);
      }
    } catch (e) {
      log("Error fetching bookmarks (macOS)");
    }
    if (mounted && identical(state, initial)) applyRestoredSettings(newState);
  }

  void setWindowPosition(Offset windowPosition) =>
      state = state.copyWith(position: Vector2.fromPosition(windowPosition));

  void setWindowSize(Size windowSize) => state = state.copyWith(size: Vector2.fromSize(windowSize));

  void setThemeMode(ThemeMode? themeMode) {
    if (themeMode == null) return;
    state = state.copyWith(themeMode: themeMode);
  }

  void setThemeColor(ColorThemes? themeColor) => state = state.copyWith(themeColor: themeColor);

  void setAmoledBlack(bool? value) => state = state.copyWith(amoledBlack: value ?? false);

  void setDerivedColorsFromItem(bool? value) => state = state.copyWith(deriveColorsFromItem: value ?? false);

  void setDynamicPosterColors(bool? value) => state = state.copyWith(dynamicPosterColors: value ?? false);

  void useSystemIME(bool? value) => state = state.copyWith(useSystemIME: value ?? false);

  void setBlurPlaceholders(bool value) => state = state.copyWith(blurPlaceHolders: value);

  void setTimeOut(Duration? duration) => state = state.copyWith(timeOut: duration);

  void setUpdateNotificationsInterval(Duration duration) {
    state = state.copyWith(updateNotificationsInterval: duration);
    ref.read(updateNotificationsProvider).registerBackgroundTask();
  }

  void setBlurEpisodes(bool value) => state = state.copyWith(blurUpcomingEpisodes: value);

  void setMediaKeys(bool value) => state = state.copyWith(enableMediaKeys: value);

  void setPosterSize(double value) => state = state.copyWith(posterSize: value.clamp(0.5, 1.5));

  void addPosterSize(double value) => state = state.copyWith(posterSize: (state.posterSize + value).clamp(0.5, 1.5));

  Future<ClientSettingsModel> setSyncPath(String? path) async {
    String? newPath = path;

    if (path != null) {
      if (!kIsWeb && Platform.isMacOS) {
        final directoryBookmarks = DirectoryBookmark();
        await closeDirectory();
        await directoryBookmarks.saveDirectory(syncPathKey, path);
        newPath = await directoryBookmarks.resolveDirectory(syncPathKey);
      }
    }

    return state = state.copyWith(syncPath: newPath);
  }

  void update(Function(ClientSettingsModel current) value) => state = value(state);

  void setSchemeVariant(DynamicSchemeVariant? type) =>
      state = state.copyWith(schemeVariant: type ?? state.schemeVariant);

  void setRequireWifi(bool value) => state = state.copyWith(requireWifi: value);

  void setShortcuts(MapEntry<GlobalHotKeys, KeyCombination> newEntry) =>
      state = state.copyWith(shortcuts: state.shortcuts.setOrRemove(newEntry, state.defaultShortCuts));

  Future<void> closeDirectory() => DirectoryBookmark().closeDirectory(syncPathKey);

  void setExpandedTVLayout(bool value) => state = state.copyWith(useTVExpandedLayout: value);

  void setHandheldModePreference(HandheldModePreference value) => state = state.copyWith(handheldModePreference: value);

  void setBlurEffects(bool value) => state = state.copyWith(enableBlurEffects: value);

  void toggleSideBar() => state = state.copyWith(expandSideBar: !state.expandSideBar);

  Future<void> setForceLeanBackMode(bool value) async {
    final leanBackIsAvailable = await resolveLeanBackEnabled();
    final newLeanBackMode = leanBackIsAvailable ? true : value;
    state = state.copyWith(forceLeanBackMode: newLeanBackMode);
    leanBackMode = newLeanBackMode;
    ref.read(argumentsStateProvider.notifier).update((state) => state.copyWith(
          leanBackMode: newLeanBackMode,
          htpcMode: newLeanBackMode,
        ));
  }
}
