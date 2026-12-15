import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/util/flatpak_update_capability.dart';
import 'package:fladder/util/linux_update_bridge_io.dart';

void main() {
  const header = '[Application]\nname=com.jim608.jms\n';
  for (final branch in FlatpakBranch.values) {
    test('only the running instance identifies ${branch.name}', () {
      final bridge = createLinuxUpdateBridge(
        environment: const {},
        flatpakInfoExists: () => true,
        readFlatpakInfo: () => '${header}runtime=org.gnome.Platform/x86_64/50\n'
            '[Instance]\r\nbranch = ${branch.name}\r\n'
            '[Environment]\nbranch=bogus\n',
      );
      expect(bridge.flatpakBranch, branch);
      expect(bridge.flatpakManaged, isTrue);
      expect(
        bridge.flatpakUpdateCapability!.appRemote,
        FlatpakAppRemoteState.unverified,
      );
      expect(
        bridge.flatpakUpdateCapability!.canUseStandaloneInstaller,
        isFalse,
      );
    });
  }

  test(
    'wrong, incomplete and ambiguous metadata never imply stable or beta',
    () {
      for (final info in [
        '',
        '[Application]\nname=other.app\n[Instance]\nbranch=stable',
        '${header}branch=beta\n[Instance]\n',
        '$header[Instance]\nbranch=beta\nbranch=stable',
        '${header}name=com.jim608.jms\n[Instance]\nbranch=stable',
        '$header[Instance]\nbranch=testing',
        '$header[Instance]\nbranch=beta;echo',
        '[Instance]\nbranch=beta\nname=com.jim608.jms',
      ]) {
        expect(FlatpakBranch.fromInfo(info), isNull);
      }
      final unknown = createLinuxUpdateBridge(
        environment: const {'FLATPAK_ID': 'com.jim608.jms'},
        readFlatpakInfo: () => throw const FileSystemException(),
      );
      expect(unknown.flatpakManaged, isTrue);
      expect(unknown.flatpakBranch, isNull);
      expect(
        unknown.flatpakUpdateCapability!.canUseStandaloneInstaller,
        isFalse,
      );
    },
  );

  test('native Linux does not probe instance data or use Flatpak', () {
    final native = createLinuxUpdateBridge(
      environment: const {},
      flatpakInfoExists: () => false,
      readFlatpakInfo: () => fail('native bridge read sandbox metadata'),
    );
    expect(native, isA<LinuxUpdateBridge>());
    expect(native.flatpakBranch, isNull);
  });

  test('branch installers and commands only use the two public user refs', () {
    expect(
      FlatpakBranch.stable.installer.toString(),
      'https://jim608.github.io/JMS-Linux/JMS.flatpakref',
    );
    expect(
      FlatpakBranch.beta.installer.toString(),
      'https://jim608.github.io/JMS-Linux/JMS-beta.flatpakref',
    );
    for (final target in FlatpakBranch.values) {
      expect(
        target.installCommand,
        'flatpak install --user ${target.installer}',
      );
      expect(
        target.makeCurrentCommand,
        'flatpak make-current --user com.jim608.jms ${target.name}',
      );
    }
  });
}
