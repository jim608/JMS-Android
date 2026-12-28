import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:flutter_blurhash/flutter_blurhash.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/images_models.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/util/image_sizing.dart';
import 'package:jms/util/interface_motion.dart';

class JmsImage extends ConsumerStatefulWidget {
  final ImageData? image;
  final ImageData? preload;
  final Widget Function(BuildContext context, Widget child, int? frame, bool wasSynchronouslyLoaded)? frameBuilder;
  final Widget Function(BuildContext context, Object object, StackTrace? stack)? imageErrorBuilder;
  final Widget? placeHolder;
  final StackFit stackFit;
  final BoxFit fit;
  final BoxFit? blurFit;
  final AlignmentGeometry? alignment;
  final bool disableBlur;
  final bool blurOnly;
  final int? decodeHeight;
  final bool cachedImage;
  const JmsImage({
    required this.image,
    this.preload,
    this.frameBuilder,
    this.imageErrorBuilder,
    this.placeHolder,
    this.stackFit = StackFit.expand,
    this.fit = BoxFit.cover,
    this.blurFit,
    this.alignment,
    this.disableBlur = false,
    this.blurOnly = false,
    this.decodeHeight,
    this.cachedImage = true,
    super.key,
  });

  @override
  ConsumerState<JmsImage> createState() => _JmsImageState();
}

class _JmsImageState extends ConsumerState<JmsImage> with SingleTickerProviderStateMixin {
  AnimationController? _fade;
  late final Animation<double> _fadeCurve = (_fade = AnimationController(
    vsync: this,
    duration: InterfaceMotion.transition,
  )).drive(CurveTween(curve: Curves.easeIn));
  ImageProvider? _display;
  ImageRequestSize? _requestSize;
  ImageRequestSize? _pendingSize;
  Timer? _resizeTimer;
  Timer? _preloadTimer;
  ImageProvider? _queued;
  // Avoid an unbounded set of off-screen decodes while scrolling between rows.
  static final _prefetching = <ImageProvider>{};

  Future<void> _precache(ImageProvider provider) async {
    if (!mounted || _queued != provider || !TickerMode.valuesOf(context).enabled) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final cache = PaintingBinding.instance.imageCache;
    if (_prefetching.length >= 2 ||
        cache.pendingImageCount >= 8 ||
        cache.currentSizeBytes >= cache.maximumSizeBytes * .9 ||
        !_prefetching.add(provider)) {
      return;
    }
    try {
      await precacheImage(provider, context, onError: (_, _) {});
    } finally {
      _prefetching.remove(provider);
    }
  }

  void _clearPreload() {
    _preloadTimer?.cancel();
    _queued = null;
  }

  @override
  void didUpdateWidget(covariant JmsImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = oldWidget.image != widget.image;
    if (changed ||
        oldWidget.decodeHeight != widget.decodeHeight ||
        oldWidget.cachedImage != widget.cachedImage ||
        oldWidget.blurOnly != widget.blurOnly) {
      _resizeTimer?.cancel();
      _requestSize = _pendingSize = null;
      _display = null;
      _clearPreload();
      _fade?.reset();
    } else if (oldWidget.fit != widget.fit) {
      _display = null;
      _clearPreload();
    } else if (oldWidget.preload != widget.preload) {
      _clearPreload();
    }
  }

  @override
  void dispose() {
    _resizeTimer?.cancel();
    _clearPreload();
    _fade?.dispose();
    super.dispose();
  }

  ImageRequestSize _resolveRequestSize(ImageRequestSize measured) {
    final current = _requestSize;
    if (current == null) return _requestSize = measured;
    final target = current.shouldReplaceWith(measured) ? measured : null;
    if (target != _pendingSize) {
      _pendingSize = target;
      _resizeTimer?.cancel();
      if (target != null) {
        _resizeTimer = Timer(const Duration(milliseconds: 300), () {
          if (!mounted) return;
          setState(() {
            _requestSize = target;
            _pendingSize = null;
            _display = null;
            _clearPreload();
          });
        });
      }
    }
    return current;
  }

  ImageProvider _imageProvider(ImageData image, ImageRequestSize size) {
    final decodeHeight = widget.decodeHeight;
    if (decodeHeight != null) {
      return ResizeImage(image.imageProvider, policy: ResizeImagePolicy.fit, height: decodeHeight);
    }
    return image.sizedImageProvider(size, widget.fit);
  }

  ImageProvider _visibleImage(ImageData image, BoxConstraints constraints, bool allowPreload) {
    if (!widget.cachedImage) return image.nonCachedImageProvider;
    final size = widget.decodeHeight != null
        ? const ImageRequestSize()
        : _resolveRequestSize(ImageRequestSize.fromConstraints(context, constraints));
    final current = _display ??= _imageProvider(image, size);
    final next = widget.preload;
    if (allowPreload && _queued == null && next != null && next != image && next.path.isNotEmpty) {
      final provider = _queued = _imageProvider(next, size);
      _preloadTimer = Timer(InterfaceMotion.feedback, () => unawaited(_precache(provider)));
    }
    return current;
  }

  @override
  Widget build(BuildContext context) {
    final newImage = widget.image;
    if (newImage == null) return widget.placeHolder ?? Container();
    final blur =
        newImage.hash.isNotEmpty &&
        (widget.blurOnly ||
            !widget.disableBlur && ref.watch(clientSettingsProvider.select((value) => value.blurPlaceHolders)));
    final lowResource = ref.watch(lowResourceModeProvider);
    final allowPreload = widget.preload != null && !lowResource && TickerMode.valuesOf(context).enabled;
    if (!allowPreload && _queued != null) _clearPreload();
    final fade = widget.frameBuilder == null && !lowResource && !MediaQuery.disableAnimationsOf(context);
    // A preference change can arrive while a decoded image is fading in.
    // Finish it once so restoring motion cannot flash the existing image.
    if (!fade && _fade?.isAnimating == true) _fade!.value = 1;
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        key: ValueKey(newImage),
        fit: widget.stackFit,
        children: [
          if (blur)
            Image(
              image: BlurHashImage(newImage.hash, decodingHeight: 16, decodingWidth: 16),
              errorBuilder: (_, _, _) => widget.placeHolder ?? const SizedBox.shrink(),
              fit: widget.blurFit ?? widget.fit,
              height: 16,
            ),
          if (!widget.blurOnly)
            Image(
              image: _visibleImage(newImage, constraints, allowPreload),
              fit: widget.fit,
              alignment: widget.alignment ?? Alignment.center,
              gaplessPlayback: true,
              errorBuilder: widget.imageErrorBuilder ?? (_, _, _) => widget.placeHolder ?? const SizedBox.shrink(),
              frameBuilder: widget.frameBuilder ?? (fade ? _fadeIn : null),
              opacity: fade ? _fadeCurve : null,
            ),
        ],
      ),
    );
  }

  Widget _fadeIn(BuildContext context, Widget child, int? frame, bool wasSynchronouslyLoaded) {
    final fade = _fade;
    if (frame != null && fade != null && fade.isDismissed) {
      if (wasSynchronouslyLoaded) {
        fade.value = 1;
      } else {
        fade.forward();
      }
    }
    return child;
  }
}
