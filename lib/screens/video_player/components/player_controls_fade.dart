import 'package:material_ui/material_ui.dart';

/// Keep drag state and focus nodes mounted. Riverpod pauses the controls'
/// subscriptions while muted, then supplies the latest progress on reveal.
/// The fade itself and the separate skip prompt stay outside TickerMode.
class PlayerControlsFade extends StatelessWidget {
  const PlayerControlsFade({required this.visible, required this.duration, required this.child, super.key});

  final bool visible;
  final Duration duration;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedOpacity(
      duration: duration,
      opacity: visible ? 1 : 0,
      child: TickerMode(enabled: visible, child: child),
    ),
  );
}
