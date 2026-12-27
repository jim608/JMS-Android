import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/num_extension.dart';
import 'package:jms/widgets/gapped_container_shape.dart';

class JmsSlider extends StatefulWidget {
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final int decimalPlaces;
  final double thumbWidth;
  final Color? activeTrackColor;
  final Color? inactiveTrackColor;
  final bool showThumb;
  final Duration animation;
  final Function(double value)? onChanged;
  final Function(double value)? onChangeStart;
  final Function(double value)? onChangeEnd;

  const JmsSlider({
    required this.value,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.decimalPlaces = 2,
    this.onChanged,
    this.thumbWidth = 6.5,
    this.activeTrackColor,
    this.inactiveTrackColor,
    this.showThumb = true,
    this.animation = const Duration(milliseconds: 100),
    this.onChangeStart,
    this.onChangeEnd,
    super.key,
  }) : assert(value >= min || value <= max),
       assert(decimalPlaces >= 0 && decimalPlaces <= 6);

  @override
  JmsSliderState createState() => JmsSliderState();
}

class JmsSliderState extends State<JmsSlider> {
  late double _currentValue;
  bool _dragging = false;
  bool _dpadKeyActive = false;

  double get _range => widget.max - widget.min;
  int? get _divisions => (widget.divisions ?? 0) > 0 ? widget.divisions : null;
  bool get _enabled => _range.isFinite && _range > 0 && (widget.onChanged != null || widget.onChangeEnd != null);

  double _bounded(double value) {
    if (_range <= 0 || !_range.isFinite || !value.isFinite) return widget.min;
    value = value.clamp(widget.min, widget.max);
    final divisions = _divisions;
    if (divisions == null) return value;
    final step = _range / divisions;
    return (((value - widget.min) / step).round() * step + widget.min).clamp(widget.min, widget.max);
  }

  @override
  void initState() {
    super.initState();
    _currentValue = _bounded(widget.value);
  }

  @override
  void didUpdateWidget(covariant JmsSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value ||
        oldWidget.divisions != widget.divisions ||
        oldWidget.min != widget.min ||
        oldWidget.max != widget.max) {
      _currentValue = _bounded(widget.value);
    }
    if (!_enabled) _dpadKeyActive = _dragging = false;
  }

  double _fromOffset(Offset offset) {
    final width = context.size?.width ?? 0;
    if (width <= 0 || !width.isFinite) return _currentValue;
    final next = _bounded(widget.min + _range * (offset.dx / width).clamp(0.0, 1.0));
    if (next != _currentValue) setState(() => _currentValue = next);
    return next.roundTo(widget.decimalPlaces).clamp(widget.min, widget.max);
  }

  double _fraction(double value) => _range > 0 && _range.isFinite ? ((value - widget.min) / _range).clamp(0.0, 1.0) : 0;
  double _stepped(int direction) => _bounded(_currentValue + direction * _range / (_divisions ?? 20));
  String _percent(double value) => '${(_fraction(value) * 100).round()}%';

  void _adjust(int direction) {
    widget.onChangeStart?.call(_currentValue);
    _move(direction);
    widget.onChangeEnd?.call(_currentValue);
  }

  void _move(int direction) {
    setState(() => _currentValue = _stepped(direction));
    widget.onChanged?.call(_currentValue);
  }

  @override
  Widget build(BuildContext context) {
    final height = Theme.of(context).sliderTheme.trackHeight ?? 24.0;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final fraction = _fraction(_currentValue);
    final track = reduced || widget.animation <= Duration.zero
        ? _track(height, fraction, reduced)
        : TweenAnimationBuilder<double>(
            duration: widget.animation,
            tween: Tween(begin: fraction, end: fraction),
            builder: (_, value, _) => _track(height, value, false),
          );
    final area = SizedBox(height: height * 4, width: double.infinity, child: track);
    if (!_enabled) return area;
    final slider = Semantics(
      slider: true,
      value: _percent(_currentValue),
      increasedValue: _percent(_stepped(1)),
      decreasedValue: _percent(_stepped(-1)),
      onIncrease: () => _adjust(1),
      onDecrease: () => _adjust(-1),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: (event) => widget.onChangeEnd?.call(_fromOffset(event.localPosition)),
        onTapDown: (event) => widget.onChanged?.call(_fromOffset(event.localPosition)),
        onHorizontalDragStart: (event) {
          setState(() => _dragging = true);
          widget.onChangeStart?.call(_fromOffset(event.localPosition));
        },
        onHorizontalDragEnd: (event) {
          setState(() => _dragging = false);
          widget.onChangeEnd?.call(_fromOffset(event.localPosition));
        },
        onHorizontalDragCancel: () {
          if (_dragging) setState(() => _dragging = false);
        },
        onHorizontalDragUpdate: (event) => widget.onChanged?.call(_fromOffset(event.localPosition)),
        child: area,
      ),
    );
    if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad) return slider;
    return FocusButton(
      autoFocus: false,
      visualizeFocus: true,
      onKeyEvent: _handleDpadKey,
      onFocusChanged: (focused) {
        if (!focused) _finishDpad();
      },
      onTap: () {},
      child: slider,
    );
  }

  Widget _track(double height, double position, bool reduced) {
    final bar = SizedBox(
      height: height,
      width: double.infinity,
      child: GappedContainerShape(
        activeColor: widget.activeTrackColor,
        inActiveColor: widget.inactiveTrackColor,
        thumbPosition: position,
      ),
    );
    final divisions = _divisions;
    if (!widget.showThumb && divisions == null) return Center(child: bar);
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (_, constraints) {
        const dot = 4.75;
        final width = constraints.maxWidth;
        final step = width / (divisions ?? 1);
        final thumb = widget.thumbWidth;
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            bar,
            if (divisions != null && step > dot * 3)
              for (var i = 0; i <= divisions; i++)
                Positioned(
                  left: (step * i).clamp(dot / 1.2, width - dot / 1.2) - dot / 2,
                  child: Container(
                    width: dot,
                    height: dot,
                    decoration: BoxDecoration(
                      color: i / divisions > position ? colors.primary : colors.onPrimary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            if (widget.showThumb)
              Positioned(
                left: (width * position - thumb / 2).clamp(0.0, (width - thumb).clamp(0.0, double.infinity)),
                child: AnimatedContainer(
                  duration: reduced ? Duration.zero : const Duration(milliseconds: 125),
                  height: _dragging ? height * 3 : height,
                  width: thumb,
                  decoration: BoxDecoration(
                    color: _dragging ? colors.onSurface : colors.primary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  void _finishDpad() {
    if (!_dpadKeyActive) return;
    _dpadKeyActive = false;
    widget.onChangeEnd?.call(_currentValue);
  }

  KeyEventResult _handleDpadKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final left = key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.keyA;
    final right = key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.keyD;
    if (!left && !right) return KeyEventResult.ignored;
    if (event is KeyUpEvent && _dpadKeyActive) {
      _finishDpad();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (!_dpadKeyActive) {
      _dpadKeyActive = true;
      widget.onChangeStart?.call(_currentValue);
    }
    _move(left ? -1 : 1);
    return KeyEventResult.handled;
  }
}
