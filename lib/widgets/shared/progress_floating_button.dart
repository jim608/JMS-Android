import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:square_progress_indicator/square_progress_indicator.dart';

import 'package:jms/services/playback/screen_awake.dart';
import 'package:jms/util/simple_duration_picker.dart';

bool get _isDesktop {
  if (kIsWeb) return false;
  return [TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS].contains(defaultTargetPlatform);
}

class RestartableTimerController {
  final _screen = ScreenAwake.shared.request();
  final Duration _steps;
  Timer? _timer;
  Duration _duration;
  final VoidCallback? _onTimeout;

  late Duration _timeLeft = _duration;
  set setTimeLeft(Duration value) {
    _timeLeftController.add(value);
    _timeLeft = value;
  }

  final StreamController<Duration> _timeLeftController = StreamController<Duration>.broadcast();
  final StreamController<bool> _isActiveController = StreamController<bool>.broadcast();

  RestartableTimerController(this._duration, this._steps, {VoidCallback? onTimeout}) : _onTimeout = onTimeout;

  void playPause() => timerIsActive ? cancel() : play();

  void play() {
    if (!_isDesktop) unawaited(_screen.setActive(true));
    _timer?.cancel();
    _timer = Timer.periodic(_steps, (_) {
      if (_timeLeft <= _steps) {
        setTimeLeft = _duration;
        _onTimeout?.call();
      } else {
        setTimeLeft = _timeLeft - _steps;
      }
    });
    _isActiveController.add(true);
  }

  bool get timerIsActive => _timer?.isActive ?? false;

  Stream<bool> get isActive => _isActiveController.stream;

  Stream<Duration> get timeLeft => _timeLeftController.stream;

  void setDuration(Duration value) {
    _duration = value;
    reset();
  }

  void cancel() {
    unawaited(_screen.setActive(false));
    _timer?.cancel();
    _timer = null;
    _isActiveController.add(false);
  }

  void reset() {
    setTimeLeft = _duration;
    if (timerIsActive) play();
  }

  void dispose() {
    unawaited(_screen.dispose());
    _timer?.cancel();
    _timer = null;
    unawaited(_timeLeftController.close());
    unawaited(_isActiveController.close());
  }
}

class ProgressFloatingButton extends StatefulWidget {
  final RestartableTimerController? controller;
  final VoidCallback? onTimeOut;
  final ValueChanged<Duration?>? onLongPress;
  const ProgressFloatingButton({this.controller, this.onTimeOut, this.onLongPress, super.key});

  @override
  State<ProgressFloatingButton> createState() => _ProgressFloatingButtonState();
}

class _ProgressFloatingButtonState extends State<ProgressFloatingButton> {
  RestartableTimerController? _owned;
  RestartableTimerController get timer =>
      widget.controller ??
      (_owned ??= RestartableTimerController(
        const Duration(seconds: 1),
        const Duration(milliseconds: 32),
        onTimeout: () => widget.onTimeOut?.call(),
      ));

  @override
  void didUpdateWidget(ProgressFloatingButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != null) {
      _owned?.dispose();
      _owned = null;
    }
  }

  @override
  void dispose() {
    // A slideshow or the next video can outlive its visible controls (PiP).
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = timer;
    return GestureDetector(
      onDoubleTap: () {
        HapticFeedback.vibrate();
        controller.reset();
      },
      onLongPress: widget.onLongPress == null
          ? null
          : () async {
              HapticFeedback.vibrate();
              final value = await showSimpleDurationPicker(
                context: context,
                initialValue: controller._duration,
                showNever: false,
              );
              if (!mounted || controller != timer) return;
              widget.onLongPress?.call(value);
              if (value != null) controller.setDuration(value);
            },
      child: StreamBuilder<bool>(
        key: ObjectKey(controller),
        stream: controller.isActive,
        initialData: controller.timerIsActive,
        builder: (context, active) => FloatingActionButton(
          heroTag: null,
          onPressed: controller.playPause,
          child: Stack(
            fit: StackFit.expand,
            alignment: Alignment.center,
            children: [
              StreamBuilder<Duration>(
                stream: controller.timeLeft,
                initialData: controller._timeLeft,
                builder: (context, remaining) => SquareProgressIndicator(
                  color: Theme.of(context).colorScheme.onSecondaryContainer,
                  borderRadius: 6,
                  strokeWidth: 4,
                  value: remaining.requireData.inMilliseconds / controller._duration.inMilliseconds,
                ),
              ),
              Icon(active.requireData ? IconsaxPlusBold.pause : IconsaxPlusBold.play),
            ],
          ),
        ),
      ),
    );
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
