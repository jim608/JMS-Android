import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// A pair of black bars encoded into the video. Fractions are relative to
/// the texture, not to the surrounding player or the physical screen.
class AmbientMatte {
  final double horizontal;
  final double vertical;

  // The picture and the portion safe to crop differ when subtitles are
  // already composited into the video texture.
  final double clearTop;
  final double clearBottom;

  const AmbientMatte._(
    this.horizontal,
    this.vertical,
    this.clearTop,
    this.clearBottom,
  );

  // A fitted movie can retain a narrow strip on just the caption side.
  // Map the confirmed picture bounds to the visible part of the texture.
  factory AmbientMatte.visible(Rect texture, Rect picture) => AmbientMatte._(
    0,
    0,
    (picture.top - texture.top) / texture.height,
    (texture.bottom - picture.bottom) / texture.height,
  );

  Rect content(Rect texture) => Rect.fromLTRB(
    texture.left + texture.width * horizontal,
    texture.top + texture.height * (vertical > 0 ? vertical : clearTop),
    texture.right - texture.width * horizontal,
    texture.bottom - texture.height * (vertical > 0 ? vertical : clearBottom),
  );

  /// Look for matching flat, opaque edges and a clear transition into
  /// picture on both sides. A dark shot alone is not evidence of a matte.
  static AmbientMatte? detect(ByteData rgba, int stride, Rect crop) {
    final left = crop.left.round();
    final top = crop.top.round();
    final width = crop.right.round() - left;
    final height = crop.bottom.round() - top;
    if (width < 24 || height < 24) return null;

    ({int clean, int edge})? depth({
      required bool rows,
      required bool reverse,
    }) {
      final across = rows ? width : height;
      final length = rows ? height : width;
      // Fractional texture bounds leave partially covered outer pixels.
      final samples = math.min(64, across - 2);
      final limit = length ~/ 5;
      int? firstCaption;
      for (var d = 0; d <= limit; d++) {
        final line = reverse ? length - d - 1 : d;
        var black = 0, bright = 0, darkSides = 0;
        for (var i = 0; i < samples; i++) {
          final pos = 1 + (2 * i + 1) * (across - 2) ~/ (2 * samples);
          final x = left + (rows ? pos : line);
          final y = top + (rows ? line : pos);
          final offset = (y * stride + x) * 4;
          if (rgba.getUint8(offset + 3) < (d == 0 ? 64 : 245)) return null;
          final peak = math.max(
            rgba.getUint8(offset),
            math.max(rgba.getUint8(offset + 1), rgba.getUint8(offset + 2)),
          );
          if (peak <= 16) {
            black++;
            if (i < samples ~/ 4 || i >= samples - samples ~/ 4) darkSides++;
          } else if (peak >= 28) {
            bright++;
          }
        }
        // Native captions can cross the inner edge. Require solid outer
        // margins and only tolerate central lettering farther into the bar.
        if (black >= samples * .95) continue;
        if (d < 2) return null;
        if (rows &&
            black >= samples * .55 &&
            darkSides >= (samples ~/ 4) * 1.85) {
          firstCaption ??= d;
          continue;
        }
        return bright >= samples * .3
            ? (clean: firstCaption ?? d, edge: d)
            : null;
      }
      return null;
    }

    AmbientMatte? paired(bool rows) {
      final start = depth(rows: rows, reverse: false);
      if (start == null) return null;
      final end = depth(rows: rows, reverse: true);
      if (end == null || (start.edge - end.edge).abs() > 1) return null;
      // Never extend *both* edges on the strength of a central highlight.
      // A caption may obscure one edge, bounded by the opposite clean edge.
      final confirmed = math.max(start.clean, end.clean);
      final inset = math.min(confirmed, math.min(start.edge, end.edge));
      if (!rows) return AmbientMatte._(inset / width, 0, 0, 0);
      // A single glyph can fall between the evenly spaced samples. Verify
      // only the small strip about to be cropped, leaving room for outlines.
      double clear(int lines, {required bool reverse}) {
        final limit = math.min(lines, inset);
        for (var d = 0; d < limit; d++) {
          final y = top + (reverse ? height - d - 1 : d);
          for (var x = left + 1; x < left + width - 1; x++) {
            final offset = (y * stride + x) * 4;
            if (rgba.getUint8(offset) >= 80 ||
                rgba.getUint8(offset + 1) >= 80 ||
                rgba.getUint8(offset + 2) >= 80) {
              return math.max(0.0, d - 1.5) / height;
            }
          }
        }
        return lines < inset ? (lines - 1.5) / height : inset / height;
      }

      return AmbientMatte._(
        0,
        inset / height,
        clear(start.clean, reverse: false),
        clear(end.clean, reverse: true),
      );
    }

    return paired(true) ?? paired(false);
  }
}
