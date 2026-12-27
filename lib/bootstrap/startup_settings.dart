import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';

/// The root reads the UI preferences from the already open store when their
/// providers are first created. Keep the remaining work after the first frame.
final startupAppearanceSeededProvider = Provider<bool>((ref) => false);

List<Override> startupPreferences(SharedPreferences preferences) {
  final saved = SharedHelper(sharedPreferences: preferences);
  return [
    sharedPreferencesProvider.overrideWithValue(preferences),
    startupAppearanceSeededProvider.overrideWithValue(true),
    clientSettingsProvider.overrideWith(
      (ref) => ClientSettingsNotifier(ref)..applyRestoredSettings(saved.clientSettings),
    ),
    homeSettingsProvider.overrideWith((ref) => HomeSettingsNotifier(ref)..initialize(saved.homeSettings)),
  ];
}

/// The root finishes preference restoration after the first frame. A splash
/// route may also run in an already configured window, without this wrapper.
class StartupSettings extends InheritedWidget {
  const StartupSettings({required this.ready, required super.child, super.key});

  final Future<void> ready;

  static Future<void>? of(BuildContext context) => context.getInheritedWidgetOfExactType<StartupSettings>()?.ready;

  @override
  bool updateShouldNotify(StartupSettings oldWidget) => ready != oldWidget.ready;
}
