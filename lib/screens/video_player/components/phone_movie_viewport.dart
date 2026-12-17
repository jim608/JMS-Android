import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'package:jms/widgets/shared/ambient_geometry.dart';
import 'package:jms/widgets/shared/ambient_matte.dart';

/// Enlarge only into free space around a contained video. The raw texture
/// stays inside the measurement boundary, so zoom never feeds back into
/// black bar detection. Captions drawn separately by Flutter stay outside.
class PhoneMovieViewport extends StatefulWidget {
  const PhoneMovieViewport({
    super.key,
    this.cinema = false,
    required this.enabled,
    required this.playing,
    required this.source,
    required this.child,
  });

  final bool enabled;
  final bool cinema;
  final bool playing;
  final Object source;
  final Widget child;

  @override
  State<PhoneMovieViewport> createState() => _PhoneMovieViewportState();
}

class _PhoneMovieViewportState extends State<PhoneMovieViewport>
    with WidgetsBindingObserver {
  final _raw = GlobalKey();
  Timer? _timer;
  bool _foreground = true;
  bool _probing = false;
  int _generation = 0;
  Size? _viewport;
  Rect? _texture;
  AmbientMatte? _candidate;
  Rect? _picture;
  Rect? _safePicture;

  bool get _running =>
      mounted && widget.enabled && widget.playing && _foreground;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _schedule();
  }

  @override
  void didUpdateWidget(PhoneMovieViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed =
        !identical(widget.source, oldWidget.source) ||
        widget.enabled != oldWidget.enabled || widget.cinema != oldWidget.cinema;
    if (changed || widget.playing != oldWidget.playing) {
      if (changed) _clear();
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _clear() {
    _safePicture = null;
    _picture = null;
    _candidate = null;
    _viewport = null;
    _texture = null;
  }

  void _schedule([Duration delay = Duration.zero]) {
    _timer?.cancel();
    final generation = ++_generation;
    if (!_running || _probing) return;
    _timer = Timer(delay, () {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_running && generation == _generation) _probe(generation);
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  Future<void> _probe(int generation) async {
    _probing = true;
    var delay = const Duration(seconds: 2);
    ui.Image? image;
    try {
      final boundary = _raw.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary ||
          !boundary.hasSize ||
          boundary.size.isEmpty) {
        return;
      }
      final viewport = boundary.size;
      final texture = ambientVideoRect(boundary);
      if (viewport != _viewport || texture != _texture) {
        setState(_clear);
        _viewport = viewport;
        _texture = texture;
      }
      if (texture == null) {
        delay = const Duration(milliseconds: 400);
        return;
      }
      if (viewport.width <= viewport.height ||
          (!widget.cinema && viewport.width - texture.width < 2)) {
        return;
      }

      // Bounded independently of video resolution and ambient-light settings.
      final scale = math.min(320 / viewport.width, 144 / viewport.height);
      image = await boundary.toImage(pixelRatio: scale);
      if (!_running || generation != _generation) return;
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (pixels == null ||
          !_running ||
          generation != _generation ||
          !boundary.attached ||
          !boundary.hasSize ||
          boundary.size != viewport ||
          ambientVideoRect(boundary) != texture) {
        return;
      }
      final crop = Rect.fromLTRB(
        texture.left * scale,
        texture.top * scale,
        texture.right * scale,
        texture.bottom * scale,
      );
      if (crop.width < 24 || crop.height < 24) return;
      final bars = AmbientMatte.detect(pixels, image.width, crop);
      if (bars == null || bars.vertical == 0) {
        _candidate = null;
        if (_safePicture != null) {
          // An all-black transition is inconclusive. Only release a locked
          // fit when actual picture returns to one of the outer bands.
          final x0 = crop.left.round();
          final y0 = crop.top.round();
          var lit = 0;
          for (final y in [y0 + 1, crop.bottom.round() - 2]) {
            for (var i = 1; i < 10; i++) {
              final x = x0 + (crop.width * i / 10).floor();
              final o = (y * image.width + x) * 4;
              if (pixels.getUint8(o) +
                      pixels.getUint8(o + 1) +
                      pixels.getUint8(o + 2) >
                  100) {
                lit++;
              }
            }
          }
          if (lit >= 6) setState(_clear);
        }
        return;
      }
      final previous = _candidate;
      _candidate = bars;
      if (previous == null ||
          (previous.vertical - bars.vertical).abs() * crop.height > 1.1) {
        delay = const Duration(milliseconds: 250);
        return;
      }
      // Keep space for native text once seen, rather than zooming back and
      // forth as each cue appears. Never crop a wider picture to fill height.
      final safe = Rect.fromLTRB(
        texture.left,
        texture.top +
            texture.height * math.min(previous.clearTop, bars.clearTop),
        texture.right,
        texture.bottom -
            texture.height * math.min(previous.clearBottom, bars.clearBottom),
      );
      final picture = bars.content(texture);
      final aspectChanged =
          _picture == null || (_picture!.top - picture.top).abs() * scale > 1.1;
      final next = aspectChanged ? safe : _safePicture!.expandToInclude(safe);
      if (next != _safePicture || aspectChanged) {
        setState(() {
          _safePicture = next;
          if (aspectChanged) _picture = picture;
        });
      }
      // Check more frequently until the first overlapping cue is seen.
      delay = next == picture
          ? const Duration(milliseconds: 400)
          : const Duration(seconds: 1);
    } on Exception {
      // Unavailable/protected video remains at the normal contain fit.
      if (_running && generation == _generation && _safePicture != null) {
        setState(_clear);
      }
    } finally {
      image?.dispose();
      _probing = false;
      if (_running) {
        _schedule(generation == _generation ? delay : Duration.zero);
      }
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final full = Offset.zero & size;
      final safe = _safePicture;
      var target = full;
      if (widget.enabled &&
          size == _viewport &&
          safe != null &&
          !safe.isEmpty) {
        final scale = math.min(
          widget.cinema ? 1.35 : size.width / safe.width,
          size.height / safe.height,
        );
        if (scale > 1) {
          target = (full.center - safe.center * scale) & (size * scale);
        }
      }
      return ClipRect(
        child: TweenAnimationBuilder<Rect?>(
          tween: RectTween(begin: full, end: target),
          duration: target == full
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: MoviePictureBoundary(
            key: _raw,
            picture: target == full ? null : _picture,
            child: widget.child,
          ),
          builder: (context, value, child) => Transform.translate(
            offset: value!.topLeft,
            child: Transform.scale(
              scale: size.width > 0 ? value.width / size.width : 1,
              alignment: Alignment.topLeft,
              child: child,
            ),
          ),
        ),
      );
    },
  );
}
