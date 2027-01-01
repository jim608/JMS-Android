import 'package:flutter/services.dart';

final directionalKeys = {
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
};

/// Flutter's gamepad button range, including unlabelled generic controllers.
bool isControllerKey(LogicalKeyboardKey key) =>
    key.keyId >= LogicalKeyboardKey.gameButton1.keyId &&
    key.keyId <= LogicalKeyboardKey.gameButtonZ.keyId;

bool isDirectionalInputKey(LogicalKeyboardKey key) =>
    directionalKeys.contains(key) ||
    key == LogicalKeyboardKey.select ||
    isControllerKey(key);

/// Limit directional repeats and allow one action per confirm/back press.
class ControllerRepeatGate {
  LogicalKeyboardKey? _last;
  Duration? _time;

  bool skip(KeyEvent event) {
    final key = event.logicalKey;
    // A held confirm/back must not reach Flutter's default shortcuts after
    // the first press has changed the focused button or route.
    if (event is KeyRepeatEvent &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.gameButtonA ||
            key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.gameButtonB)) {
      return true;
    }
    if (!directionalKeys.contains(key)) return false;
    if (event is KeyUpEvent) {
      if (_last == key) _last = null;
      return false;
    }
    if (event is KeyRepeatEvent && key == _last && _time != null) {
      final gap = event.timeStamp - _time!;
      if (!gap.isNegative && gap < const Duration(milliseconds: 85)) return true;
    }
    _last = key;
    _time = event.timeStamp;
    return false;
  }
}
