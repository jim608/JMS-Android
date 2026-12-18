import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:flutter_blurhash/flutter_blurhash.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/images_models.dart';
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
  late final AnimationController _fade = AnimationController(vsync: this, duration: InterfaceMotion.transition);
  late final Animation<double> _fadeCurve = CurvedAnimation(parent: _fade, curve: Curves.easeIn);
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

  @override
  void didUpdateWidget(covariant JmsImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image?.key != widget.image?.key ||
        oldWidget.preload?.key != widget.preload?.key ||
        oldWidget.cachedImage != widget.cachedImage ||
        oldWidget.blurOnly != widget.blurOnly) {
      _preloadTimer?.cancel();
      _queued = null;
    }
    if (oldWidget.image?.key != widget.image?.key) {
      _resizeTimer?.cancel();
      _requestSize = null;
      _pendingSize = null;
      _fade.value = 0;
    }
  }

  @override
  void dispose() {
    _resizeTimer?.cancel();
    _preloadTimer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  ImageRequestSize _resolveRequestSize(ImageRequestSize measured) {
    final current = _requestSize;
    if (current == null) return _requestSize = measured;
    if (!current.covers(measured) && _pendingSize?.covers(measured) != true) {
      _pendingSize = measured;
      _resizeTimer?.cancel();
      _resizeTimer = Timer(const Duration(milliseconds: 300), () {
        if (!mounted) return;
        setState(() => _requestSize = current.merge(measured));
        _pendingSize = null;
      });
    }
    return current;
  }

  ImageProvider _imageProvider(ImageData image, BoxConstraints constraints) {
    if (!widget.cachedImage) return image.nonCachedImageProvider;
    final decodeHeight = widget.decodeHeight;
    if (decodeHeight != null) {
      return ResizeImage(image.imageProvider, policy: ResizeImagePolicy.fit, height: decodeHeight);
    }
    final requestSize = _resolveRequestSize(ImageRequestSize.fromConstraints(context, constraints));
    return image.sizedImageProvider(requestSize, widget.fit);
  }

  ImageProvider _visibleImage(ImageData image, BoxConstraints constraints) {
    final current = _imageProvider(image, constraints);
    final next = widget.preload;
    final provider = next == null || !widget.cachedImage || next.key == image.key || next.path.isEmpty
        ? null
        : _imageProvider(next, constraints);
    if (provider != _queued) {
      _queued = provider;
      _preloadTimer?.cancel();
      // Wait for rapid navigation to settle. Reuse the rendering provider's
      // exact pixel budget and cache key instead of retaining a second bitmap.
      if (provider != null) {
        _preloadTimer = Timer(InterfaceMotion.feedback, () {
          unawaited(_precache(provider));
        });
      }
    }
    return current;
  }

  @override
  Widget build(BuildContext context) {
    final useBluredPlaceHolder = ref.watch(clientSettingsProvider.select((value) => value.blurPlaceHolders));
    final newImage = widget.image;

    if (newImage == null) {
      _preloadTimer?.cancel();
      _queued = null;
      return widget.placeHolder ?? Container();
    }
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        key: Key(newImage.key),
        fit: widget.stackFit,
        children: [
          if (!widget.disableBlur && useBluredPlaceHolder && newImage.hash.isNotEmpty ||
              widget.blurOnly && newImage.hash.isNotEmpty)
            Image(
              image: BlurHashImage(
                newImage.hash,
                decodingHeight: 16,
                decodingWidth: 16,
              ),
              fit: widget.blurFit ?? widget.fit,
              height: 16,
            ),
          if (!widget.blurOnly)
            Image(
              image: _visibleImage(newImage, constraints),
              fit: widget.fit,
              alignment: widget.alignment ?? Alignment.center,
              gaplessPlayback: true,
              errorBuilder: widget.imageErrorBuilder,
              frameBuilder: widget.frameBuilder ?? _fadeIn,
              opacity: widget.frameBuilder == null ? _fadeCurve : null,
            ),
        ],
      ),
    );
  }

  Widget _fadeIn(BuildContext context, Widget child, int? frame, bool wasSynchronouslyLoaded) {
    if (frame != null && _fade.isDismissed) {
      if (wasSynchronouslyLoaded || MediaQuery.disableAnimationsOf(context)) {
        _fade.value = 1;
      } else {
        _fade.forward();
      }
    }
    return child;
  }
}
