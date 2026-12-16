import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/diagnostics_provider.dart';
import 'package:jms/util/diagnostic_event.dart';

const _events = EventChannel('com.jim608.jms/android_playback_diagnostics');

/// Flutter owns consent, destination, rate limits and the reporting lifetime.
/// Native playback sees only an opaque, in-memory consent generation.
final androidDiagnosticsBridgeProvider = Provider<void>((ref) {
  final sink = ref.watch(diagnosticsProvider);
  if (!sink.extendedEnabled) return;
  final generation = sink.generation;
  final subscription = _events.receiveBroadcastStream(generation).listen(
    (data) {
      if (!sink.extendedEnabled || generation != sink.generation) return;
      final event = androidPlaybackEvent(data, generation);
      if (event != null) sink.record(event);
    },
    onError: (Object _) {}, // Diagnostics must never interrupt playback.
  );
  ref.onDispose(() => unawaited(subscription.cancel()));
});

/// Reject malformed and stale native messages, including all unrecognized
/// fields. Only the closed vocabulary of DiagnosticEvent reaches the reporter.
DiagnosticEvent? androidPlaybackEvent(Object? data, int generation) {
  if (data is! Map ||
      generation <= 0 ||
      data['generation'] is! int ||
      data['generation'] != generation) {
    return null;
  }
  final dropped = data['droppedFrames'];
  final buffer = data['bufferMs'];
  final issue = _enum(PlaybackIssue.values, data['issue']);
  final method = _enum(PlaybackMethod.values, data['method']);
  final decoder = _enum(DiagnosticDecoder.values, data['decoder']);
  final subtitle = _enum(DiagnosticSubtitle.values, data['subtitle']);
  final action = _enum(const [
    DiagnosticAction.play,
    DiagnosticAction.seek,
    DiagnosticAction.subtitle,
    DiagnosticAction.audio,
  ], data['action']);
  if (issue == null ||
      method == null ||
      decoder == null ||
      subtitle == null ||
      action == null ||
      buffer is! int ||
      buffer < 0 ||
      buffer > 600000) {
    return null;
  }
  if (issue == PlaybackIssue.droppedFrames) {
    if (data.length != 8 ||
        dropped is! int ||
        dropped < 1 ||
        dropped > 100000) {
      return null;
    }
  } else if (data.length != 7 || data.containsKey('droppedFrames')) {
    return null;
  }
  return DiagnosticEvent.playback(
    issue,
    method: method,
    decoder: decoder,
    subtitle: subtitle,
    bufferMs: buffer,
    droppedFrames: dropped as int?,
    action: action,
  );
}

T? _enum<T extends Enum>(List<T> options, Object? raw) {
  if (raw is String) {
    for (final option in options) {
      if (option.name == raw) return option;
    }
  }
  return null;
}
