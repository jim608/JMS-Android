import 'dart:io';

import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/util/brand.dart';

final linuxImpellerProvider = StateNotifierProvider<LinuxImpellerNotifier, bool>((ref) => LinuxImpellerNotifier());

class LinuxImpellerNotifier extends StateNotifier<bool> {
  LinuxImpellerNotifier({Map<String, String>? environment})
    : this._(LinuxImpellerSettings(environment ?? Platform.environment));

  LinuxImpellerNotifier._(this._settings) : super(_settings.enabled);

  final LinuxImpellerSettings _settings;

  Future<void> setEnabled(bool enabled) async {
    _settings.setEnabled(enabled);
    state = _settings.enabled;
  }
}

/// Keep in sync with the flag lookup before engine startup in linux/my_application.cc.
class LinuxImpellerSettings {
  LinuxImpellerSettings(Map<String, String> environment)
    : _base = _configHome(environment),
      _deckCompatibility = environment['JMS_DECK_COMPATIBILITY'] == '1',
      _forcedOff = (environment['JMS_DISABLE_IMPELLER'] ?? environment['FLADDER_DISABLE_IMPELLER']) == '1';

  final String _base;
  final bool _forcedOff;
  final bool _deckCompatibility;

  static String _configHome(Map<String, String> environment) {
    final xdg = environment['XDG_CONFIG_HOME'];
    if (xdg != null && xdg.isNotEmpty) return xdg;
    final home = environment['HOME'];
    if (home == null || home.isEmpty) throw StateError('Missing Linux config directory');
    return '$home/.config';
  }

  File get _disabled => File('$_base/${Brand.applicationId}/disable_impeller');
  File get _enabled => File('$_base/${Brand.applicationId}/enable_impeller');
  File get _legacy => File('$_base/$_legacyId/disable_impeller');
  static const _legacyId = 'nl.jknaapen.fladder';

  bool get enabled => !_forcedOff && !_disabled.existsSync() && (_enabled.existsSync() || (!_deckCompatibility && !_legacy.existsSync()));

  void setEnabled(bool enabled) {
    // A positive override keeps a legacy opt-out from coming back on restart.
    // Change only JMS files, even when both applications share XDG_CONFIG_HOME.
    final desired = enabled ? _enabled : _disabled;
    final obsolete = enabled ? _disabled : _enabled;
    desired.createSync(recursive: true);
    if (obsolete.existsSync()) obsolete.deleteSync();
  }
}
