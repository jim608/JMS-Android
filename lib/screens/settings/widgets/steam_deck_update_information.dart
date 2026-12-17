import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/screens/settings/widgets/auto_download_updates_tile.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/steam_deck_update.dart';

class SteamDeckUpdateInformation extends ConsumerStatefulWidget {
  const SteamDeckUpdateInformation({super.key, required this.controller});

  final DeckUpdateController? controller;

  @override
  ConsumerState<SteamDeckUpdateInformation> createState() =>
      _SteamDeckUpdateInformationState();
}

class _SteamDeckUpdateInformationState
    extends ConsumerState<SteamDeckUpdateInformation> {
  bool _restarting = false;

  // Keep controller targets large even under the compact desktop theme.
  static final _actionStyle = TextButton.styleFrom(
    minimumSize: const Size(48, 48),
    visualDensity: VisualDensity.standard,
  );

  Future<void> _restart(DeckUpdateController deck) async {
    if (_restarting ||
        deck.blocked ||
        deck.phase != DeckUpdatePhase.pending ||
        !identical(deck, widget.controller)) {
      return;
    }
    setState(() => _restarting = true);
    try {
      await ref.read(deckRestartProvider)();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.localized.somethingWentWrong)),
        );
      }
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  Future<void> _confirm(
    DeckUpdateController deck, {
    required bool rollback,
  }) async {
    final target = deck.availableVersion;
    bool allowed() =>
        !deck.busy &&
        !deck.blocked &&
        (rollback
            ? deck.canRollback
            : target != null &&
                  deck.phase == DeckUpdatePhase.available &&
                  deck.availableVersion == target);
    if (!allowed()) return;
    final labels = context.localized;
    final action = rollback ? labels.jmsDeckRollback : labels.jmsDeckInstall;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(action),
        content: Text(
          rollback
              ? labels.jmsDeckConfirmRollback
              : labels.jmsDeckConfirmInstall(target!),
        ),
        actions: [
          TextButton(
            key: const ValueKey('deck-update-cancel'),
            style: _actionStyle,
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(labels.cancel),
          ),
          FilledButton(
            key: const ValueKey('deck-update-accept'),
            style: _actionStyle,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    // The candidate or playback session can change while the dialog is open.
    if (accepted != true ||
        !mounted ||
        !identical(deck, widget.controller) ||
        !allowed()) {
      return;
    }
    if (rollback) {
      await deck.rollback();
    } else {
      await deck.install();
    }
    if (mounted) await _restart(deck);
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.localized;
    final deck = widget.controller;
    final header = ListTile(
      leading: const Icon(Icons.sports_esports),
      title: Text(labels.jmsDeckUpdateTitle),
      subtitle: Text(
        deck == null
            ? labels.jmsDeckLaunchHint
            : labels.aboutVersion(deck.currentVersion),
      ),
    );
    if (deck == null) {
      return Column(children: [const Divider(), header]);
    }
    final automatic = ref.watch(
      clientSettingsProvider.select((value) => value.checkForUpdates),
    );
    final status = switch (deck.phase) {
      DeckUpdatePhase.idle => null,
      DeckUpdatePhase.checking => labels.jmsUpdateState('checking'),
      DeckUpdatePhase.current => labels.jmsUpdateState('current'),
      DeckUpdatePhase.available =>
        deck.cached
            ? labels.jmsUpdateState('downloaded')
            : labels.jmsUpdateState('available'),
      DeckUpdatePhase.downloading => labels.jmsUpdateState('downloading'),
      DeckUpdatePhase.staging => labels.jmsDeckStaging,
      DeckUpdatePhase.pending => labels.jmsDeckPending,
      DeckUpdatePhase.failed => labels.jmsDeckUpdateFailed,
    };
    final pending = deck.phase == DeckUpdatePhase.pending;
    final available = deck.phase == DeckUpdatePhase.available;
    final progress = deck.phase == DeckUpdatePhase.downloading
        ? deck.progress
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        header,
        SwitchListTile(
          key: const ValueKey('deck-auto-check'),
          title: Text(labels.jmsDeckAutoCheck),
          value: automatic,
          onChanged: (enabled) => ref
              .read(clientSettingsProvider.notifier)
              .update(
                (settings) => settings.copyWith(checkForUpdates: enabled),
              ),
        ),
        AutoDownloadUpdatesTile(automatic: automatic),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              if (deck.rolledBack) Text(labels.jmsDeckRolledBack),
              if (deck.availableVersion case final version?)
                Text(version, style: Theme.of(context).textTheme.titleMedium),
              if (status != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    status,
                    key: ValueKey('deck-phase-${deck.phase.name}'),
                  ),
                ),
              if (deck.busy) LinearProgressIndicator(value: progress),
              if (progress != null) Text('${(progress * 100).round()}%'),
              if (deck.blocked) Text(labels.jmsDeckUpdateBlocked),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (pending)
                    FilledButton.icon(
                      key: const ValueKey('deck-restart'),
                      style: _actionStyle,
                      onPressed: _restarting || deck.blocked
                          ? null
                          : () => _restart(deck),
                      icon: const Icon(Icons.restart_alt),
                      label: Text(labels.jmsDeckRestart),
                    )
                  else ...[
                    if (available)
                      FilledButton.icon(
                        key: const ValueKey('deck-install'),
                        style: _actionStyle,
                        onPressed: deck.blocked
                            ? null
                            : () => _confirm(deck, rollback: false),
                        icon: const Icon(Icons.system_update_alt),
                        label: Text(labels.jmsDeckInstall),
                      ),
                    TextButton.icon(
                      key: const ValueKey('deck-check'),
                      style: _actionStyle,
                      onPressed: deck.busy ? null : deck.check,
                      icon: const Icon(Icons.refresh),
                      label: Text(
                        deck.phase == DeckUpdatePhase.failed
                            ? labels.retry
                            : labels.jmsUpdateCheck,
                      ),
                    ),
                    if (deck.canRollback)
                      TextButton.icon(
                        key: const ValueKey('deck-rollback'),
                        style: _actionStyle,
                        onPressed: () => _confirm(deck, rollback: true),
                        icon: const Icon(Icons.restore),
                        label: Text(labels.jmsDeckRollback),
                      ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
