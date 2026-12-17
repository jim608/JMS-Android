import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:jms/util/interface_motion.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/util/duration_extensions.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/string_extensions.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/widgets/gapped_container_shape.dart';
import 'package:jms/widgets/shared/jms_slider.dart';
import 'package:jms/widgets/shared/trick_play_image.dart';

class VideoProgressBar extends ConsumerStatefulWidget {
  final VoidCallback timerReset;
  final Duration duration;
  final Duration position;
  final bool buffering;
  final Duration buffer;
  final Future<void> Function(Duration duration)? onPositionChanged;
  const VideoProgressBar({
    required this.timerReset,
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

  void _startScrub(double _) {
    _scrubVersion++;
    _ignoreDragEnd = false;
    setState(() => onHoverStart = true);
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
    final List<Chapter> chapters = ref.read(playBackModel.select((value) => value?.chapters ?? []));
    final isVisible = (onDragStart ? true : onHoverStart);
    final canSeek = widget.onPositionChanged != null;
    final position = onDragStart ? currentDuration : widget.position;
    final MediaSegmentsModel? mediaSegments = ref.read(playBackModel.select((value) => value?.mediaSegments));
    final relativeFraction = position.inMilliseconds / widget.duration.inMilliseconds;
    return LayoutBuilder(
      builder: (context, constraints) {
        final sliderHeight = SliderTheme.of(context).trackHeight ?? (constraints.maxHeight / 3);
        final bufferWidth = calculateFractionWidth(constraints, widget.buffer);
        final bufferFraction = relativeFraction / (bufferWidth / constraints.maxWidth);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Align(
              alignment: Alignment.center,
              child: MouseRegion(
                opaque: !widget.buffering,
                onHover: (event) {
                  setState(() {
                    onHoverStart = true;
                    _updateSliderPosition(event.localPosition.dx, constraints.maxWidth);
                  });
                },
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
                    setState(() {
                      onDragStart = true;
                      _updateSliderPosition(event.localPosition.dx, constraints.maxWidth);
                    });
                  },
                  onPointerMove: (event) {
                    if (_dragPointer == event.pointer) {
                      _updateSliderPosition(event.localPosition.dx, constraints.maxWidth);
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
                      max: widget.duration.inMilliseconds.toDouble(),
                      animation: Duration.zero,
                      inactiveTrackColor: Colors.white24,
                      thumbWidth: 10.0,
                      showThumb: false,
                      value: (position.inMilliseconds).toDouble().clamp(
                            0,
                            widget.duration.inMilliseconds.toDouble(),
                          ),
                      onChangeEnd: canSeek
                          ? (value) {
                              if (!_ignoreDragEnd) _finishScrub(Duration(milliseconds: value.toInt()));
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
            IgnorePointer(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  ...?mediaSegments?.segments.map(
                    (segment) => Positioned(
                      left: calculateStartOffset(constraints, segment.start),
                      right: calculateRightOffset(constraints, segment.end),
                      bottom: 0,
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: segment.type.color,
                          borderRadius: BorderRadius.circular(
                            100,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!widget.buffering) ...{
                    //VideoBufferBar
                    Positioned(
                      left: 0,
                      child: SizedBox(
                        width: (constraints.maxWidth / (widget.duration.inMilliseconds / widget.buffer.inMilliseconds))
                            .clamp(1, constraints.maxWidth),
                        height: sliderHeight,
                        child: GappedContainerShape(
                          activeColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5),
                          inActiveColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5),
                          thumbPosition: bufferFraction,
                        ),
                      ),
                    ),
                  } else
                    Align(
                      alignment: Alignment.center,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(100),
                        child: LinearProgressIndicator(
                          backgroundColor: Colors.transparent,
                          minHeight: sliderHeight,
                        ),
                      ),
                    ),
                  if (chapters.isNotEmpty && !widget.buffering) ...{
                    ...chapters.map(
                      (chapter) {
                        final offset = constraints.maxWidth /
                            (widget.duration.inMilliseconds / chapter.startPosition.inMilliseconds)
                                .clamp(1, constraints.maxWidth);
                        final activePosition = chapter.startPosition < widget.position;
                        if (chapter.startPosition.inSeconds == 0) return null;
                        return Positioned(
                          left: offset,
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: activePosition
                                    ? Theme.of(context).colorScheme.onPrimary
                                    : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                              ),
                              height: constraints.maxHeight,
                              width: (sliderHeight - (activePosition ? 2 : 4)).clamp(1, sliderHeight),
                            ),
                          ),
                        );
                      },
                    ).nonNulls,
                  },
                ],
              ),
            ),
            if (!widget.buffering) ...[
              if (isVisible && canSeek) chapterCard(context, constraints.maxWidth),
              Positioned(
                left: (constraints.maxWidth / (widget.duration.inMilliseconds / position.inMilliseconds))
                    .clamp(1, constraints.maxWidth),
                child: Transform.translate(
                  offset: Offset(-(constraints.maxHeight / 2), 0),
                  child: IgnorePointer(
                    child: SizedBox(
                      height: constraints.maxHeight,
                      width: constraints.maxHeight,
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 125),
                          height: isVisible ? 16 : 12,
                          width: isVisible ? 16 : 12,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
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
            ],
          ],
        );
      },
    );
  }

  double calculateFractionWidth(BoxConstraints constraints, Duration incoming) {
    return (constraints.maxWidth * (incoming.inSeconds / widget.duration.inSeconds)).clamp(0, constraints.maxWidth);
  }

  double calculateStartOffset(BoxConstraints constraints, Duration start) {
    return (constraints.maxWidth * (start.inSeconds / widget.duration.inSeconds)).clamp(0, constraints.maxWidth);
  }

  double calculateEndOffset(BoxConstraints constraints, Duration end) {
    return (constraints.maxWidth * (end.inSeconds / widget.duration.inSeconds)).clamp(0, constraints.maxWidth);
  }

  double calculateRightOffset(BoxConstraints constraints, Duration end) {
    double endOffset = calculateEndOffset(constraints, end);
    return constraints.maxWidth - endOffset;
  }

  Widget chapterCard(BuildContext context, double barWidth) {
    const double height = 350;
    final currentStream = ref.watch(playBackModel.select((value) => value));
    final chapter = (currentStream?.chapters ?? []).getChapterFromDuration(currentDuration);
    final trickPlay = currentStream?.trickPlay;
    final cardWidth = math.min(barWidth, chapterCardWidth);
    final calculatedPosition = (_chapterPosition - cardWidth / 2).clamp(0.0, barWidth - cardWidth);
    final offsetDifference = _chapterPosition - calculatedPosition - cardWidth / 2;
    final fallback = chapter == null
        ? const SizedBox.shrink()
        : Image(image: chapter.imageProvider, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink());
    return Positioned(
      left: calculatedPosition,
      child: IgnorePointer(
        child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height, maxWidth: cardWidth),
            child: Transform.translate(
              offset: const Offset(0, -height - 10),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: AnimatedSize(
                    duration: InterfaceMotion.of(context, quick: true),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: InterfaceMotion.of(context, quick: true),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 250),
                            child: ClipRRect(
                              borderRadius: const BorderRadius.all(Radius.circular(8)),
                              child: trickPlay == null || !trickPlay.hasPreview
                                  ? fallback
                                  : AspectRatio(
                                      aspectRatio: trickPlay.width.toDouble() / trickPlay.height.toDouble(),
                                      child: TrickPlayImage(
                                        trickPlay,
                                        fallback: fallback,
                                        position: currentDuration,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                        Stack(
                          alignment: Alignment.bottomCenter,
                          children: [
                            Transform.translate(
                              offset: Offset(offsetDifference, 10),
                              child: Transform.rotate(
                                angle: -math.pi / 4,
                                child: Container(
                                  height: 30,
                                  width: 30,
                                  decoration: BoxDecoration(
                                    color: Theme.of(context).colorScheme.surface,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              ),
                            ),
                            Container(
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.surface,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: Row(
                                  mainAxisSize: MainAxisSize.max,
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    if (chapter?.name.isNotEmpty ?? false)
                                      Flexible(
                                        child: Text(
                                          chapter?.name.capitalize() ?? "",
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall
                                              ?.copyWith(fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    Text(
                                      currentDuration.readAbleDuration,
                                      textAlign: TextAlign.center,
                                      style:
                                          Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                                    )
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ].addPadding(const EdgeInsets.symmetric(vertical: 4)),
                    ),
                  ),
                ),
              ),
            ),
        ),
      ),
    );
  }

  void _updateSliderPosition(double xPosition, double maxWidth) {
    if (widget.buffering || maxWidth <= 0 || !maxWidth.isFinite) return;
    setState(() {
      _chapterPosition = xPosition.clamp(0.0, maxWidth);
      final value = _chapterPosition / maxWidth;
      currentDuration = Duration(milliseconds: (widget.duration.inMilliseconds * value).toInt());
    });
  }
}

class CustomTrackShape extends RoundedRectSliderTrackShape {
  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight;
    final trackLeft = offset.dx;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight!) / 2;
    final trackWidth = parentBox.size.width;
    return Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight);
  }
}
