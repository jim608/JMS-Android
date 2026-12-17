import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/shared_provider.dart';

/// Device choice only. The saved ambient appearance and video profile are untouched.
final performancePriorityProvider = NotifierProvider<PerformancePriority, bool>(PerformancePriority.new);

class PerformancePriority extends Notifier<bool> {
  static const _key = 'jms.performancePriority';

  @override
  bool build() => ref.watch(sharedPreferencesProvider).get(_key) == true;

  Future<void> setEnabled(bool value) async {
    final preferences = ref.read(sharedPreferencesProvider);
    if (await preferences.setBool(_key, value) && ref.mounted) state = value;
  }
}
