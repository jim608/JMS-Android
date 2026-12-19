import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:jms/util/jms_edition.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/update_controller.dart';

/// A channel change belongs to the original installation. Opening a second
/// installation must leave that preference and any downloaded update intact.
class JmsEditionSettings extends StatefulWidget {
  const JmsEditionSettings({required this.updates, this.openExternalLink, super.key});

  final UpdateController updates;
  final Future<bool> Function(Uri)? openExternalLink;

  @override
  State<JmsEditionSettings> createState() => _JmsEditionSettingsState();
}

class _JmsEditionSettingsState extends State<JmsEditionSettings> {
  bool _opening = false;

  bool get _android => defaultTargetPlatform == TargetPlatform.android;
  bool get _early => widget.updates.earlyEdition;

  Future<void> _chooseChannel() async {
    final labels = context.localized;
    final updates = widget.updates;
    final selected = await showDialog<JmsEdition>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(labels.jmsEditionTitle),
        children: [
          for (final channel in [JmsEdition.stable, JmsEdition.beta])
            ListTile(
              key: ValueKey('jms-channel-${channel.name}'),
              selected: channel == updates.edition,
              leading: Icon(channel == updates.edition ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(channel == JmsEdition.stable ? labels.jmsEditionStable : labels.jmsEditionBeta),
              subtitle: Text(channel == JmsEdition.stable ? labels.jmsEditionStableHint : labels.jmsEditionBetaHint),
              onTap: () => Navigator.pop(dialog, channel),
            ),
        ],
      ),
    );
    if (!mounted || selected == null || updates != widget.updates || updates.busy || updates.blocked) return;
    await updates.setPrerelease(selected == JmsEdition.beta);
  }

  Future<void> _switchInstallation() async {
    final labels = context.localized;
    final updates = widget.updates;
    if (_opening || updates.busy || updates.blocked) return;
    final early = _early;
    final title = early ? labels.jmsEditionReturn : labels.jmsEditionOpenEarly;
    final message = _android
        ? early
              ? labels.jmsEditionConfirmReturn
              : labels.jmsEditionConfirmEarly
        : early
        ? labels.jmsEditionDesktopReturn
        : labels.jmsEditionDesktopEarly;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          if (_android) TextButton(onPressed: () => Navigator.pop(dialog), child: Text(labels.cancel)),
          FilledButton(
            key: const ValueKey('jms-edition-confirm'),
            onPressed: () => Navigator.pop(dialog, _android),
            child: Text(_android ? title : labels.close),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || updates != widget.updates || updates.busy || updates.blocked || _opening) {
      return;
    }
    setState(() => _opening = true);
    final result = await openOtherEdition();
    if (!mounted) return;
    setState(() => _opening = false);
    if (result == EditionLaunch.opened) return;
    final detail = switch (result) {
      EditionLaunch.missing => early ? labels.jmsEditionMissingOriginal : labels.jmsEditionMissingEarly,
      EditionLaunch.untrusted => labels.jmsEditionUntrusted,
      _ => labels.jmsEditionCannotOpen,
    };
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        content: Text(detail),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text(labels.close))],
      ),
    );
  }

  Future<void> _history() async {
    final repo = switch (defaultTargetPlatform) {
      TargetPlatform.windows => 'JMS-Desktop',
      TargetPlatform.linux => 'JMS-Linux',
      _ => 'JMS-Android',
    };
    final url = Uri.https('github.com', '/jim608/$repo/releases');
    try {
      if (await (widget.openExternalLink?.call(url) ?? launchUrl(url, mode: LaunchMode.externalApplication))) return;
    } catch (_) {
      // The release archive is optional and never grants installer permissions.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.localized.somethingWentWrong)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.localized;
    final updates = widget.updates;
    final enabled = !_opening && !updates.busy && !updates.blocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_early)
          ListTile(
            leading: const Icon(Icons.science_outlined),
            title: Text(labels.jmsEditionEarly),
            subtitle: Text(labels.jmsEditionCurrentEarly),
          )
        else
          ListTile(
            key: const ValueKey('jms-channel-select'),
            leading: const Icon(Icons.tune),
            title: Text(labels.jmsEditionTitle),
            subtitle: Text(updates.prerelease ? labels.jmsEditionBeta : labels.jmsEditionStable),
            trailing: const Icon(Icons.expand_more),
            onTap: enabled && updates.settingsReady ? _chooseChannel : null,
          ),
        ListTile(
          key: const ValueKey('jms-edition-switch'),
          leading: Icon(_early ? Icons.undo : Icons.science_outlined),
          title: Text(_early ? labels.jmsEditionReturn : labels.jmsEditionEarly),
          subtitle: _early ? null : Text(labels.jmsEditionEarlyHint),
          trailing: Icon(_android ? Icons.open_in_new : Icons.info_outline),
          onTap: enabled ? _switchInstallation : null,
        ),
        ListTile(
          key: const ValueKey('jms-edition-history'),
          leading: const Icon(Icons.history),
          title: Text(labels.jmsEditionHistory),
          subtitle: Text(labels.jmsEditionHistoryHint),
          trailing: const Icon(Icons.open_in_new),
          onTap: enabled ? _history : null,
        ),
      ],
    );
  }
}
