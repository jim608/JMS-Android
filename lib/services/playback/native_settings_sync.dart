import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Android can start the audio service's engine before attaching an activity.
bool nativeChannelUnavailable(Object error) =>
    error is MissingPluginException ||
    error is PlatformException && error.code == 'channel-error';

/// Serializes immutable snapshots for a native settings channel. A detached
/// activity gets the latest value on resume without timers or repeated probes.
class NativeSettingsSync<T extends Object> {
  NativeSettingsSync(this._send) {
    _lifecycle = AppLifecycleListener(onResume: _resume);
  }

  final Future<void> Function(T) _send;
  late final AppLifecycleListener _lifecycle;
  T? _desired;
  T? _applied;
  bool _sending = false;
  bool _detached = false;
  bool _disposed = false;
  int _resumes = 0;

  void submit(T value) {
    if (_disposed || value == _desired) return;
    _desired = value;
    if (!_sending && !_detached) unawaited(_flush());
  }

  void _resume() {
    _resumes++;
    if (!_detached) return;
    _detached = false;
    unawaited(_flush());
  }

  Future<void> _flush() async {
    _sending = true;
    try {
      while (!_disposed && _desired != null && _desired != _applied) {
        final value = _desired!;
        final resumedAt = _resumes;
        try {
          await _send(value);
          _applied = value;
        } catch (error, stack) {
          if (_disposed) return;
          if (nativeChannelUnavailable(error)) {
            // If attachment raced the failed call, retry on that resume now.
            if (resumedAt != _resumes) continue;
            _detached = true;
            return;
          }
          if (value == _desired) _desired = null;
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'JMS',
              context: ErrorDescription(
                'while applying native playback settings',
              ),
            ),
          );
        }
      }
    } finally {
      _sending = false;
    }
  }

  void dispose() {
    _disposed = true;
    _desired = null;
    _lifecycle.dispose();
  }
}
