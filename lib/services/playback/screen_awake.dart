import 'dart:async';

import 'package:wakelock_plus/wakelock_plus.dart';

/// Playback and other viewers share a single platform screen lock. The Web
/// plugin cannot accept overlapping grants, and an old viewer must never
/// release a newer viewer's lock.
class ScreenAwake {
  ScreenAwake(this._toggle);

  static final shared = ScreenAwake(
    (enabled) => WakelockPlus.toggle(enable: enabled),
  );
  static final _idle = Future<void>.value();

  final Future<void> Function(bool) _toggle;
  final _owners = <ScreenAwakeRequest>{};
  Completer<void>? _pending;
  bool? _applied = false;
  bool _reassert = false;

  ScreenAwakeRequest request() => ScreenAwakeRequest._(this);

  Future<void> _update(ScreenAwakeRequest owner, bool active, bool reassert) {
    final changed = active ? _owners.add(owner) : _owners.remove(owner);
    if (active && reassert) _reassert = true;
    if (_owners.isEmpty) _reassert = false;
    final pending = _pending;
    if (pending != null) return pending.future;
    if (!changed && !_reassert) return _idle;
    if (!_reassert && _applied == _owners.isNotEmpty) return _idle;

    final done = _pending = Completer<void>();
    unawaited(_apply(done));
    return done.future;
  }

  Future<void> _apply(Completer<void> done) async {
    try {
      while (_reassert || _applied != _owners.isNotEmpty) {
        final enable = _owners.isNotEmpty;
        _reassert = false;
        try {
          await _toggle(enable);
          _applied = enable;
        } catch (_) {
          // The browser or OS can reject a request. Don't interrupt the
          // video or loop on renderer ticks. A new owner or resume can retry.
          _applied = null;
          if (!_reassert && enable == _owners.isNotEmpty) break;
        }
      }
    } finally {
      _pending = null;
      done.complete();
    }
  }
}

class ScreenAwakeRequest {
  ScreenAwakeRequest._(this._controller);
  final ScreenAwake _controller;
  bool _disposed = false;
  bool _active = false;

  bool get active => _active;

  Future<void> setActive(bool active, {bool reassert = false}) {
    if (_disposed || (_active == active && !reassert)) {
      return _controller._pending?.future ?? ScreenAwake._idle;
    }
    _active = active;
    return _controller._update(this, active, reassert);
  }

  Future<void> dispose() {
    final result = setActive(false);
    _disposed = true;
    return result;
  }
}
