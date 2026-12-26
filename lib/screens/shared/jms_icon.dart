import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'package:jms/util/theme_extensions.dart';

class JmsIcon extends StatelessWidget {
  final double size;
  const JmsIcon({this.size = 100, super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CustomPaint(size: Size.square(size), painter: _JmsMark(colors.primary, colors.secondary));
  }
}

class JmsIconOutlined extends StatelessWidget {
  final double size;
  final Color? color;
  const JmsIconOutlined({this.size = 100, this.color, super.key});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(size: Size.square(size), painter: _JmsMark(color ?? context.colors.onSurfaceVariant));
  }
}

/// The three strokes from icons/jms/mark.svg, in its 1024-unit view box.
/// Drawing them directly avoids asynchronous asset decoding on the splash
/// screen and an offscreen shader mask. The render test checks the SVG.
class _JmsMark extends CustomPainter {
  const _JmsMark(this.color, [this.end]);

  final Color color;
  final Color? end;

  static final _path = ui.Path()
    ..moveTo(222, 402)
    ..lineTo(332, 402)
    ..lineTo(332, 586)
    ..lineTo(298, 622)
    ..lineTo(254, 622)
    ..lineTo(220, 586)
    ..moveTo(414, 622)
    ..lineTo(414, 402)
    ..lineTo(512, 526)
    ..lineTo(610, 402)
    ..lineTo(610, 622)
    ..moveTo(804, 402)
    ..lineTo(710, 402)
    ..lineTo(678, 438)
    ..lineTo(678, 478)
    ..lineTo(710, 512)
    ..lineTo(772, 512)
    ..lineTo(804, 548)
    ..lineTo(804, 586)
    ..lineTo(772, 622)
    ..lineTo(678, 622);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scale = size.shortestSide / 1024;
    final origin = size.center(Offset.zero) - Offset(size.shortestSide / 2, size.shortestSide / 2);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 48
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    if (end case final other?) {
      stroke.shader = ui.Gradient.linear(
        (const Offset(30, 30) - origin) / scale,
        (const Offset(80, 80) - origin) / scale,
        [color, other],
      );
    } else {
      stroke.color = color;
    }
    canvas
      ..save()
      ..translate(origin.dx, origin.dy)
      ..scale(scale)
      ..drawPath(_path, stroke)
      ..restore();
  }

  @override
  bool shouldRepaint(_JmsMark oldDelegate) => color != oldDelegate.color || end != oldDelegate.end;
}
