import 'package:jms/services/playback_health.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:jms/util/diagnostic_event.dart';

/// Observes room state transitions. A connected socket alone does not prove a
/// successful rejoin. No group, account, queue, or player identifiers are kept.
class SyncPlayHealth {
  SyncPlayHealth(this.session);

  final DiagnosticSession session;
  SyncPlayFailureCode? _failure;
  int _corrections = 0;
  bool _recovering = false;
  DiagnosticAction _action = DiagnosticAction.join;

  void mark(DiagnosticAction action) {
    _action = action;
    session.mark(action);
  }

  void error() {
    if (!_recovering) {
      session.record(DiagnosticEvent.syncError(action: _action));
    }
  }

  void observe(SyncPlayControllerState room) {
    if (!session.active) return;
    final failure = room.failure?.code;
    if (failure != null &&
        failure != _failure &&
        failure != SyncPlayFailureCode.disconnected) {
      error();
    }
    _failure = failure;
    final diagnostic = room.diagnostics;
    final offset = diagnostic.playbackDrift;
    if (room.isJoined &&
        room.connected &&
        diagnostic.driftBeforeCorrection &&
        offset != null &&
        diagnostic.correctionCount > _corrections) {
      session.record(DiagnosticEvent.drift(offset.inMilliseconds));
    }
    _corrections = diagnostic.correctionCount;
  }

  void recovery({
    required bool active,
    required bool exhausted,
    required bool joined,
  }) {
    if (active) {
      if (!_recovering) {
        mark(DiagnosticAction.reconnect);
        session.record(DiagnosticEvent.reconnect(DiagnosticResult.attempt));
      }
    } else if (_recovering && (exhausted || joined)) {
      session.record(
        DiagnosticEvent.reconnect(
          exhausted ? DiagnosticResult.failure : DiagnosticResult.success,
        ),
      );
    }
    // Cancellation (e.g. an explicit leave) has no success/failure outcome.
    _recovering = active;
  }
}
