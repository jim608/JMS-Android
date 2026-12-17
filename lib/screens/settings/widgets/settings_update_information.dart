import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:jms/providers/update_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/screens/settings/widgets/auto_download_updates_tile.dart';
import 'package:jms/screens/settings/widgets/flatpak_branch_settings.dart';
import 'package:jms/screens/settings/widgets/steam_deck_update_information.dart';
import 'package:jms/util/steam_deck_bridge.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/update_checker.dart';
import 'package:jms/util/flatpak_update_capability.dart';
import 'package:jms/util/flatpak_update_controller.dart';
import 'package:jms/services/flatpak_update_portal.dart';

class SettingsUpdateInformation extends ConsumerWidget {
  const SettingsUpdateInformation({super.key, this.openExternalLink});

  @visibleForTesting
  final Future<bool> Function(Uri)? openExternalLink;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (kIsWeb) return const SizedBox.shrink();
    final deck = ref.watch(deckUpdateProvider);
    if (deck != null || portableDeckLaunch) {
      return SteamDeckUpdateInformation(controller: deck);
    }
    final updates = ref.watch(updateProvider);
    final labels = context.localized;
    if (updates.bridge.flatpakManaged) {
      final flatpak = ref.watch(flatpakUpdateProvider);
      final capability = flatpak.capability;
      final automatic = ref.watch(
          clientSettingsProvider.select((value) => value.checkForUpdates));
      String? status() => switch (flatpak.phase) {
            FlatpakUpdatePhase.idle => null,
            FlatpakUpdatePhase.checking => labels.jmsUpdateState('checking'),
            FlatpakUpdatePhase.monitoring => labels.jmsFlatpakWaiting,
            FlatpakUpdatePhase.manual => labels.jmsFlatpakNoSource,
            FlatpakUpdatePhase.available => labels.jmsUpdateState('available'),
            FlatpakUpdatePhase.current => labels.jmsFlatpakSourceCurrent,
            FlatpakUpdatePhase.updating => labels.jmsFlatpakInstalling,
            FlatpakUpdatePhase.noUpdate => labels.jmsFlatpakEmpty,
            FlatpakUpdatePhase.restartRequired => flatpak.restartDeferred
                ? labels.jmsFlatpakReopenLater
                : labels.jmsFlatpakReopen,
            FlatpakUpdatePhase.outcomeUnknown => labels.jmsFlatpakOutcomeUnknown,
            FlatpakUpdatePhase.unsupported => labels.jmsFlatpakUnsupported,
            FlatpakUpdatePhase.failed => flatpak.failure ==
                    FlatpakPortalFailureCode.permissionChange
                ? labels.jmsFlatpakPermissions
                : labels.somethingWentWrong,
          };

      Future<void> confirmUpdate() async {
        final target = flatpak.candidate?.remoteCommit;
        if (!flatpak.canRequestUpdate || target == null) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(labels.jmsUpdateInstall),
            content: Text(labels.jmsFlatpakConfirmInstall),
            actions: [
              TextButton(
                key: const ValueKey('flatpak-update-cancel-confirmation'),
                autofocus: true,
                style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    visualDensity: VisualDensity.standard),
                onPressed: () => Navigator.pop(context, false),
                child: Text(labels.cancel),
              ),
              TextButton(
                key: const ValueKey('flatpak-update-accept-confirmation'),
                style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    visualDensity: VisualDensity.standard),
                onPressed: () => Navigator.pop(context, true),
                child: Text(labels.jmsUpdateInstall),
              ),
            ],
          ),
        );
        if (confirmed != true || !context.mounted) return;
        await flatpak.requestUpdate(
            userConfirmed: true, expectedRemoteCommit: target);
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(),
          ListTile(
            key: ValueKey('flatpak-update-${capability.code.name}'),
            leading: const Icon(Icons.system_update),
            title: Text(labels.jmsFlatpakUpdateTitle),
          ),
          SwitchListTile(
            key: const ValueKey('flatpak-auto-check'),
            title: Text(labels.autoCheckForUpdates),
            value: automatic,
            onChanged: (enabled) => ref
                .read(clientSettingsProvider.notifier)
                .update(
                    (settings) => settings.copyWith(checkForUpdates: enabled)),
          ),
          if (!capability.canRequestPortalCheck &&
              flatpak.phase != FlatpakUpdatePhase.checking &&
              !flatpak.waitingForSnapshot)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                  labels.jmsFlatpakSourceHelp,
                  key: const ValueKey('flatpak-update-instructions')),
            ),
          if (status() case final message?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(message,
                  key: ValueKey('flatpak-phase-${flatpak.phase.name}')),
            ),
          if (flatpak.phase == FlatpakUpdatePhase.monitoring)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                labels.jmsFlatpakMonitoring,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (flatpak.phase == FlatpakUpdatePhase.updating)
            Padding(
              padding: const EdgeInsets.all(12),
              child: LinearProgressIndicator(
                  value: flatpak.progress == null
                      ? null
                      : flatpak.progress! / 100),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Wrap(
                spacing: 12,
                children: [
                  TextButton.icon(
                    key: const ValueKey('flatpak-check-update'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      visualDensity: VisualDensity.standard,
                    ),
                    onPressed: flatpak.canCheck ? flatpak.check : null,
                    icon: const Icon(Icons.refresh),
                    label: Text(labels.jmsUpdateCheck),
                  ),
                  if (flatpak.canRequestUpdate)
                    TextButton.icon(
                      key: const ValueKey('flatpak-confirm-update'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        visualDensity: VisualDensity.standard,
                      ),
                      onPressed: confirmUpdate,
                      icon: const Icon(Icons.system_update),
                      label: Text(labels.jmsUpdateInstall),
                    ),
                ],
              ),
            ),
          ),
          FlatpakBranchSettings(
            branch: updates.bridge.flatpakBranch,
            controller: flatpak,
            openExternalLink: openExternalLink,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('flatpak-open-releases'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  visualDensity: VisualDensity.standard,
                ),
                onPressed: () async {
                  try {
                    final opened = await (openExternalLink?.call(
                          FlatpakUpdateCapability.manualDownloads,
                        ) ??
                        launchUrl(
                          FlatpakUpdateCapability.manualDownloads,
                          mode: LaunchMode.externalApplication,
                        ));
                    if (opened || !context.mounted) return;
                  } catch (_) {
                    if (!context.mounted) return;
                  }
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(labels.somethingWentWrong)),
                    );
                  }
                },
                icon: const Icon(Icons.open_in_new),
                label: Text(labels.jmsFlatpakViewPrereleases),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(labels.jmsFlatpakManualInstallHint,
                style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      );
    }
    final release = updates.latestRelease;
    final configured = updates.checker.source.configured;
    final canAct = updates.ready && !updates.busy && !updates.blocked;
    final canCheck = updates.supported && !updates.busy && !updates.blocked;
    final hasRelease = release != null && !updates.deferred;
    final installReady = updates.hasVerifiedDownload;
    final needsPermission = updates.status == UpdateStatus.permissionRequired;
    final manualPackage = updates.failure == 'packageChannel';

    Future<void> install() async {
      if (release!.manifest.windows) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(labels.jmsDesktopUpdateInstallTitle),
            content: Text(labels.jmsDesktopUpdateInstallHint),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(labels.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(labels.jmsUpdateInstall),
              ),
            ],
          ),
        );
        if (confirmed != true || !context.mounted) return;
      }
      await updates.install(
          openPermission: needsPermission, expectedRelease: release);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        ListTile(
          leading: Icon(updates.bridge.isDesktop
              ? Icons.desktop_windows
              : Icons.system_update),
          title: Text(updates.platform == 'linux-x64'
              ? labels.jmsLinuxUpdateTitle
              : updates.bridge.isDesktop
                  ? labels.jmsDesktopUpdateTitle
                  : labels.jmsUpdateTitle),
          subtitle: Text(configured
              ? updates.checker.source.identity
              : labels.jmsUpdateState('unconfigured')),
        ),
        SwitchListTile(
          title: Text(labels.autoCheckForUpdates),
          subtitle: Text(labels.jmsUpdateAutoHint),
          value: updates.automatic,
          onChanged: updates.settingsReady ? updates.setAutomatic : null,
        ),
        if (updates.ready)
          AutoDownloadUpdatesTile(automatic: updates.automatic),
        SwitchListTile(
          title: Text(labels.jmsUpdatePrerelease),
          value: updates.prerelease,
          onChanged: updates.settingsReady && !updates.busy
              ? updates.setPrerelease
              : null,
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(labels.jmsUpdateState(updates.status.name)),
              if (updates.checkWarning != null) ...[
                Text(labels.jmsUpdateState(updates.checkWarning!.name)),
                Text(labels.jmsUpdateVerifiedLocalAvailable),
              ],
              if (updates.failure != null)
                Text(manualPackage
                    ? labels.jmsLinuxPackageChannelHint
                    : labels.jmsUpdateFailure(updates.failure!)),
              if (updates.blocked)
                Text(labels.jmsUpdateState('playbackBlocked')),
              const SizedBox(height: 8),
              if (!hasRelease)
                FilledButton.icon(
                  key: const ValueKey('update-primary-check'),
                  onPressed: canCheck ? () => updates.check() : null,
                  icon: const Icon(Icons.refresh),
                  label: Text(labels.jmsUpdateCheck),
                )
              else ...[
                OutlinedButton.icon(
                  onPressed: canCheck ? () => updates.check() : null,
                  icon: const Icon(Icons.refresh),
                  label: Text(labels.jmsUpdateCheck),
                ),
                const SizedBox(height: 12),
                Text('${release.version} (${release.manifest.versionCode})',
                    style: Theme.of(context).textTheme.titleMedium),
                Text(
                    '${release.published.toLocal().toString().split(".").first} · '
                    '${(release.manifest.size / (1024 * 1024)).toStringAsFixed(1)} MiB'),
                if (release.notes.isNotEmpty || release.hasOlderNotes)
                  _ReleaseNotes(release),
                if (updates.status == UpdateStatus.downloading) ...[
                  LinearProgressIndicator(value: updates.progress),
                  Text('${(updates.progress * 100).toStringAsFixed(0)}%'),
                  TextButton(
                    key: const ValueKey('update-cancel-download'),
                    onPressed: updates.cancel,
                    child: Text(labels.cancel),
                  ),
                ] else ...[
                  if (needsPermission) Text(labels.jmsUpdatePermissionHint),
                  if (!manualPackage)
                    FilledButton(
                      key: ValueKey(installReady
                          ? 'update-primary-install'
                          : 'update-primary-download'),
                      onPressed: canAct
                          ? installReady
                              ? install
                              : updates.download
                          : null,
                      child: Text(installReady
                          ? needsPermission
                              ? labels.jmsUpdatePermission
                              : labels.jmsUpdateInstall
                          : updates.status == UpdateStatus.downloadFailed ||
                                  updates.status == UpdateStatus.cancelled
                              ? labels.jmsUpdateRetryDownload
                              : labels.jmsUpdateDownload),
                    ),
                  Wrap(spacing: 8, children: [
                    TextButton(
                      onPressed: updates.busy ? null : updates.later,
                      child: Text(labels.jmsUpdateLater),
                    ),
                    TextButton(
                      onPressed: updates.busy ? null : updates.skip,
                      child: Text(labels.jmsUpdateSkip),
                    ),
                  ]),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ReleaseNotes extends ConsumerStatefulWidget {
  // A new check can replace a release without changing its version string.
  _ReleaseNotes(this.release) : super(key: ObjectKey(release));

  final ReleaseInfo release;

  @override
  ConsumerState<_ReleaseNotes> createState() => _ReleaseNotesState();
}

class _ReleaseNotesState extends ConsumerState<_ReleaseNotes> {
  List<UpdateNote>? _loaded;
  bool _loading = false;
  bool _failed = false;

  Future<void> _load() async {
    if (_loading || _loaded != null) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final notes = await ref.read(updateProvider).loadUpdateNotes(widget.release);
      if (!mounted) return;
      setState(() {
        _loaded = notes;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.localized;
    final notes = _loaded ?? widget.release.notes;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    return ExpansionTile(
      key: const ValueKey('update-release-notes'),
      title: Text(labels.jmsUpdateReleaseNotes),
      onExpansionChanged: (expanded) {
        if (expanded && !_failed) _load();
      },
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: [
        for (final (index, note) in notes.indexed) ...[
          if (index > 0) const Divider(height: 32),
          if (notes.length > 1 || note.version != widget.release.version)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(note.version, style: Theme.of(context).textTheme.titleSmall),
            ),
          SelectableText(_localizedNote(note.body, chinese)),
        ],
        if (_loading)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          )
        else if (_failed)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: Text(labels.retry),
            ),
          )
        else if (notes.isEmpty)
          Text(labels.noResults),
      ],
    );
  }
}

// Only split the bilingual format generated by scripts/jms_release_notes.py.
// Older free-form release bodies must remain readable in every locale.
String _localizedNote(String body, bool chinese) {
  const zhHeading = '## 繁體中文 / Traditional Chinese\n';
  const enHeading = '\n## English\n';
  final text = body.replaceAll('\r\n', '\n');
  final start = text.indexOf(zhHeading);
  final split = text.indexOf(enHeading);
  if (start < 0 || split < start + zhHeading.length) return body;
  final zh = text.substring(start + zhHeading.length, split).trim();
  final en = text.substring(split + enHeading.length).split('\n來源：[jim608/JMS-Android]').first.trim();
  final selected = (chinese || en.isEmpty) && zh.isNotEmpty ? zh : en;
  return selected.replaceAll(RegExp(r'^### ', multiLine: true), '').replaceAll(RegExp(r'^- ', multiLine: true), '• ');
}
