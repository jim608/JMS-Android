import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:jms/providers/linux_impeller_provider.dart';
import 'package:jms/util/brand.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('jms-impeller-');
    addTearDown(() => root.deleteSync(recursive: true));
  });

  test('legacy opt-out can be overridden and never modifies the old application', () {
    final env = {'XDG_CONFIG_HOME': root.path};
    final legacy = File('${root.path}/nl.jknaapen.fladder/disable_impeller')
      ..createSync(recursive: true)
      ..writeAsStringSync('original');
    final disabled = File('${root.path}/${Brand.applicationId}/disable_impeller');
    final settings = LinuxImpellerSettings(env);
    expect(settings.enabled, isFalse);

    settings.setEnabled(true);
    expect(LinuxImpellerSettings(env).enabled, isTrue);
    settings.setEnabled(false);
    expect(disabled.existsSync(), isTrue);
    expect(LinuxImpellerSettings(env).enabled, isFalse);
    settings.setEnabled(true);
    expect(disabled.existsSync(), isFalse);
    expect(LinuxImpellerSettings(env).enabled, isTrue);
    expect(legacy.readAsStringSync(), 'original');
  });

  test('Deck defaults to Skia unless explicitly enabled', () {
    final env = {'HOME': root.path, 'JMS_DECK_COMPATIBILITY': '1'};
    expect(LinuxImpellerSettings(env).enabled, isFalse);
    LinuxImpellerSettings(env).setEnabled(true);
    expect(LinuxImpellerSettings(env).enabled, isTrue);
    expect(LinuxImpellerSettings({...env, 'JMS_DISABLE_IMPELLER': '1'}).enabled, isFalse);
    LinuxImpellerSettings(env).setEnabled(false);
    expect(LinuxImpellerSettings(env).enabled, isFalse);
  });

  test('HOME fallback, new flag and environment override match startup', () {
    final env = {'HOME': root.path, 'XDG_CONFIG_HOME': ''};
    expect(LinuxImpellerSettings(env).enabled, isTrue);
    final flag = File('${root.path}/.config/${Brand.applicationId}/disable_impeller')..createSync(recursive: true);
    expect(LinuxImpellerSettings(env).enabled, isFalse);
    LinuxImpellerSettings(env).setEnabled(true);
    expect(flag.existsSync(), isFalse);
    final oldOverride = {...env, 'FLADDER_DISABLE_IMPELLER': '1'};
    expect(LinuxImpellerSettings(oldOverride).enabled, isFalse);
    expect(LinuxImpellerSettings({...oldOverride, 'JMS_DISABLE_IMPELLER': '0'}).enabled, isTrue);
    expect(LinuxImpellerSettings({...env, 'JMS_DISABLE_IMPELLER': '1'}).enabled, isFalse);
    expect(LinuxImpellerSettings(env).enabled, isTrue);
    expect(Directory('${root.path}/.config/nl.jknaapen.fladder').existsSync(), isFalse);
  });
}
