import 'dart:math' as math;
import 'dart:async';
import 'dart:developer' as developer;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/widgets/shared/ambient_geometry.dart';
import 'package:jms/widgets/shared/ambient_matte.dart';

enum AmbientComposition { direct, previous, legacy }

bool _hasAmbientSpace(Rect video, Size viewport, bool topBottom) =>
    video.left > 0 || video.right < viewport.width ||
    (topBottom && (video.top > 0 || video.bottom < viewport.height));

class AmbientBlurDiagnostics {
  @visibleForTesting
  Future<void> Function()? beforeCapture;
  bool _enabled = false;
  bool get enabled => _enabled;
  set enabled(bool value) {
    _enabled = value;
    if (!value) clearPreview();
  }

  final preview = ValueNotifier<AmbientSamplePreview?>(null);
  DateTime? capturedAt;
  String source = 'unknown';
  String sampleStatus = 'not sampled';
  String contentChange = 'unknown';
  int? _lastSignature;
  bool inspecting = false;
  double backgroundFraction = 0;
  Rect? videoRect;
  Size? viewport;

  void clearPreview() {
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => clearPreview());
      return;
    }
    final previous = preview.value;
    preview.value = null;
    if (previous != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => previous.image.dispose());
    }
  }

  Future<void> inspect(ui.Image image, Rect crop, bool Function() valid,
      {ByteData? pixels}) async {
    if (!enabled || inspecting) return;
    inspecting = true;
    final ownedImage = image.clone();
    final sampledAt = DateTime.now();
    var published = false;
    try {
      final bytes = pixels ??
          await ownedImage.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (!enabled || !valid() || bytes == null) return;
      var totalAlpha = 0;
      var brightest = 0;
      var signature = 0;
      var count = 0;
      final step =
          math.max(1, (math.sqrt(crop.width * crop.height / 1024)).ceil());
      for (var vertical = crop.top.ceil();
          vertical < crop.bottom.floor();
          vertical += step) {
        for (var horizontal = crop.left.ceil();
            horizontal < crop.right.floor();
            horizontal += step) {
          final offset = (vertical * ownedImage.width + horizontal) * 4;
          final red = bytes.getUint8(offset);
          final green = bytes.getUint8(offset + 1);
          final blue = bytes.getUint8(offset + 2);
          final alpha = bytes.getUint8(offset + 3);
          totalAlpha += alpha;
          brightest = math.max(brightest, math.max(red, math.max(green, blue)));
          signature =
              (signature * 31 + red + green * 256 + blue * 65536 + alpha) &
                  0x7fffffff;
          count++;
        }
      }
      sampleStatus = count == 0
          ? 'empty crop'
          : totalAlpha < count * 8
              ? 'transparent / no visible pixels'
              : brightest < 12
                  ? 'dark / black (not automatically a capture failure)'
                  : 'visible color';
      contentChange = _lastSignature == null
          ? 'first sample'
          : _lastSignature == signature
              ? 'unchanged (may be a static scene)'
              : 'changed';
      _lastSignature = signature;
      final previous = preview.value;
      preview.value = AmbientSamplePreview(ownedImage, crop, sampledAt);
      published = true;
      if (previous != null) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => previous.image.dispose());
      }
    } catch (_) {
      if (enabled && valid()) sampleStatus = 'preview unavailable';
    } finally {
      if (!published) ownedImage.dispose();
      inspecting = false;
    }
  }

  bool running = false;
  bool inFlight = false;
  int captures = 0;
  int failures = 0;
  int allocated = 0;
  int released = 0;
  int retainedBytes = 0;
  int peakImageBytes = 0;
  int? captureMicros;
  int? blurMicros;
  String size = 'unknown';
}

class AmbientSamplePreview {
  final ui.Image image;
  final Rect crop;
  final DateTime capturedAt;
  const AmbientSamplePreview(this.image, this.crop, this.capturedAt);
}

class AmbientBlur extends StatefulWidget {
  final Widget child;
  final double sigmaX;
  final double sigmaY;
  final AmbientWork work;
  final double downscaleFactor;
  final double opacity;
  final double spread;
  final Color vignetteColor;
  final bool enabled;
  final bool playing;
  final bool topBottom;
  final Object? frameSource;
  final Future<ui.Image?> Function(double maxDimension)? captureFrame;
  final AmbientComposition composition;
  final AmbientBlurDiagnostics? diagnostics;

  final double vignetteCornerRadius;
  final double vignetteFeather;
  final double vignetteMargin;

  const AmbientBlur({
    super.key,
    required this.child,
    this.sigmaX = 64.0,
    this.sigmaY = 64.0,
    this.work = AmbientWork.normal,
    this.downscaleFactor = 4.0,
    this.opacity = 0.80,
    this.spread = 0.90,
    this.vignetteColor = Colors.black,
    this.vignetteCornerRadius = 64.0,
    this.vignetteFeather = 128,
    this.vignetteMargin = 0,
    bool enabled = true,
    this.playing = true,
    this.topBottom = true,
    this.frameSource,
    this.captureFrame,
    this.composition = AmbientComposition.direct,
    this.diagnostics,
  })  : enabled = enabled && work != AmbientWork.suspended,
        assert(downscaleFactor > 0),
        assert(opacity >= 0 && opacity <= 1),
        assert(spread >= 0 && spread <= 1);

  @override
  State<AmbientBlur> createState() => _AmbientBlurState();
}

class _AmbientBlurState extends State<AmbientBlur>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _blendController;
  late final Ticker _presentationTicker;
  final GlobalKey _boundaryKey = GlobalKey();

  ui.Image? _oldImage;
  ui.Image? _currentImage;
  bool _isCapturing = false;
  Duration? _lastSynchronizedCapture;
  bool _waitingForSpace = false;
  Timer? _spaceCheck;

  bool _active = true;
  int _generation = 0;
  Rect? _videoRect;
  Size? _viewport;
  AmbientMatte? _matte;
  Duration? _lastMatteProbe;
  bool _blankSample = false;
  bool get _running => mounted && _active && widget.enabled && widget.playing;

  bool _hidden(AmbientBlur value) =>
      value.composition == AmbientComposition.direct &&
      (value.opacity == 0 || value.spread == 0) &&
      value.diagnostics?.enabled != true;

  void _onPresentationFrame(Duration elapsed) {
    if (!_running || _isCapturing) return;
    final last = _lastSynchronizedCapture;
    if (last != null && elapsed - last < widget.work.sampleInterval) return;
    final generation = _generation;
    // Wait for the video to paint. A source change during build invalidates this tick.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_running || generation != _generation) return;
      _lastSynchronizedCapture = elapsed;
      _captureAndBlur();
    });
  }

  static void _disposeImage(ui.Image? image, AmbientBlurDiagnostics? meter) {
    if (image == null) return;
    image.dispose();
    meter?.released++;
  }

  void _releaseFrames() {
    _matte = null;
    _lastMatteProbe = null;
    _releaseImages();
  }

  void _releaseImages() {
    _blankSample = false;
    final images = {_oldImage, _currentImage}.nonNulls.toList();
    _oldImage = null;
    _currentImage = null;
    final diagnostics = widget.diagnostics;
    diagnostics?.retainedBytes = 0;
    diagnostics?.clearPreview();
    if (images.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final image in images) {
        _disposeImage(image, diagnostics);
      }
    });
  }

  void _startSampling() {
    _spaceCheck?.cancel();
    _spaceCheck = null;
    if (!_running || _presentationTicker.isActive) return;
    _lastSynchronizedCapture = null;
    _presentationTicker.start();
  }

  /// No pixels are visible, so there is nothing to animate. The picture can
  /// still change its encoded bars mid-stream without a layout notification.
  void _waitForSpace() {
    widget.diagnostics?.running = false;
    _blendController.stop();
    _presentationTicker.stop();
    _spaceCheck?.cancel();
    _spaceCheck = null;
    if (widget.opacity == 0 || widget.spread == 0) return;
    _spaceCheck = Timer(const Duration(milliseconds: 500), _startSampling);
  }

  void _updateActivity({bool release = false}) {
    _generation++;
    _waitingForSpace = false;
    _lastMatteProbe = null;
    widget.diagnostics?.running = _running;
    _blendController.stop();
    _presentationTicker.stop();
    if (release) _releaseFrames();
    _startSampling();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _active = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _blendController = AnimationController(
      vsync: this,
      duration: widget.work.sampleInterval,
    );
    _presentationTicker = createTicker(_onPresentationFrame);

    _updateActivity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    setState(() => _updateActivity(release: !_active));
  }

  @override
  void didUpdateWidget(covariant AmbientBlur oldWidget) {
    super.didUpdateWidget(oldWidget);
    final captureModeChanged =
        (oldWidget.captureFrame == null) != (widget.captureFrame == null);
    if (_hidden(oldWidget) != _hidden(widget) ||
        oldWidget.enabled != widget.enabled ||
        oldWidget.playing != widget.playing ||
        oldWidget.composition != widget.composition ||
        !identical(oldWidget.frameSource, widget.frameSource) ||
        captureModeChanged) {
      _updateActivity(
          release: _hidden(widget) || !widget.enabled ||
              oldWidget.composition != widget.composition ||
              !identical(oldWidget.frameSource, widget.frameSource) ||
              captureModeChanged);
    }
    if (oldWidget.work != widget.work) {
      _blendController.duration = widget.work.sampleInterval;
      if (_blendController.isAnimating) {
        _blendController.forward();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _spaceCheck?.cancel();
    _presentationTicker.dispose();
    _blendController.dispose();
    for (final image in {_oldImage, _currentImage}.nonNulls) {
      _disposeImage(image, widget.diagnostics);
    }
    widget.diagnostics?.running = false;
    widget.diagnostics?.retainedBytes = 0;
    widget.diagnostics?.clearPreview();
    super.dispose();
  }

  Future<void> _captureAndBlur() async {
    if (!_running || _isCapturing) return;
    // A fallback boundary may have no detectable video rectangle. A zero
    // intensity or spread still makes the direct effect completely invisible.
    if (_hidden(widget)) {
      _waitingForSpace = true;
      if (_currentImage != null || _oldImage != null) setState(_releaseFrames);
      _waitForSpace();
      return;
    }
    _isCapturing = true;
    final diagnostics = widget.diagnostics;
    diagnostics?.running = true;
    diagnostics?.inFlight = true;
    final stopwatch =
        diagnostics?.enabled == true ? (Stopwatch()..start()) : null;
    final timeline = diagnostics?.enabled == true
        ? (developer.TimelineTask()..start('JMS ambient capture'))
        : null;
    final generation = _generation;

    final externalCapture = widget.captureFrame;
    ui.Image? unblurredImage;
    ui.Image? blurredImage;
    ui.Picture? picture;

    try {
      final captureGate = diagnostics?.beforeCapture;
      if (captureGate != null) await captureGate();
      if (!_running || generation != _generation) return;
      final boundary = _boundaryKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null || !boundary.hasSize) return;

      final pixelRatio = MediaQuery.of(context).devicePixelRatio;
      if (boundary.size.isEmpty) return;
      final geometry = ambientVideoGeometry(boundary);
      final visibleVideo = geometry?.texture;
      if (externalCapture != null && visibleVideo == null) {
        if (_currentImage != null || _oldImage != null) {
          setState(_releaseFrames);
        }
        return;
      }
      final videoRect = visibleVideo ?? Offset.zero & boundary.size;
      final viewport = boundary.size;
      final sameGeometry = visibleVideo == _videoRect && viewport == _viewport;
      final fittedPicture = geometry?.picture;
      var matte = fittedPicture != null
          ? AmbientMatte.visible(videoRect, fittedPicture)
          : sameGeometry ? _matte : null;
      final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
      final lastProbe = _lastMatteProbe;
      // Android may receive a 16:9 texture containing a wider movie. Even a
      // full texture needs a periodic thumbnail check for new encoded bars.
      final stabilizeTexture = !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.windows) &&
          externalCapture == null &&
          visibleVideo != null &&
          widget.composition == AmbientComposition.direct;
      final probe = stabilizeTexture &&
          defaultTargetPlatform == TargetPlatform.android &&
          fittedPicture == null &&
          (lastProbe == null ||
              now - lastProbe >= const Duration(milliseconds: 500));
      final canSkip = widget.composition == AmbientComposition.direct &&
          diagnostics?.enabled != true && visibleVideo != null;
      bool skipHiddenFrame() {
        final picture = matte?.content(videoRect) ?? videoRect;
        if (diagnostics != null) {
          diagnostics.videoRect = picture;
          diagnostics.viewport = viewport;
          diagnostics.backgroundFraction = visibleVideo == null
              ? -1
              : 1 - picture.width * picture.height / (viewport.width * viewport.height);
        }
        if (!canSkip || (widget.opacity != 0 && widget.spread != 0 &&
            _hasAmbientSpace(picture, viewport, widget.topBottom))) {
          return false;
        }
        // Retain the probed geometry for a quick edge toggle, never old light.
        _waitingForSpace = true;
        _videoRect = visibleVideo;
        _viewport = viewport;
        _matte = matte;
        if (_currentImage != null || _oldImage != null) setState(_releaseImages);
        return true;
      }

      if (diagnostics != null) {
        diagnostics.source = externalCapture != null
            ? 'web video frame'
            : visibleVideo == null
                ? 'boundary (texture not identified)'
                : 'visible video texture';
      }
      if ((!probe || widget.opacity == 0 || widget.spread == 0) && skipHiddenFrame()) return;
      var renderScale = math.min(
        pixelRatio / widget.downscaleFactor,
        widget.work.captureDimension / boundary.size.longestSide,
      );

      unblurredImage = externalCapture == null
          ? await boundary.toImage(pixelRatio: renderScale)
          : await externalCapture(widget.work.captureDimension);
      if (unblurredImage == null) {
        diagnostics?.failures++;
        if (_running &&
            generation == _generation &&
            (_currentImage != null || _oldImage != null)) {
          setState(_releaseFrames);
        }
        return;
      }
      diagnostics?.allocated++;
      diagnostics?.captureMicros = stopwatch?.elapsedMicroseconds;
      timeline?.instant('capture complete');
      stopwatch?.reset();
      if (!_running || generation != _generation) return;
      final rawBounds = Rect.fromLTWH(0, 0, unblurredImage.width.toDouble(),
          unblurredImage.height.toDouble());
      if (externalCapture != null) {
        renderScale = unblurredImage.width / videoRect.width;
      }
      final textureCrop = externalCapture != null
          ? rawBounds
          : Rect.fromLTRB(
                  videoRect.left * renderScale,
                  videoRect.top * renderScale,
                  videoRect.right * renderScale,
                  videoRect.bottom * renderScale)
              .intersect(rawBounds);
      final previous = sameGeometry && stabilizeTexture ? _currentImage : null;
      ByteData? pixels;
      if (probe || previous != null) {
        try {
          pixels = await unblurredImage.toByteData(
              format: ui.ImageByteFormat.rawRgba);
        } catch (_) {
          // A surface that disallows readback still supports the outer glow.
        }
        if (!_running || generation != _generation) return;
        // A single empty decoder snapshot must not extinguish the halo or
        // discard the detected bars. A real fade to black still follows.
        final blank = previous != null && pixels != null &&
            _isBlankTexture(pixels, unblurredImage.width, textureCrop);
        final hold = blank && !_blankSample;
        _blankSample = blank;
        if (hold) return;
        if (probe) {
          if (pixels != null && !blank) {
            matte = AmbientMatte.detect(pixels, unblurredImage.width, textureCrop);
          }
          _lastMatteProbe = now;
          if (skipHiddenFrame()) return;
        }
      }
      final contentCrop = matte?.content(textureCrop) ?? textureCrop;
      final crop = widget.composition == AmbientComposition.direct
          ? contentCrop
          : rawBounds;
      final width = crop.width.ceil().clamp(1, unblurredImage.width);
      final height = crop.height.ceil().clamp(1, unblurredImage.height);

      final scaledSigmaX = widget.sigmaX * renderScale;
      final scaledSigmaY = widget.sigmaY * renderScale;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: scaledSigmaX,
          sigmaY: scaledSigmaY,
          tileMode: ui.TileMode.clamp,
        );

      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()));
      // The crossfade weights assume opaque thumbnails. Blur can leave the
      // side pixels translucent, so identical frames would brighten as they
      // overlap. Flatten only the halo, before both blending steps.
      if (stabilizeTexture) {
        canvas.drawColor(Colors.black, BlendMode.src);
      }
      canvas.drawImageRect(unblurredImage, crop,
          Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), paint);
      // Smooth rapid luminance changes in the small halo texture only.
      // The video itself and the first sample of a new source stay untouched.
      if (previous != null) {
        canvas.drawImageRect(
          previous,
          Rect.fromLTWH(0, 0, previous.width.toDouble(), previous.height.toDouble()),
          Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
          Paint()..color = Colors.white.withValues(alpha: widget.work == AmbientWork.reduced ? .5 : .6),
        );
      }
      canvas.restore();
      picture = recorder.endRecording();

      blurredImage = await picture.toImage(
        width,
        height,
      );
      diagnostics?.allocated++;
      if (diagnostics != null) {
        diagnostics.blurMicros = stopwatch?.elapsedMicroseconds;
        diagnostics.size = '${blurredImage.width} × ${blurredImage.height}';
        diagnostics.peakImageBytes = math.max(
          diagnostics.peakImageBytes,
          diagnostics.retainedBytes +
              unblurredImage.width * unblurredImage.height * 8,
        );
      }

      if (!_running || generation != _generation) return;

      setState(() {
        final oldToDispose = _oldImage;

        _oldImage = _currentImage;
        _currentImage = blurredImage;
        _videoRect = visibleVideo;
        _viewport = viewport;
        _matte = matte;
        _waitingForSpace = false;

        if (oldToDispose != null &&
            oldToDispose != _oldImage &&
            oldToDispose != _currentImage) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _disposeImage(oldToDispose, diagnostics);
          });
        }
      });
      diagnostics?.captures++;
      diagnostics?.capturedAt = DateTime.now();
      diagnostics?.retainedBytes = {_oldImage, _currentImage}
          .nonNulls
          .fold<int>(
              0, (total, image) => total + image.width * image.height * 4);
      blurredImage = null;
      _blendController.forward(from: 0.0);
      if (diagnostics?.enabled == true) {
        unawaited(diagnostics!.inspect(unblurredImage, contentCrop,
            () => _running && generation == _generation, pixels: pixels));
      }
    } catch (_) {
      diagnostics?.failures++;
      if (externalCapture != null &&
          _running &&
          generation == _generation &&
          (_currentImage != null || _oldImage != null)) {
        setState(_releaseFrames);
      }
    } finally {
      timeline?.finish();
      stopwatch?.stop();
      picture?.dispose();
      _disposeImage(blurredImage, diagnostics);
      _disposeImage(unblurredImage, diagnostics);
      _isCapturing = false;
      diagnostics?.inFlight = false;
      if (_running && generation == _generation && _waitingForSpace) _waitForSpace();
    }
  }

  static bool _isBlankTexture(ByteData pixels, int stride, Rect crop) {
    // Ignore the outermost border. Test the bounded thumbnail, never the
    // full-resolution video, and stop at the first visible color.
    for (var row = 0; row < 9; row++) {
      final y = (crop.top + crop.height * (row + .5) / 9).floor();
      for (var column = 0; column < 16; column++) {
        final x = (crop.left + crop.width * (column + .5) / 16).floor();
        final offset = (y * stride + x) * 4;
        if (pixels.getUint8(offset) > 4 ||
            pixels.getUint8(offset + 1) > 4 ||
            pixels.getUint8(offset + 2) > 4) {
          return false;
        }
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // A resize or an edge control can make light visible before the next space check.
    if (_waitingForSpace && _running && !_hidden(widget)) {
      _startSampling();
    }
    final isReady = widget.enabled && _currentImage != null;

    return Stack(
      alignment: Alignment.center,
      children: [
        if (widget.composition == AmbientComposition.direct &&
            _videoRect != null)
          RepaintBoundary(key: _boundaryKey, child: widget.child),
        if (isReady && widget.composition != AmbientComposition.legacy)
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: AmbientFramePainter(
                  oldImage: _oldImage,
                  image: _currentImage!,
                  blend: _blendController,
                  opacity: widget.composition == AmbientComposition.previous
                      ? 0.5
                      : widget.opacity,
                  spread: widget.spread,
                  topBottom: widget.topBottom,
                  videoRect: widget.composition == AmbientComposition.direct
                      ? _videoRect
                      : null,
                  viewport: _viewport,
                  matte: _matte,
                  currentGeometry: widget.composition == AmbientComposition.direct && _videoRect != null
                      ? () {
                          final boundary = _boundaryKey.currentContext?.findRenderObject();
                          if (boundary is! RenderRepaintBoundary || !boundary.hasSize) return null;
                          final video = ambientVideoRect(boundary);
                          return video == null ? null : (video, boundary.size);
                        }
                      : null,
                  vignetteColor: widget.vignetteColor,
                ),
              ),
            ),
          ),
        if (isReady && widget.composition == AmbientComposition.legacy)
          Positioned.fill(
            child: Opacity(
              opacity: 0.5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_oldImage != null)
                    RawImage(
                      image: _oldImage,
                      fit: BoxFit.fill,
                    ),
                  if (_currentImage != null)
                    FadeTransition(
                      opacity: _oldImage == null
                          ? const AlwaysStoppedAnimation(1.0)
                          : _blendController,
                      child: RawImage(
                        image: _currentImage,
                        fit: BoxFit.fill,
                      ),
                    ),
                  if (widget.vignetteColor.a > 0)
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _RoundedRectVignettePainter(
                            color: widget.vignetteColor.withAlpha(125),
                            cornerRadius: widget.vignetteCornerRadius,
                            feather: widget.vignetteFeather,
                            margin: widget.vignetteMargin,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (widget.composition != AmbientComposition.direct ||
            _videoRect == null)
          RepaintBoundary(key: _boundaryKey, child: widget.child),
      ],
    );
  }
}

class AmbientFramePainter extends CustomPainter {
  final ui.Image? oldImage;
  final ui.Image image;
  final Animation<double> blend;
  final double opacity;
  final Color vignetteColor;
  final double spread;
  final Rect? videoRect;
  final Size? viewport;
  final AmbientMatte? matte;
  final bool topBottom;
  final (Rect, Size)? Function()? currentGeometry;

  AmbientFramePainter({
    required this.oldImage,
    required this.image,
    required this.blend,
    required this.opacity,
    required this.vignetteColor,
    this.spread = 0.9,
    this.videoRect,
    this.viewport,
    this.matte,
    this.topBottom = true,
    this.currentGeometry,
  }) : super(repaint: blend);

  @override
  void paint(Canvas canvas, Size size) {
    final fullBounds = Offset.zero & size;
    final geometry = currentGeometry?.call();
    if (currentGeometry != null && geometry == null) return;
    final sourceViewport = geometry?.$2 ?? viewport ?? size;
    final sourceVideo = geometry?.$1 ?? videoRect;
    final texture = sourceVideo == null
        ? null
        : Rect.fromLTRB(
            sourceVideo.left * size.width / sourceViewport.width,
            sourceVideo.top * size.height / sourceViewport.height,
            sourceVideo.right * size.width / sourceViewport.width,
            sourceVideo.bottom * size.height / sourceViewport.height);
    // A resize or texture replacement can repaint before the next capture.
    final sameGeometry = sourceVideo == videoRect && sourceViewport == viewport;
    final video = sameGeometry && texture != null
        ? matte?.content(texture) ?? texture
        : texture;
    if (video != null &&
        (spread == 0 || opacity == 0 || !_hasAmbientSpace(video, size, topBottom))) {
      return;
    }
    final destination =
        video == null ? fullBounds : ambientExtent(video, size, spread);
    final progress = oldImage == null ? 1.0 : blend.value;
    final currentAlpha = opacity * progress;
    final oldAlpha =
        currentAlpha == 1 ? 0.0 : opacity * (1 - progress) / (1 - currentAlpha);
    void draw(ui.Image frame, double alpha) {
      canvas.drawImageRect(
        frame,
        Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
        destination,
        Paint()
          ..color = Colors.white.withValues(alpha: alpha)
          ..filterQuality = FilterQuality.low,
      );
    }

    void drawFrames() {
      if (oldImage != null) draw(oldImage!, oldAlpha);
      draw(image, currentAlpha);
    }

    if (video != null && texture != null) {
      // Clip the centre only. Side fades still span the full height,
      // including corners of movies with encoded letterbox bars.
      if (!topBottom) {
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(video.left, 0, video.right, size.height),
            clipOp: ui.ClipOp.difference, doAntiAlias: false);
      }
      canvas.save();
      canvas.clipRect(texture, clipOp: ui.ClipOp.difference, doAntiAlias: false);
      drawFrames();
      canvas.restore();

      void fade(Rect rect, Alignment start, Alignment end) {
        if (rect.isEmpty) return;
        final gradient = LinearGradient(
          begin: start,
          end: end,
          colors: [Colors.black, Colors.transparent],
        ).createShader(rect);
        canvas.save();
        canvas.clipRect(texture, clipOp: ui.ClipOp.difference, doAntiAlias: false);
        canvas.drawRect(rect.inflate(1), Paint()..shader = gradient);
        canvas.restore();
        if (texture == video) return;
        final strip = rect.intersect(texture);
        if (strip.isEmpty) return;
        // Only the encoded strip needs an isolated alpha fade. Lighten
        // preserves bright native caption pixels even between captures.
        canvas.save();
        canvas.clipRect(strip, doAntiAlias: false);
        canvas.saveLayer(strip, Paint()..blendMode = BlendMode.lighten);
        drawFrames();
        canvas.drawRect(
            strip.inflate(1),
            Paint()
              ..shader = gradient
              ..blendMode = BlendMode.dstOut);
        canvas.restore();
        canvas.restore();
      }

      fade(
          Rect.fromLTRB(
              destination.left, destination.top, destination.right, video.top),
          Alignment.topCenter,
          Alignment.bottomCenter);
      fade(
          Rect.fromLTRB(destination.left, video.bottom, destination.right,
              destination.bottom),
          Alignment.bottomCenter,
          Alignment.topCenter);
      fade(
          Rect.fromLTRB(destination.left, destination.top, video.left,
              destination.bottom),
          Alignment.centerLeft,
          Alignment.centerRight);
      fade(
          Rect.fromLTRB(video.right, destination.top, destination.right,
              destination.bottom),
          Alignment.centerRight,
          Alignment.centerLeft);
      if (!topBottom) canvas.restore();
      return;
    }
    drawFrames();
    if (vignetteColor.a > 0) {
      canvas.drawRect(
        destination,
        Paint()
          ..shader = RadialGradient(
            colors: [
              vignetteColor.withValues(alpha: 0),
              vignetteColor.withValues(alpha: opacity * 0.49)
            ],
            stops: const [0.45, 1],
            radius: 0.9,
          ).createShader(destination),
      );
    }
  }

  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(covariant AmbientFramePainter oldDelegate) =>
      oldDelegate.topBottom != topBottom ||
      oldDelegate.currentGeometry != currentGeometry ||
      oldDelegate.oldImage != oldImage ||
      oldDelegate.image != image ||
      oldDelegate.opacity != opacity ||
      oldDelegate.spread != spread ||
      oldDelegate.videoRect != videoRect ||
      oldDelegate.viewport != viewport ||
      oldDelegate.matte != matte ||
      oldDelegate.vignetteColor != vignetteColor;
}

class _RoundedRectVignettePainter extends CustomPainter {
  final Color color;
  final double cornerRadius;
  final double feather;
  final double margin;

  _RoundedRectVignettePainter({
    required this.color,
    required this.cornerRadius,
    required this.feather,
    required this.margin,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();

    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height));

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    if (feather > 0) {
      paint.maskFilter = MaskFilter.blur(BlurStyle.normal, feather);
    }

    final insetRect = Rect.fromLTWH(
      margin + feather,
      margin + feather,
      size.width - 2 * (margin + feather),
      size.height - 2 * (margin + feather),
    );

    if (insetRect.width > 0 && insetRect.height > 0) {
      final safeRRect = RRect.fromRectAndRadius(
        insetRect,
        Radius.circular(cornerRadius),
      );

      final outerRect =
          Rect.fromLTWH(0, 0, size.width, size.height).inflate(feather * 3);
      final outerRRect = RRect.fromRectAndRadius(outerRect, Radius.zero);

      canvas.drawDRRect(outerRRect, safeRRect, paint);
    } else {
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), paint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RoundedRectVignettePainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.cornerRadius != cornerRadius ||
        oldDelegate.feather != feather ||
        oldDelegate.margin != margin;
  }
}
