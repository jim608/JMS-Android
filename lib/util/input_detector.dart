import 'dart:ui' show KeyEventDeviceType;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/controller_input.dart';
import 'package:jms/util/focus_helper.dart';

class InputDetector extends StatefulWidget {
  static _InputDetectorState? _activeDetector;

  /// Available during key dispatch, before the inherited layout is rebuilt.
  static InputDevice? get activeInputDevice => _activeDetector?._currentInput;

  static bool? get activeControllerMode => _activeDetector?._controllerActive;

  final bool isDesktop;
  final bool htpcMode;
  final bool controllerMode;
  final Widget Function(InputDevice input) child;

  const InputDetector({
    super.key,
    required this.isDesktop,
    required this.htpcMode,
    this.controllerMode = false,
    required this.child,
  });

  @override
  State<InputDetector> createState() => _InputDetectorState();
}

class _InputDetectorState extends State<InputDetector> {
  InputDevice get _initialInput {
    if (widget.htpcMode || widget.controllerMode) return InputDevice.dPad;
    final mobile = defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android;
    return widget.isDesktop || (kIsWeb && !mobile) ? InputDevice.pointer : InputDevice.touch;
  }

  late InputDevice _currentInput = _initialInput;
  late bool _controllerActive = widget.htpcMode || widget.controllerMode;
  final _repeats = ControllerRepeatGate();

  KeyEventResult _filterRepeats(KeyEvent event) =>
      identical(InputDetector._activeDetector, this) && _controllerActive &&
          !isEditableTextFocused() && _repeats.skip(event)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  @override
  void initState() {
    super.initState();
    InputDetector._activeDetector = this;
    FocusManager.instance.addEarlyKeyEventHandler(_filterRepeats);
    _startListeningToKeyboard();
  }

  @override
  void didUpdateWidget(covariant InputDetector oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasForced = oldWidget.htpcMode || oldWidget.controllerMode;
    final isForced = widget.htpcMode || widget.controllerMode;
    if (wasForced == isForced) return;
    _controllerActive = isForced;
    _currentInput = _initialInput;
  }

  void _startListeningToKeyboard() {
    ServicesBinding.instance.keyboard.addHandler(_handleKeyPress);
  }

  @override
  void dispose() {
    if (identical(InputDetector._activeDetector, this)) {
      InputDetector._activeDetector = null;
    }
    ServicesBinding.instance.keyboard.removeHandler(_handleKeyPress);
    FocusManager.instance.removeEarlyKeyEventHandler(_filterRepeats);
    super.dispose();
  }

  bool _handleKeyPress(KeyEvent event) {
    if (event is KeyDownEvent) {
      final fromController =
          widget.htpcMode ||
          widget.controllerMode ||
          isControllerKey(event.logicalKey) ||
          event.deviceType == KeyEventDeviceType.gamepad ||
          event.deviceType == KeyEventDeviceType.joystick ||
          event.deviceType == KeyEventDeviceType.directionalPad;
      final editing = isEditableTextFocused();
      if (editing && directionalKeys.contains(event.logicalKey) && !fromController) {
        _setControllerActive(false);
        return false;
      }

      // Steam Input can send Enter/Escape as the first input after a touch
      // or trackpad event. Restore controller routing before key dispatch.
      final handheldAction = widget.controllerMode &&
          !_controllerActive &&
          !editing &&
          (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.escape);
      if (handheldAction || isDirectionalInputKey(event.logicalKey)) {
        _updateInputDevice(InputDevice.dPad, controllerActive: fromController);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_controllerActive) return;
          final focus = FocusManager.instance.primaryFocus;
          if (focus == null || focus is FocusScopeNode || focus.skipTraversal) {
            FocusScope.of(context).nextFocus();
          }
        });
      } else if (!widget.controllerMode && !widget.htpcMode) {
        _setControllerActive(false);
      }
    }
    return false;
  }

  void _handlePointerEvent(PointerEvent event) {
    if (event is PointerHoverEvent || event is PointerScrollEvent) {
      if (_currentInput != InputDevice.pointer &&
          event.kind == PointerDeviceKind.mouse &&
          !event.synthesized &&
          !isEditableTextFocused()) {
        _updateInputDevice(InputDevice.pointer);
      }
    } else if (event is PointerDownEvent) {
      if (event.kind == PointerDeviceKind.touch) {
        _updateInputDevice(InputDevice.touch);
      } else if (event.kind == PointerDeviceKind.mouse) {
        _updateInputDevice(InputDevice.pointer);
      }
    }
  }

  void _setControllerActive(bool active) {
    if (_controllerActive != active) {
      setState(() => _controllerActive = active);
    }
  }

  void _updateInputDevice(InputDevice device, {bool controllerActive = false}) {
    if (_currentInput != device || _controllerActive != controllerActive) {
      if (_currentInput != device && device != InputDevice.dPad) {
        FocusManager.instance.primaryFocus?.unfocus();
      }
      setState(() {
        _currentInput = device;
        _controllerActive = controllerActive;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _handlePointerEvent,
      onPointerHover: _handlePointerEvent,
      onPointerSignal: _handlePointerEvent,
      behavior: HitTestBehavior.translucent,
      // Changing input mode must not swallow the first touch or mouse click.
      child: Builder(builder: (context) => widget.child(_currentInput)),
    );
  }
}
