import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The original picture bounds survive the phone's zoom and clipping, so
/// ambient light can still reach the margin retained for native captions.
class MoviePictureBoundary extends RepaintBoundary {
  const MoviePictureBoundary({super.key, required this.picture, required super.child});
  final Rect? picture;

  @override
  RenderMovieBoundary createRenderObject(BuildContext context) => RenderMovieBoundary()..picture = picture;

  @override
  void updateRenderObject(BuildContext context, covariant RenderMovieBoundary renderObject) {
    renderObject.picture = picture;
  }
}

class RenderMovieBoundary extends RenderRepaintBoundary {
  Rect? picture;
}

Rect? ambientVideoRect(RenderRepaintBoundary boundary) => ambientVideoGeometry(boundary)?.texture;

({Rect texture, Rect? picture})? ambientVideoGeometry(RenderRepaintBoundary boundary) {
  Rect? largest;
  Rect? picture;
  void visit(RenderObject object) {
    if (object is RenderMovieBoundary && object.picture != null) {
      picture = MatrixUtils.transformRect(object.getTransformTo(boundary), object.picture!);
    }
    if (object is RenderBox &&
        (object is TextureBox || object is PlatformViewRenderBox) &&
        object.hasSize && object.size.shortestSide > 1) {
      final bounds = MatrixUtils.transformRect(object.getTransformTo(boundary), Offset.zero & object.size)
          .intersect(Offset.zero & boundary.size);
      if (!bounds.isEmpty && (largest == null || bounds.width * bounds.height > largest!.width * largest!.height)) {
        largest = bounds;
      }
    } else {
      object.visitChildren(visit);
    }
  }

  boundary.visitChildren(visit);
  final texture = largest;
  if (texture == null) return null;
  final visible = picture?.intersect(texture);
  return (texture: texture, picture: visible == null || visible.isEmpty ? null : visible);
}

Rect ambientExtent(Rect video, Size viewport, double spread) => Rect.fromLTRB(
      video.left * (1 - spread),
      video.top * (1 - spread),
      video.right + (viewport.width - video.right) * spread,
      video.bottom + (viewport.height - video.bottom) * spread,
    );
