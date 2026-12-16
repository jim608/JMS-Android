import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/syncplay_dialog.dart';

/// The home entry is available before a player or a playback model exists.
class SyncPlayHomeEntry extends ConsumerStatefulWidget {
  const SyncPlayHomeEntry({
    super.key,
    this.onPressed,
    this.builder,
    this.createItemId,
  });

  final VoidCallback? onPressed;
  final Widget Function(BuildContext context, VoidCallback onPressed)? builder;
  final String? createItemId;

  @override
  ConsumerState<SyncPlayHomeEntry> createState() => _SyncPlayHomeEntryState();
}

class _SyncPlayHomeEntryState extends ConsumerState<SyncPlayHomeEntry> {
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    final account = ref.read(userProvider);
    final createItemId = widget.createItemId;
    setState(() => _opening = true);
    try {
      final ready = await showDialog<bool>(
        context: context,
        builder: (_) => SyncPlayDialog(
          joinFromHome: true,
          createItemId: createItemId,
        ),
      );
      if (!mounted || ready != true) return;
      final currentAccount = ref.read(userProvider);
      if (account == null ||
          currentAccount?.id != account.id ||
          currentAccount?.credentials != account.credentials) {
        return;
      }
      await ref.read(videoPlayerProvider.notifier).openPlayer(context);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.builder case final builder?) {
      return SyncPlayKeyGuard(
        child: builder(context, widget.onPressed ?? _open),
      );
    }
    final strings = SyncPlayStrings.of(context);
    return SyncPlayKeyGuard(
        child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              minimumSize: const Size(48, 48),
              visualDensity: VisualDensity.standard,
            ),
            onPressed: widget.onPressed ?? _open,
            icon: const Icon(Icons.group_outlined),
            label: Text(strings.title),
          ),
        ),
      ),
    ));
  }
}
