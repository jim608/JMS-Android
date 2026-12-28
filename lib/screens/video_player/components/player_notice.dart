import 'package:material_ui/material_ui.dart';

import 'package:jms/util/interface_motion.dart';

typedef PlayerNoticeData = ({IconData icon, String label, bool inverted});

/// Replace the message in place during repeated input. Keep only its last
/// value through fade-out, with no hidden labels to lay out during playback.
class PlayerNotice extends StatefulWidget {
  const PlayerNotice({required this.message, super.key});

  final PlayerNoticeData? message;

  @override
  State<PlayerNotice> createState() => _PlayerNoticeState();
}

class _PlayerNoticeState extends State<PlayerNotice> {
  PlayerNoticeData? _outgoing;

  @override
  void didUpdateWidget(PlayerNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message != null) {
      _outgoing = null;
    } else if (oldWidget.message != null) {
      _outgoing = oldWidget.message;
    }
  }

  @override
  Widget build(BuildContext context) {
    final duration = InterfaceMotion.of(context, quick: true);
    if (duration == Duration.zero) _outgoing = null;
    final message = widget.message ?? _outgoing;
    return IgnorePointer(
      child: ExcludeSemantics(
        excluding: widget.message == null,
        child: AnimatedOpacity(
          duration: duration,
          curve: Curves.easeOutCubic,
          opacity: widget.message == null ? 0 : 1,
          onEnd: _outgoing == null
              ? null
              : () {
                  if (widget.message == null) setState(() => _outgoing = null);
                },
          child: message == null
              ? null
              : Center(
                  child: Container(
                    margin: const EdgeInsets.all(12),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 12,
                      children: [
                        RotatedBox(
                          quarterTurns: message.inverted ? 2 : 0,
                          child: Icon(message.icon, color: Colors.white),
                        ),
                        Flexible(
                          child: Text(
                            message.label,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
