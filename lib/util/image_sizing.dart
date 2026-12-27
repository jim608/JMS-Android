import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

const _imageSizeSteps = [64, 128, 192, 256, 384, 512, 768, 1024, 1280, 1536, 1920, 2560, 3840];

int? _toImageSizeStep(double logicalSize, double pixelRatio) {
  if (!logicalSize.isFinite || logicalSize <= 0) return null;
  final physical = logicalSize * pixelRatio;
  return _imageSizeSteps.firstWhere((step) => step >= physical, orElse: () => _imageSizeSteps.last);
}

class ImageRequestSize {
  final int? width;
  final int? height;

  const ImageRequestSize({this.width, this.height});

  factory ImageRequestSize.fromConstraints(BuildContext context, BoxConstraints constraints) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return ImageRequestSize(
      width: _toImageSizeStep(constraints.maxWidth, ratio),
      height: _toImageSizeStep(constraints.maxHeight, ratio),
    );
  }

  bool get isEmpty => width == null && height == null;

  bool covers(ImageRequestSize other) => (width ?? 0) >= (other.width ?? 0) && (height ?? 0) >= (other.height ?? 0);

  // Keep small fluctuations inside the current resolution bucket. Shrink
  // only after a substantial drop to avoid churn as a window is dragged.
  bool shouldReplaceWith(ImageRequestSize other) {
    if (other.isEmpty) return false;
    if (!covers(other)) return true;
    return (other.width != null && (width ?? 0) >= other.width! * 2) ||
        (other.height != null && (height ?? 0) >= other.height! * 2);
  }

  @override
  bool operator ==(Object other) => other is ImageRequestSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  String get cacheSuffix => '${width ?? 0}x${height ?? 0}';

  ImageProvider localImage(ImageProvider original, BoxFit fit) {
    if (isEmpty || fit == BoxFit.none || original is! FileImage) return original;
    return _FittedFile(original, this, fit);
  }
}

// Decode the whole image at the smallest size that still covers the crop.
// A contain-only resize would undersample wide artwork in a tall tile.
class _FittedFile extends FileImage {
  _FittedFile(FileImage original, this.size, this.fit) : super(original.file, scale: original.scale);

  final ImageRequestSize size;
  final BoxFit fit;

  ui.TargetImageSize _target(int width, int height) {
    final x = size.width == null ? null : size.width! / width;
    final y = size.height == null ? null : size.height! / height;
    final scale = switch (fit) {
      _ when x == null || y == null => x ?? y ?? 1.0,
      BoxFit.fitWidth => x,
      BoxFit.fitHeight => y,
      BoxFit.contain || BoxFit.scaleDown => x < y ? x : y,
      _ => x > y ? x : y,
    };
    return ui.TargetImageSize(
      width: (width * scale).round().clamp(1, width),
      height: (height * scale).round().clamp(1, height),
    );
  }

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      super.loadImage(key, (buffer, {getTargetSize}) => decode(buffer, getTargetSize: getTargetSize ?? _target));

  @override
  bool operator ==(Object other) => other is _FittedFile && super == other && other.size == size && other.fit == fit;

  @override
  int get hashCode => Object.hash(super.hashCode, size, fit);
}
