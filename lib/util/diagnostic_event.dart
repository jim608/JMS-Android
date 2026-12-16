/// Closed vocabulary shared with the diagnostics receiver. Inputs from players
/// are mapped to enums at their source. No free text crosses this boundary.
enum DiagnosticDevice { phone, tablet, tv, desktop, handheld, web, unknown }

enum DiagnosticPage {
  home,
  library,
  search,
  details,
  player,
  settings,
  syncplay,
  remote,
  login,
  other,
}

enum DiagnosticAction {
  none,
  navigate,
  back,
  play,
  pause,
  seek,
  subtitle,
  audio,
  join,
  leave,
  reconnect,
  correct,
  load,
  remote,
}

enum DiagnosticError {
  timeout,
  network,
  format,
  state,
  argument,
  range,
  type,
  platform,
  assertion,
  other,
}

enum PlaybackIssue { buffering, droppedFrames, playbackError }

enum PlaybackMethod { direct, remux, transcode, unknown }

enum DiagnosticDecoder { hardware, software, unknown }

enum DiagnosticSubtitle { off, ass, srt, other, unknown }

enum DiagnosticResult { attempt, success, failure }

abstract interface class DiagnosticSink {
  bool get extendedEnabled;
  int get generation;
  void record(DiagnosticEvent event);
  void markAction(DiagnosticAction action);
}

final class DiagnosticEvent {
  DiagnosticEvent._(
    this.event,
    this.category,
    this.page,
    this.action,
    Map<String, Object> fields,
  ) : metrics = Map.unmodifiable(fields);

  final String event;
  final String category;
  final DiagnosticPage page;
  final DiagnosticAction action;
  final Map<String, Object> metrics;

  factory DiagnosticEvent.playback(
    PlaybackIssue issue, {
    PlaybackMethod method = PlaybackMethod.unknown,
    DiagnosticDecoder decoder = DiagnosticDecoder.unknown,
    DiagnosticSubtitle subtitle = DiagnosticSubtitle.unknown,
    int? bufferMs,
    int? droppedFrames,
    DiagnosticAction action = DiagnosticAction.play,
  }) {
    return DiagnosticEvent._(
      'playback',
      switch (issue) {
        PlaybackIssue.buffering => 'buffering',
        PlaybackIssue.droppedFrames => 'dropped_frames',
        PlaybackIssue.playbackError => 'playback_error',
      },
      DiagnosticPage.player,
      action,
      {
        'method': method.name,
        'decoder': decoder.name,
        'subtitle': subtitle.name,
        if (bufferMs != null && bufferMs >= 0)
          'bufferMs': bufferMs.clamp(0, 600000),
        if (droppedFrames != null && droppedFrames > 0)
          'droppedFrames': droppedFrames.clamp(0, 1000000),
      },
    );
  }

  factory DiagnosticEvent.drift(int offsetMs) => DiagnosticEvent._(
    'syncplay',
    'sync_drift',
    DiagnosticPage.syncplay,
    DiagnosticAction.correct,
    {'offsetMs': offsetMs.clamp(-600000, 600000)},
  );

  factory DiagnosticEvent.reconnect(DiagnosticResult result) =>
      DiagnosticEvent._(
        'syncplay',
        'sync_reconnect',
        DiagnosticPage.syncplay,
        DiagnosticAction.reconnect,
        {'result': result.name},
      );

  factory DiagnosticEvent.syncError({
    DiagnosticAction action = DiagnosticAction.join,
  }) => DiagnosticEvent._(
    'syncplay',
    'sync_error',
    DiagnosticPage.syncplay,
    action,
    {'result': DiagnosticResult.failure.name},
  );

  factory DiagnosticEvent.transition(
    DiagnosticPage page,
    DiagnosticAction action,
    int durationMs,
  ) => DiagnosticEvent._('performance', 'transition', page, action, {
    'durationMs': durationMs.clamp(0, 60000),
  });
}
