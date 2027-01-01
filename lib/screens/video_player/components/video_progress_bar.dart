import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:jms/util/interface_motion.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/util/duration_extensions.dart';
import 'package:jms/screens/video_player/components/chapter_navigation_controls.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/widgets/gapped_container_shape.dart';
import 'package:jms/widgets/shared/jms_slider.dart';
import 'package:jms/widgets/shared/trick_play_image.dart';

class VideoProgressBar extends ConsumerStatefulWidget {
  final VoidCallback timerReset;
  final LayerLink? previewArea;
  final LayerLink? segmentCard;
  final Duration duration;
  final Duration position;
  final bool buffering;
  final Duration buffer;
  final Future<void> Function(Duration duration)? onPositionChanged;
  const VideoProgressBar({
    required this.timerReset,
    this.previewArea,
    this.segmentCard,
    this.onPositionChanged,
    required this.duration,
    required this.position,
    required this.buffering,
    required this.buffer,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ChapterProgressSliderState();
}

class _ChapterProgressSliderState extends ConsumerState<VideoProgressBar> {
  bool onHoverStart = false;
  bool onDragStart = false;
  double _chapterPosition = 0.0;
  static const double chapterCardWidth = 250;
  Duration currentDuration = Duration.zero;
  int _scrubVersion = 0;
  int? _dragPointer;
  bool _ignoreDragEnd = false;
  bool Function()? _dragCurrent;
  bool Function()? _resumeCurrent;
  Future<void> _scrubWork = Future<void>.value();

  void _queueScrub(Future<void> Function() operation) {
    _scrubWork = _scrubWork.then((_) => operation()).catchError(_reportScrubError);
  }

  void _reportScrubError(Object error, StackTrace stack) {
    if (!mounted) return;
    FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack, library: 'video progress bar'));
  }

  Future<void> _scrubPlaybackCommand(MediaControlsWrapper player, Future<void> Function() command) async {
    final result = command();
    // A local command also reports playback to Jellyfin after updating the player.
    if (player.syncPlayActive) {
      await result;
    } else {
      unawaited(result.catchError(_reportScrubError));
    }
  }

  bool Function() _captureScrub(MediaControlsWrapper player) {
    final playbackCurrent = player.captureProgressScrub();
    return () => mounted && identical(ref.read(videoPlayerProvider), player) && playbackCurrent();
  }

  void _startScrub(double value) {
    _scrubVersion++;
    _ignoreDragEnd = false;
    // Direction keys don't send pointer-down. Keep their tentative target
    // stable while the player reports its final pre-pause position.
    setState(() {
      currentDuration = Duration(milliseconds: value.toInt());
      onHoverStart = true;
      onDragStart = true;
    });
    final player = ref.read(videoPlayerProvider);
    final current = _captureScrub(player);
    _dragCurrent = current;
    if (_resumeCurrent?.call() == true || player.lastState?.playing != true) return;

    _resumeCurrent = current;
    _queueScrub(() async {
      if (current()) await _scrubPlaybackCommand(player, player.pause);
    });
  }

  void _finishScrub(Duration? position) {
    final seek = widget.onPositionChanged;
    final player = ref.read(videoPlayerProvider);
    final playbackCurrent = _dragCurrent ?? _captureScrub(player);
    _dragCurrent = null;
    final version = ++_scrubVersion;
    bool current() => version == _scrubVersion && playbackCurrent();

    if (position != null) currentDuration = position;
    widget.timerReset();
    setState(() {
      onHoverStart = false;
      onDragStart = false;
    });
    _queueScrub(() async {
      if (!current()) return;
      try {
        if (position != null && seek != null) await seek(position);
      } finally {
        if (current() && _resumeCurrent?.call() == true) {
          _resumeCurrent = null;
          await _scrubPlaybackCommand(player, player.play);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final chapters = widget.buffering
        ? const <Chapter>[]
        : ref.watch(chapterTimelineProvider(widget.duration)).chapters;
    final mediaSegments = ref.watch(playBackModel.select((model) => model?.mediaSegments));
    final isVisible = onDragStart || onHoverStart;
    final canSeek = _dragCurrent != null || (widget.onPositionChanged != null && widget.duration.inMilliseconds > 0);
    final position = onDragStart ? currentDuration : widget.position;
    final durationMs = math.max(0, widget.duration.inMilliseconds).toDouble();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (!width.isFinite || width < 1) return const SizedBox.shrink();
        final sliderHeight = SliderTheme.of(context).trackHeight ?? (constraints.maxHeight / 3);
        final colors = Theme.of(context).colorScheme;
        final bufferWidth = width * _fraction(widget.buffer, widget.duration);
        final bufferFraction = _fraction(position, widget.buffer);
        final bufferColor = colors.primary.withValues(alpha: 0.5);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            ExcludeFocus(
              excluding: !canSeek,
              child: IgnorePointer(
                ignoring: !canSeek,
                child: Align(
                  alignment: Alignment.center,
                  child: MouseRegion(
                    opaque: !widget.buffering,
                    onHover: (event) => _updateSliderPosition(event.localPosition.dx, width, hover: true),
                    onExit: (event) {
                      setState(() {
                        onHoverStart = false;
                      });
                    },
                    child: Listener(
                      onPointerDown: (event) {
                        if (_dragPointer != null) return;
                        _dragPointer = event.pointer;
                        _ignoreDragEnd = false;
                        _updateSliderPosition(event.localPosition.dx, width, drag: true);
                      },
                      onPointerMove: (event) {
                        if (_dragPointer == event.pointer) {
                          _updateSliderPosition(event.localPosition.dx, width);
                        }
                      },
                      onPointerUp: (event) {
                        if (_dragPointer != event.pointer) return;
                        _dragPointer = null;
                        setState(() => onDragStart = false);
                      },
                      onPointerCancel: (event) {
                        if (_dragPointer != event.pointer) return;
                        _dragPointer = null;
                        // A recognizer can still report drag-end for this cancel.
                        _ignoreDragEnd = true;
                        _finishScrub(null);
                      },
                      child: Opacity(
                        opacity: widget.buffering ? 0 : 1.0,
                        child: JmsSlider(
                          min: 0.0,
                          max: math.max(1.0, durationMs),
                          animation: Duration.zero,
                          inactiveTrackColor: Colors.white24,
                          thumbWidth: 10.0,
                          showThumb: false,
                          value: position.inMilliseconds.toDouble().clamp(0.0, durationMs),
                          onChangeEnd: canSeek
                              ? (value) {
                                  if (!_ignoreDragEnd) {
                                    _finishScrub(durationMs > 0 ? Duration(milliseconds: value.toInt()) : null);
                                  }
                                }
                              : null,
                          onChangeStart: canSeek ? _startScrub : null,
                          onChanged: (e) {
                            setState(() {
                              currentDuration = Duration(milliseconds: e.toInt());
                              if (widget.duration.inMilliseconds > 0) {
                                _chapterPosition = constraints.maxWidth * e / widget.duration.inMilliseconds;
                              }
                            });
                            widget.timerReset.call();
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (!widget.buffering && bufferWidth > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: bufferWidth,
                      height: sliderHeight,
                      child: GappedContainerShape(
                        activeColor: bufferColor,
                        inActiveColor: bufferColor,
                        thumbPosition: bufferFraction,
                      ),
                    ),
                  ),
                ),
              ),
            if (chapters.isNotEmpty || mediaSegments?.segments.isNotEmpty == true)
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _TimelineMarks(
                        chapters,
                        mediaSegments,
                        widget.duration,
                        chapters.chapterIndexAt(widget.position),
                        sliderHeight,
                        colors.onPrimary,
                        colors.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                ),
              ),
            if (widget.buffering)
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(100),
                  child: LinearProgressIndicator(backgroundColor: Colors.transparent, minHeight: sliderHeight),
                ),
              ),
            if (!widget.buffering) ...[
              if (isVisible && canSeek) chapterCard(context, width, chapters),
              Positioned(
                left: width * _fraction(position, widget.duration),
                child: Transform.translate(
                  offset: Offset(-(constraints.maxHeight / 2), 0),
                  child: IgnorePointer(
                    child: SizedBox(
                      height: constraints.maxHeight,
                      width: constraints.maxHeight,
                      child: Center(
                        child: AnimatedScale(
                          duration: InterfaceMotion.of(context, quick: true),
                          curve: Curves.easeOutCubic,
                          scale: isVisible ? 1 : .75,
                          child: const SizedBox.square(
                            dimension: 16,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                boxShadow: [BoxShadow(blurRadius: 4, color: Colors.black26)],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget chapterCard(BuildContext context, double barWidth, List<Chapter> chapters) {
    final area = widget.previewArea;
    final room = area?.leaderSize;
    final action = widget.segmentCard;
    final prompt = action?.leader == null ? null : action?.leaderSize;
    final lift = prompt == null ? 0.0 : prompt.height + 16;
    final margin = prompt == null ? 10.0 : 4.0;
    final height = room == null ? 350.0 : (room.height - lift - 2 * margin).clamp(1.0, 350.0);
    final current = chapters.chapterIndexAt(currentDuration);
    final chapter = current >= 0 ? chapters[current] : null;
    final trickPlay = ref.watch(playBackModel.select((model) => model?.trickPlay));
    final cardWidth = room == null
        ? math.min(barWidth, chapterCardWidth)
        : math.min(room.width, math.max(chapterCardWidth, MediaQuery.textScalerOf(context).scale(chapterCardWidth)));
    final calculatedPosition = area == null ? (_chapterPosition - cardWidth / 2).clamp(0.0, barWidth - cardWidth) : 0.0;
    final offsetDifference = _chapterPosition.clamp(0.0, barWidth) - calculatedPosition - cardWidth / 2;
    final style = Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold);
    final surface = Theme.of(context).colorScheme.surface;
    final fallback = chapter == null || (chapter.imageData == null && chapter.imageUrl.isEmpty)
        ? const SizedBox.shrink()
        : Image(
            image: ResizeImage.resizeIfNeeded(
              (cardWidth * MediaQuery.devicePixelRatioOf(context)).ceil(),
              null,
              chapter.imageProvider,
            ),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
    // Give the text its natural size first. Thumbnails can use whatever
    // remains, even on a short screen with large accessibility text.
    final hasImage = trickPlay?.hasPreview == true || fallback is Image;
    final gap = area != null && (!hasImage || height < 96) ? 0.0 : 8.0;
    final label = Container(
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: height < 96 ? 4 : 8),
      decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(8)),
      width: math.max(1.0, cardWidth - 16),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          if (chapter?.name.isNotEmpty == true)
            Text(chapter!.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: style),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(currentDuration.readAbleDuration, style: style),
          ),
        ],
      ),
    );
    Widget preview = SizedBox(
      height: height,
      width: cardWidth,
      child: Transform.translate(
        offset: Offset(0, -height - margin),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Flexible(
                child: InterfaceMotion.resize(
                  duration: InterfaceMotion.of(context, quick: true),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 250),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: trickPlay == null || !trickPlay.hasPreview
                          ? fallback
                          : AspectRatio(
                              aspectRatio: trickPlay.width / trickPlay.height,
                              child: TrickPlayImage(trickPlay, fallback: fallback, position: currentDuration),
                            ),
                    ),
                  ),
                ),
              ),
              SizedBox(height: gap),
              Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  if (area == null)
                    Transform.translate(
                      offset: Offset(offsetDifference, 10),
                      child: Transform.rotate(
                        angle: -math.pi / 4,
                        child: Container(
                          height: 30,
                          width: 30,
                          decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  if (area == null)
                    label
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: math.max(1.0, height - gap)),
                      child: FittedBox(fit: BoxFit.scaleDown, child: label),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (area != null) {
      preview = CompositedTransformFollower(
        link: area,
        offset: Offset(0, -lift),
        targetAnchor: Alignment.bottomCenter,
        followerAnchor: Alignment.topCenter,
        showWhenUnlinked: false,
        child: preview,
      );
    }
    return Positioned(
      left: calculatedPosition,
      child: IgnorePointer(child: preview),
    );
  }

  void _updateSliderPosition(double xPosition, double maxWidth, {bool drag = false, bool hover = false}) {
    if (widget.buffering || maxWidth <= 0 || !maxWidth.isFinite) return;
    setState(() {
      if (drag) onDragStart = true;
      if (hover) onHoverStart = true;
      _chapterPosition = xPosition.clamp(0.0, maxWidth);
      final value = _chapterPosition / maxWidth;
      currentDuration = Duration(milliseconds: (widget.duration.inMilliseconds * value).toInt());
    });
  }
}

double _fraction(Duration time, Duration duration) =>
    duration <= Duration.zero ? 0 : (time.inMicroseconds / duration.inMicroseconds).clamp(0.0, 1.0);

/// Markers share a layer and only need repainting at chapter boundaries,
/// layout or palette changes, and when the source metadata changes.
class _TimelineMarks extends CustomPainter {
  final List<Chapter> chapters;
  final MediaSegmentsModel? segments;
  final Duration duration;
  final int current;
  final double trackHeight;
  final Color played;
  final Color upcoming;

  const _TimelineMarks(
    this.chapters,
    this.segments,
    this.duration,
    this.current,
    this.trackHeight,
    this.played,
    this.upcoming,
  );

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || duration <= Duration.zero) return;
    final paint = Paint();
    final bottom = size.height;
    for (final segment in segments?.segments ?? const <MediaSegment>[]) {
      final left = size.width * _fraction(segment.start, duration);
      final right = size.width * _fraction(segment.end, duration);
      if (right <= left) continue;
      canvas.drawRRect(
        RRect.fromLTRBR(left, math.max(0.0, bottom - 6), right, bottom, const Radius.circular(3)),
        paint..color = segment.type.color,
      );
    }
    for (int i = 0; i < chapters.length; i++) {
      final start = chapters[i].startPosition;
      if (start <= Duration.zero) continue;
      final active = i <= current;
      final radius = math.min(size.shortestSide, math.max(1.0, trackHeight - (active ? 2 : 4))) / 2;
      final left = size.width * _fraction(start, duration);
      final center = math.min(size.width - radius, left + radius);
      canvas.drawCircle(Offset(center, size.height / 2), radius, paint..color = active ? played : upcoming);
    }
  }

  @override
  bool shouldRepaint(_TimelineMarks old) =>
      old.chapters != chapters ||
      old.current != current ||
      old.segments != segments ||
      old.duration != duration ||
      old.trackHeight != trackHeight ||
      old.played != played ||
      old.upcoming != upcoming;
}
