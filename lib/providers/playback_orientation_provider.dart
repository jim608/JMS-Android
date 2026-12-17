import 'dart:async';
import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/arguments_provider.dart';

final playbackOrientationProvider = Provider((ref) {
  final args = ref.read(argumentsStateProvider);
  final orientation = PlaybackOrientation(
    androidHandheld: !kIsWeb && defaultTargetPlatform == TargetPlatform.android && !args.leanBackMode && !args.htpcMode,
  );
  ref.onDispose(orientation.dispose);
  return orientation;
});

/// A phone starts browsing upright, then returns rotation control to Android.
/// Only a visible full-screen player may keep a persistent orientation request.
class PlaybackOrientation with WidgetsBindingObserver {
  PlaybackOrientation({required this.androidHandheld});

  final bool androidHandheld;
  FlutterView? _view;
  Object? _owner;
  Timer? _fallback;
  bool _inPip = false;

  bool get isAndroidPhone {
    final display = _view?.display;
    if (!androidHandheld || display == null || display.devicePixelRatio <= 0) return false;
    final shortest = display.size.shortestSide / display.devicePixelRatio;
    return shortest > 0 && shortest < 600;
  }

  void launch(FlutterView view) {
    if (_view != null) return;
    _view = view;
    if (isAndroidPhone && _owner == null) _startPortrait();
  }

  void setPip(bool active) {
    _inPip = active;
    if (active && _fallback != null) _release();
  }

  void enter(Object owner, Set<DeviceOrientation>? allowed) {
    _cancelReset();
    _owner = owner;
    update(owner, allowed);
  }

  void update(Object owner, Set<DeviceOrientation>? allowed) {
    if (!identical(_owner, owner)) return;
    SystemChrome.setPreferredOrientations(
      allowed == null || allowed.isEmpty ? DeviceOrientation.values : allowed.toList(),
    );
  }

  void exit(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    if (isAndroidPhone && !_inPip) {
      _startPortrait();
    } else {
      SystemChrome.setPreferredOrientations(isAndroidPhone ? const [] : DeviceOrientation.values);
    }
  }

  void nativePlayerClosed() {
    if (isAndroidPhone && _owner == null && !_inPip) _startPortrait();
  }

  void _startPortrait() {
    _cancelReset();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    // Split screen and some devices ignore a rotation request. Never leave
    // a portrait lock behind if a portrait layout doesn't arrive.
    _fallback = Timer(const Duration(seconds: 2), _release);
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    didChangeMetrics();
  }

  bool get _upright {
    final size = _view!.physicalSize;
    return size.width > 0 && size.height > size.width;
  }

  @override
  void didChangeMetrics() {
    final request = _fallback;
    if (request == null || !_upright) return;
    WidgetsBinding.instance.endOfFrame.then((_) {
      if (identical(request, _fallback) && _upright) _release();
    });
  }

  void _release() {
    _cancelReset();
    SystemChrome.setPreferredOrientations(const []);
  }

  void _cancelReset() {
    if (_fallback == null) return;
    WidgetsBinding.instance.removeObserver(this);
    _fallback!.cancel();
    _fallback = null;
  }

  void dispose() {
    _cancelReset();
    _owner = null;
    _view = null;
  }
}
