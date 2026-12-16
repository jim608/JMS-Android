import 'dart:js_interop';

import 'package:media_kit/media_kit.dart' as mpv;
import 'package:web/web.dart' as web;

web.HTMLVideoElement? _element(Object? platform) {
  if (platform is! mpv.WebPlayer) return null;
  // media_kit exposes element and disposed only on its browser build.
  final player = platform as dynamic;
  if (player.disposed as bool) return null;
  return player.element as web.HTMLVideoElement;
}

bool browserNeedsPlayGesture(Object? platform) {
  final video = _element(platform);
  return video != null && video.paused && !video.ended && video.error == null;
}

/// Call play directly from the receiver's tap, before any asynchronous work
/// can consume transient user activation. Normal player events report success.
Future<void> requestBrowserPlayback(Object? platform) async {
  final video = _element(platform);
  if (video == null || !video.paused) return;
  try {
    await video.play().toDart;
  } catch (_) {
    // Keep the local play button available. Never fabricate a playing event.
  }
}
