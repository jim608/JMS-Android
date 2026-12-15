import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:fladder/util/flatpak_update_capability.dart';
import 'package:fladder/util/flatpak_update_controller.dart';
import 'package:fladder/util/localization_helper.dart';

/// The host controls installations. Only a new JMS process can observe a
/// changed running branch, even when a .flatpakref opens successfully.
class FlatpakBranchSettings extends StatelessWidget {
  const FlatpakBranchSettings({
    super.key,
    required this.branch,
    required this.controller,
    this.openExternalLink,
  });

  final FlatpakBranch? branch;
  final FlatpakUpdateController controller;
  final Future<bool> Function(Uri)? openExternalLink;

  static final _buttonStyle = TextButton.styleFrom(
    minimumSize: const Size(48, 48),
    visualDensity: VisualDensity.standard,
  );

  Future<void> _confirm(
    BuildContext context,
    FlatpakBranch target,
    String title,
  ) async {
    if (!controller.canChangeBranch) return;
    final labels = context.localized;
    var opening = false;
    var failed = false;
    String? copyStatus;
    final opened = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, refresh) => ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final enabled = !opening && controller.canChangeBranch;
            Future<void> open() async {
              if (opening || !controller.canChangeBranch) return;
              refresh(() => opening = true);
              var launched = false;
              try {
                launched = await (openExternalLink?.call(target.installer) ??
                    launchUrl(
                      target.installer,
                      mode: LaunchMode.externalApplication,
                    ));
              } catch (_) {
                // Keep both commands accessible when no installer is available.
              }
              if (!context.mounted) return;
              if (launched) {
                if (ModalRoute.of(context)?.isCurrent == true) {
                  Navigator.pop(context, true);
                }
                return;
              }
              refresh(() {
                opening = false;
                failed = true;
              });
            }

            Widget copyButton(
              String key,
              String label,
              String command,
            ) =>
                TextButton.icon(
                  key: ValueKey(key),
                  style: _buttonStyle,
                  icon: const Icon(Icons.copy),
                  label: Text(label),
                  onPressed: !enabled
                      ? null
                      : () async {
                          if (!controller.canChangeBranch || opening) return;
                          String message;
                          try {
                            await Clipboard.setData(
                                ClipboardData(text: command));
                            message = labels.jmsFlatpakCopied;
                          } catch (_) {
                            message = labels.somethingWentWrong;
                          }
                          if (context.mounted) {
                            refresh(() => copyStatus = message);
                          }
                        },
                );

            return AlertDialog(
              scrollable: true,
              title: Text(labels.jmsFlatpakBranchConfirm(title)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(labels.jmsFlatpakSwitchHint),
                  if (failed) Text(labels.jmsFlatpakOpenRefFailed),
                  if (controller.activityInProgress)
                    Text(labels.jmsFlatpakPlaybackBusy),
                  const SizedBox(height: 12),
                  Text(labels.jmsFlatpakSystemFallback),
                  copyButton(
                    'flatpak-copy-install',
                    labels.jmsFlatpakCopyInstall,
                    target.installCommand,
                  ),
                  Text(labels.jmsFlatpakAlreadyInstalled),
                  copyButton(
                    'flatpak-copy-default',
                    labels.jmsFlatpakCopyDefault,
                    target.makeCurrentCommand,
                  ),
                  if (copyStatus case final message?)
                    Semantics(liveRegion: true, child: Text(message)),
                ],
              ),
              actions: [
                TextButton(
                  key: const ValueKey('flatpak-branch-cancel'),
                  autofocus: true,
                  style: _buttonStyle,
                  onPressed: () => Navigator.pop(dialog, false),
                  child: Text(labels.cancel),
                ),
                TextButton(
                  key: const ValueKey('flatpak-branch-open'),
                  style: _buttonStyle,
                  onPressed: enabled ? open : null,
                  child: Text(labels.jmsFlatpakOpenRef),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (opened == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(labels.jmsFlatpakFinishExternally)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.localized;
    final current = branch;
    String branchLabel(FlatpakBranch value) => value == FlatpakBranch.beta
        ? labels.jmsFlatpakBeta
        : labels.jmsFlatpakStable;
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            current == null
                ? labels.jmsFlatpakBranchUnknown
                : labels.jmsFlatpakRunningBranch(branchLabel(current)),
            key: const ValueKey('flatpak-running-branch'),
            style: theme.titleSmall,
          ),
          if (current == FlatpakBranch.stable)
            Text(labels.jmsFlatpakBranchHint, style: theme.bodySmall),
          if (controller.activityInProgress)
            Text(labels.jmsFlatpakPlaybackBusy, style: theme.bodySmall),
          Wrap(
            spacing: 8,
            children: [
              for (final target in FlatpakBranch.values)
                if (target != current)
                  TextButton.icon(
                    key: ValueKey('flatpak-branch-${target.name}'),
                    style: _buttonStyle,
                    onPressed: controller.canChangeBranch
                        ? () => _confirm(context, target, branchLabel(target))
                        : null,
                    icon: const Icon(Icons.swap_horiz),
                    label: Text(labels.jmsFlatpakBranchAction(branchLabel(target))),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}
