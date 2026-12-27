import 'package:material_ui/material_ui.dart';

class GappedContainerShape extends StatelessWidget {
  final Color? activeColor;
  final Color? inActiveColor;
  final double? trackGapWidth;
  final double thumbPosition;

  const GappedContainerShape({
    this.activeColor,
    this.inActiveColor,
    this.trackGapWidth,
    required this.thumbPosition,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _GappedContainerPainter(
        activeColor:
            activeColor ?? Theme.of(context).sliderTheme.activeTrackColor ?? Theme.of(context).colorScheme.primary,
        inActiveColor:
            inActiveColor ??
            Theme.of(context).sliderTheme.inactiveTrackColor ??
            Theme.of(context).colorScheme.secondaryContainer,
        trackGapWidth: trackGapWidth ?? 18,
        thumbCenterDxFraction: thumbPosition,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _GappedContainerPainter extends CustomPainter {
  final Color activeColor;
  final Color inActiveColor;
  final double trackGapWidth;
  final double thumbCenterDxFraction;

  _GappedContainerPainter({
    required this.activeColor,
    required this.inActiveColor,
    required this.trackGapWidth,
    required this.thumbCenterDxFraction,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final x = thumbCenterDxFraction.isFinite ? thumbCenterDxFraction * size.width : 0.0;
    final outside = Radius.circular(size.shortestSide / 2);
    const inside = Radius.circular(2);
    final paint = Paint();
    final firstEnd = x - trackGapWidth / 2, lastStart = x + trackGapWidth / 2;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, outside));
    if (firstEnd > 0) {
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          0,
          0,
          firstEnd,
          size.height,
          topLeft: outside,
          bottomLeft: outside,
          topRight: inside,
          bottomRight: inside,
        ),
        paint..color = activeColor,
      );
    }
    if (lastStart < size.width) {
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          lastStart,
          0,
          size.width,
          size.height,
          topLeft: inside,
          bottomLeft: inside,
          topRight: outside,
          bottomRight: outside,
        ),
        paint..color = inActiveColor,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GappedContainerPainter old) =>
      old.thumbCenterDxFraction != thumbCenterDxFraction ||
      old.trackGapWidth != trackGapWidth ||
      old.activeColor != activeColor ||
      old.inActiveColor != inActiveColor;
}
