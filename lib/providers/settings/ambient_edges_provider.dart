import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/shared_provider.dart';

/// Per display. Never sync crop, brightness or edge preferences between devices.
final ambientTopBottomProvider = NotifierProvider<AmbientTopBottom, bool>(
  AmbientTopBottom.new,
);

class AmbientTopBottom extends Notifier<bool> {
  static const key = 'jms.ambientTopBottom';
  static bool read(SharedPreferences prefs) => prefs.get(key) != false;

  @override
  bool build() => read(ref.watch(sharedUtilityProvider).sharedPreferences);

  Future<bool> setEnabled(bool value) async {
    final prefs = ref.read(sharedUtilityProvider).sharedPreferences;
    final saved = await prefs.setBool(key, value);
    if (ref.mounted) state = read(prefs);
    return saved;
  }
}
