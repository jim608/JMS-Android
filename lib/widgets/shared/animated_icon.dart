import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:jms/util/interface_motion.dart';

class AnimatedVisibilityIcon extends StatefulWidget {
  final bool isFilled;
  final IconData filledIcon;
  final Color filledColor;
  final IconData outlinedIcon;
  final Color? outlinedColor;
  final Duration displayDuration;

  const AnimatedVisibilityIcon({
    super.key,
    required this.isFilled,
    required this.filledIcon,
    this.filledColor = Colors.redAccent,
    required this.outlinedIcon,
    this.outlinedColor,
    this.displayDuration = const Duration(seconds: 2),
  });

  @override
  AnimatedVisibilityIconState createState() => AnimatedVisibilityIconState();
}

class AnimatedVisibilityIconState extends State<AnimatedVisibilityIcon> {
  bool _isVisible = false;
  Timer? _timer;

  @override
  void didUpdateWidget(covariant AnimatedVisibilityIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isFilled == oldWidget.isFilled) return;
    _isVisible = true;
    _timer?.cancel();
    _timer = Timer(widget.displayDuration, () => setState(() => _isVisible = false));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = InterfaceMotion.of(context, quick: true);
    final color = widget.isFilled ? widget.filledColor : widget.outlinedColor;
    final badge = DecoratedBox(
      decoration: BoxDecoration(color: color?.withValues(alpha: .2), shape: BoxShape.circle),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Icon(widget.isFilled ? widget.filledIcon : widget.outlinedIcon, size: 42, color: color),
      ),
    );
    if (duration == Duration.zero) return _isVisible ? badge : const SizedBox.shrink();

    return TweenAnimationBuilder<double>(
      duration: duration,
      curve: Curves.easeOutCubic,
      tween: Tween(begin: 0, end: _isVisible ? 1 : 0),
      child: badge,
      builder: (context, value, child) => value == 0
          ? const SizedBox.shrink()
          : Opacity(
              opacity: value,
              child: Transform.scale(scale: .88 + .12 * value, child: child),
            ),
    );
  }
}
