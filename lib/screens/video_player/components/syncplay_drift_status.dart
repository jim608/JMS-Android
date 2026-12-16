import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:material_ui/material_ui.dart';

/// A comparison with the room's scheduled timeline, not other devices' clocks.
/// Use the controller's validated sample without a second timer or player poll.
class SyncPlayDriftStatus extends StatelessWidget {
  const SyncPlayDriftStatus({super.key, required this.room});

  final SyncPlayControllerState room;

  @override
  Widget build(BuildContext context) {
    final sample = room.diagnostics;
    final drift = sample.playbackDrift;
    if (!room.canControl || drift == null || room.mediaReady == false) {
      return const SizedBox.shrink();
    }
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final ms = (drift.abs().inMicroseconds / 1000).round();
    final delta = zh ? '$ms 毫秒' : '$ms ms';
    final label = ms == 0
        ? (zh ? '與房間同步' : 'In sync with room')
        : drift.isNegative
        ? (zh ? '比房間快約 $delta' : 'About $delta ahead of room')
        : (zh ? '比房間慢約 $delta' : 'About $delta behind room');
    final rechecking = sample.driftBeforeCorrection;
    final text = rechecking
        ? (zh ? '校正前$label，正在複測' : '$label before correction · rechecking')
        : label;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(
            rechecking ? Icons.sync : Icons.timer_outlined,
            size: 18,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              key: const ValueKey('syncplay-drift-status'),
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}
