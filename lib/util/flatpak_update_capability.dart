import 'dart:convert';

import 'package:fladder/util/brand.dart';

/// The running ref doesn't establish a remote. In particular, older standalone
/// prerelease bundles also used the stable branch.
enum FlatpakBranch {
  stable('JMS.flatpakref'),
  beta('JMS-beta.flatpakref');

  const FlatpakBranch(this._file);
  final String _file;

  Uri get installer => Uri.https('jim608.github.io', '/JMS-Linux/$_file');
  String get installCommand => 'flatpak install --user $installer';
  String get makeCurrentCommand =>
      'flatpak make-current --user ${Brand.applicationId} $name';

  static FlatpakBranch? fromInfo(String info) {
    String? group;
    String? app;
    String? branch;
    for (final raw in const LineSplitter().convert(info)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('[')) {
        group = line;
        continue;
      }
      final equals = line.indexOf('=');
      if (equals < 1) continue;
      final key = line.substring(0, equals).trim();
      final value = line.substring(equals + 1).trim();
      if (group == '[Application]' && key == 'name') {
        if (app != null) return null;
        app = value;
      }
      if (group == '[Instance]' && key == 'branch') {
        if (branch != null) return null;
        branch = value;
      }
    }
    if (app != Brand.applicationId) return null;
    return switch (branch) {
      'stable' => stable,
      'beta' => beta,
      _ => null,
    };
  }
}

/// Facts supplied by the Flatpak portal, never inferred from
/// the presence of FLATPAK_ID or from the runtime's Flathub repository.
enum FlatpakAppRemoteState { unverified, missing, configured }

enum FlatpakUpdatePortalState { notIntegrated, available }

enum FlatpakUpdateCapabilityCode {
  remoteUnverified,
  remoteMissing,
  portalNotIntegrated,
  portalCheckAvailable,
}

class FlatpakUpdateCapability {
  const FlatpakUpdateCapability({
    this.appRemote = FlatpakAppRemoteState.unverified,
    this.portal = FlatpakUpdatePortalState.notIntegrated,
  });

  final FlatpakAppRemoteState appRemote;
  final FlatpakUpdatePortalState portal;

  /// Capability to ask the portal, not evidence of an update or permission to
  /// install one.
  bool get canRequestPortalCheck =>
      appRemote == FlatpakAppRemoteState.configured &&
      portal == FlatpakUpdatePortalState.available;

  /// A Flatpak must never fall through to the native pacman installer.
  bool get canUseStandaloneInstaller => false;

  FlatpakUpdateCapabilityCode get code => switch (appRemote) {
        FlatpakAppRemoteState.unverified =>
          FlatpakUpdateCapabilityCode.remoteUnverified,
        FlatpakAppRemoteState.missing =>
          FlatpakUpdateCapabilityCode.remoteMissing,
        FlatpakAppRemoteState.configured => canRequestPortalCheck
            ? FlatpakUpdateCapabilityCode.portalCheckAvailable
            : FlatpakUpdateCapabilityCode.portalNotIntegrated,
      };

  static final manualDownloads =
      Uri.parse('https://github.com/jim608/JMS-Linux/releases');
}
