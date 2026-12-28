import 'package:material_ui/material_ui.dart';

import 'package:jms/util/interface_motion.dart';
import 'package:flutter/rendering.dart';

extension EnsureVisibleHelper on BuildContext {
  Future<void> ensureVisible({
    Duration duration = const Duration(milliseconds: 275),
    double alignment = 0.5,
    Curve curve = Curves.fastOutSlowIn,
    bool onlyNearest = false,
  }) {
    duration = InterfaceMotion.resolve(this, duration);
    final scrollable = Scrollable.maybeOf(this);
    if (scrollable == null) return Future.value();

    final renderObject = findRenderObject();
    if (onlyNearest && renderObject != null) {
      final viewport = RenderAbstractViewport.of(renderObject);
      final target = alignment;
      final offset = viewport.getOffsetToReveal(renderObject, target).offset;
      return scrollable.position.moveTo(
        offset.clamp(
          scrollable.position.minScrollExtent,
          scrollable.position.maxScrollExtent,
        ),
        duration: duration,
        curve: curve,
      );
    }
    return Scrollable.ensureVisible(
      this,
      duration: duration,
      alignment: alignment,
      curve: curve,
    );
  }
}
