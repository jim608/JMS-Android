import 'dart:async';
import 'dart:convert';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/services/jellyfin_session_socket.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/services/remote_control/remote_control_protocol.dart';

class RemotePlaybackSnapshot {
  const RemotePlaybackSnapshot({
    required this.binding,
    required this.positionTicks,
    required this.durationTicks,
    required this.paused,
    required this.canSeek,
    this.subtitleIndex,
    this.playSessionId,
    this.audioStreamIndex,
  });

  final RemotePlaybackBinding binding;
  final int positionTicks;
  final int? durationTicks;
  final bool paused;
  final bool canSeek;
  // Null means the player's applied selection has not been confirmed.
  final int? subtitleIndex;
  final String? playSessionId;
  final int? audioStreamIndex;

  PlaybackProgressInfo toProgress() => PlaybackProgressInfo(
    itemId: binding.itemId,
    mediaSourceId: binding.mediaSourceId,
    playlistItemId: binding.playbackId,
    nowPlayingQueue: [
      QueueItem(id: binding.itemId, playlistItemId: binding.playbackId),
    ],
    playSessionId: playSessionId,
    positionTicks: positionTicks,
    isPaused: paused,
    canSeek: canSeek,
    subtitleStreamIndex: subtitleIndex,
    audioStreamIndex: audioStreamIndex,
  );
}

abstract interface class RemotePlaybackPort {
  RemotePlaybackSnapshot? get snapshot;
  bool get blockedBySyncPlay;
  Future<void> play(RemotePlaybackBinding binding);
  Future<void> pause(RemotePlaybackBinding binding);
  Future<void> seek(Duration position, RemotePlaybackBinding binding);
  Future<void> setSubtitle(int index, RemotePlaybackBinding binding);
}

abstract interface class RemotePlaybackSettings {
  Future<RemoteSettings?> readSettings(RemotePlaybackBinding binding);
  Future<void> applySetting(RemoteAction action, RemotePlaybackBinding binding);
}

typedef RemoteSettingsReply =
    Future<void> Function(
      RemoteSettingsRequest request,
      RemotePlaybackBinding binding,
      Future<RemoteSettings?> Function() read,
      bool Function() current,
    );

abstract interface class RemotePlaybackForeground {
  bool get isNativeForeground;
}

abstract interface class RemoteSubtitleSupport {
  bool get supportsSubtitles;
}

/// Revokes unfinished work without invalidating a future explicit opt-in.
abstract interface class RemotePlaybackCancellation {
  void cancelPendingInput();
}

abstract interface class RemoteReceiverApi {
  Future<String?> ownSessionId();
  Future<void> capabilities(bool enabled);
  Future<void> report(PlaybackProgressInfo progress);
}

enum RemoteReceiverState {
  disabled,
  connecting,
  enabled,
  blocked,
  busy,
  disconnected,
  error,
}

/// One explicit opt-in lease on the account's shared Jellyfin socket.
/// No reconnect can replay a previously accepted player mutation.
class RemoteReceiverController {
  RemoteReceiverController({
    required this.api,
    required this.socketFactory,
    required this.socketUri,
    required this.currentUserId,
    required this.player,
    required this.isCurrent,
    this.canOpenItem,
    this.replySettings,
    this.onOpenItem,
    DateTime Function()? now,
    this.progressInterval = const Duration(seconds: 2),
    this.keepAliveInterval = const Duration(seconds: 30),
    this.cleanupTimeout = const Duration(seconds: 2),
  }) : now = now ?? DateTime.now;

  final RemoteSettingsReply? replySettings;
  // Session IDs survive closing/reopening the controller. Query sequences
  // restart on a new panel, so deduplicate read-only challenges by nonce.
  final _queries = <(String, String)>{};
  bool _replying = false;
  final RemoteReceiverApi api;
  final JellyfinSessionSocketFactory socketFactory;
  final Uri socketUri;
  final String currentUserId;
  final RemotePlaybackPort player;
  final bool Function() isCurrent;
  final bool Function()? canOpenItem;
  final Future<void> Function(
    String itemId,
    Duration position,
    bool Function() current,
    bool Function() canReplace,
  )?
  onOpenItem;
  bool _opening = false;
  bool get _canOpen =>
      _ready &&
      !_waitingForRevokedInput &&
      !player.blockedBySyncPlay &&
      onOpenItem != null &&
      canOpenItem?.call() == true;
  // A launcher must be in the foreground even when it already has media.
  // Legacy control-only ports still require a live playback binding.
  bool get _advertisable => onOpenItem == null ? _available : _canOpen;
  final DateTime Function() now;
  final Duration progressInterval;
  final Duration keepAliveInterval;
  final Duration cleanupTimeout;

  final _states = StreamController<RemoteReceiverState>.broadcast(sync: true);
  final _guard = RemoteCommandGuard();
  final _pending = <RemoteControlCommand>[];
  RemoteReceiverState _state = RemoteReceiverState.disabled;
  RemoteReceiverState get state => _state;
  Stream<RemoteReceiverState> get states => _states.stream;
  bool get enabled => _enabled;
  bool _enabled = false;
  bool _closed = false;
  bool _closing = false;
  Future<void>? _closeFuture;
  bool _ready = false;
  int? _drainingGeneration;
  bool _reporting = false;
  bool? _advertised;
  String? _advertisedSessionId;
  int _generation = 0;
  String? _sessionId;
  JellyfinSessionSocket? _socket;
  // Cancelled by _release after moving the lease out of the active generation.
  // ignore: cancel_subscriptions
  StreamSubscription<Object?>? _subscription;
  Timer? _progressTimer;
  Timer? _keepAliveTimer;
  RemotePlaybackSnapshot? _latestReport;
  bool? _desiredCapabilities;
  int _capabilityGeneration = 0;
  String? _capabilitySessionId;
  Completer<void>? _capabilityIdle;

  bool _valid(int generation) =>
      !_closed &&
      !_closing &&
      _enabled &&
      generation == _generation &&
      isCurrent();
  bool get _available =>
      _ready &&
      !_waitingForRevokedInput &&
      !player.blockedBySyncPlay &&
      player.snapshot?.binding.isComplete == true;

  // Revocation suppresses stale commits but does not prove that a native
  // operation stopped. Keep port calls serialized until its Future settles.
  bool get _waitingForRevokedInput =>
      _drainingGeneration != null && _drainingGeneration != _generation;

  void _setState(RemoteReceiverState value) {
    if (_closed || _state == value) return;
    _state = value;
    _states.add(value);
  }

  Future<void> enable() async {
    if (_closed || _closing || _enabled || !isCurrent()) return;
    _enabled = true;
    final generation = ++_generation;
    _setState(RemoteReceiverState.connecting);
    try {
      final socket = socketFactory(socketUri);
      _socket = socket;
      // Subscribe before awaiting readiness: a broadcast socket may already emit.
      _subscription = socket.messages.listen(
        (message) => _receive(message, generation),
        onError: (Object _) => unawaited(_disconnect(generation)),
        onDone: () => unawaited(_disconnect(generation)),
      );
      await socket.ready;
      if (!_valid(generation)) {
        await _disconnect(generation);
        return;
      }
      final sessionId = await api.ownSessionId();
      if (!_valid(generation)) {
        await _disconnect(generation);
        return;
      }
      if (sessionId == null || sessionId.isEmpty) {
        await _disconnect(generation, failed: true);
        return;
      }
      _sessionId = sessionId;
      _ready = true;
      _progressTimer = Timer.periodic(
        progressInterval,
        (_) => _tick(generation),
      );
      _keepAliveTimer = Timer.periodic(keepAliveInterval, (_) {
        if (!_valid(generation)) {
          unawaited(_disconnect(generation));
          return;
        }
        try {
          socket.send('{"MessageType":"KeepAlive"}');
          // Idle sessions have no progress reports. Refresh their opt-in
          // inside the 30-second discovery window, never replay a command.
          if (_canOpen && !_available && _capabilityIdle == null) {
            _clearCapabilityCache();
            _refresh(generation);
          }
        } catch (_) {
          unawaited(_disconnect(generation));
        }
      });
      _refresh(generation);
      if (_valid(generation) && _available) _queueReport(generation);
    } catch (_) {
      await _disconnect(generation, failed: true);
    }
  }

  /// Background browser timers may be suspended before the next heartbeat.
  /// Withdraw or renew discovery immediately without reopening the socket.
  void visibilityChanged() {
    if (_enabled && _ready) _refresh(_generation);
  }

  void _refresh(int generation) {
    if (!_valid(generation) || !_ready) return;
    _setState(
      player.blockedBySyncPlay
          ? RemoteReceiverState.blocked
          : _waitingForRevokedInput
          ? RemoteReceiverState.busy
          : RemoteReceiverState.enabled,
    );
    _capabilities(_advertisable, generation);
  }

  // One physical request and one latest desired value, even on a stalled API.
  // A timed-out cleanup never claims to cancel that request. An open receiver
  // retains its latest desired value; full close stops further requests.
  Future<void> _capabilities(bool value, int generation) {
    // A late cleanup from an older lease must not replace the new lease's
    // pending advertisement, particularly when Jellyfin assigned a new session.
    if (_closed) return Future<void>.value();
    if (!isCurrent() ||
        (value && (!_valid(generation) || !_advertisable)) ||
        (!value && _enabled && _ready && _advertisable)) {
      return _capabilityIdle?.future ?? Future<void>.value();
    }
    _desiredCapabilities = value;
    _capabilityGeneration = generation;
    _capabilitySessionId = _sessionId;
    if (_capabilityIdle == null) {
      final idle = _capabilityIdle = Completer<void>();
      unawaited(_drainCapabilities(idle));
      return idle.future;
    }
    return _capabilityIdle!.future;
  }

  Future<void> _drainCapabilities(Completer<void> idle) async {
    try {
      while (!_closed && _desiredCapabilities != null) {
        final value = _desiredCapabilities!;
        final generation = _capabilityGeneration;
        final sessionId = _capabilitySessionId;
        _desiredCapabilities = null;
        if (!isCurrent() ||
            (value &&
                (!_valid(generation) ||
                    !_advertisable ||
                    sessionId != _sessionId))) {
          continue;
        }
        if (!value && _enabled && _ready && _advertisable) continue;
        if (_advertised == value &&
            (!value || _advertisedSessionId == sessionId)) {
          continue;
        }
        try {
          await api.capabilities(value);
          if (!_closed) {
            _advertised = value;
            _advertisedSessionId = value ? sessionId : null;
          }
        } catch (_) {
          // A timeout may leave the physical request in flight. Its eventual
          // result can differ from this cache, so a later desired true must be
          // sent even when the last confirmed value had also been true.
          _clearCapabilityCache();
          // Keep an already queued latest value. With none queued, the next
          // tick refreshes the current opt-in without an immediate retry loop.
        }
      }
    } finally {
      _capabilityIdle = null;
      idle.complete();
    }
  }

  void _clearCapabilityCache() {
    _advertised = null;
    _advertisedSessionId = null;
  }

  void _tick(int generation) {
    if (!_valid(generation)) {
      unawaited(_disconnect(generation));
      return;
    }
    _refresh(generation);
    if (_valid(generation) && _available) _queueReport(generation);
  }

  void _receive(Object? message, int generation) {
    if (!_valid(generation)) {
      unawaited(_disconnect(generation));
      return;
    }
    if (!_ready || _opening) return;
    if (onOpenItem != null && !_canOpen) {
      _refresh(generation);
      return;
    }
    if (!_available && !_canOpen) {
      _refresh(generation);
      return;
    }
    if (message is String) {
      if (message.length > 32768) return;
      try {
        message = jsonDecode(message);
      } on FormatException {
        return;
      }
    }
    if (_canOpen && _drainingGeneration == null) {
      final previous = player.snapshot?.binding;
      final open = RemoteControlProtocol.parseOpen(
        message,
        userId: currentUserId,
        sessionId: _sessionId!,
        binding: previous,
        now: now(),
      );
      if (open != null) {
        if (_guard.accept(open)) unawaited(_open(open, previous, generation));
        return;
      }
    }
    if (!_available) return;
    if (replySettings != null &&
        !_replying &&
        player is RemotePlaybackSettings) {
      final binding = player.snapshot!.binding;
      final query = RemoteControlProtocol.parseSettingsRequest(
        message,
        userId: currentUserId,
        sessionId: _sessionId!,
        binding: binding,
        now: now(),
      );
      if (query != null) {
        if (_queries.add((query.controllerId, query.requestId))) {
          if (_queries.length > 64) _queries.remove(_queries.first);
          unawaited(_reply(query, binding, generation));
        }
        return;
      }
    }
    final command = RemoteControlProtocol.parse(
      message,
      userId: currentUserId,
      sessionId: _sessionId!,
      binding: player.snapshot!.binding,
      now: now(),
    );
    if (command == null || !_guard.accept(command)) return;
    final category = _category(command.action.type);
    _pending.removeWhere((entry) => _category(entry.action.type) == category);
    _pending.add(command); // Keep only the latest intent per category.
    if (_drainingGeneration == null) unawaited(_drain(generation));
  }

  Future<void> _reply(
    RemoteSettingsRequest query,
    RemotePlaybackBinding binding,
    int generation,
  ) async {
    _replying = true;
    bool current() =>
        _valid(generation) &&
        !_opening &&
        _advertisable &&
        _available &&
        player.snapshot?.binding == binding &&
        query.expiresAt.isAfter(now());
    try {
      if (current()) {
        await replySettings!(
          query,
          binding,
          () async => current()
              ? await (player as RemotePlaybackSettings).readSettings(binding)
              : null,
          current,
        );
      }
    } catch (_) {
      // A missing readback never authorizes fallback or resending a mutation.
    } finally {
      _replying = false;
    }
  }

  Future<void> _open(
    RemoteOpenCommand command,
    RemotePlaybackBinding? previous,
    int generation,
  ) async {
    _opening = true;
    _drainingGeneration = generation;
    _pending.clear();
    // Recheck the old binding through the asynchronous item lookup. The
    // player may be replaced only by the user-approved transition.
    bool current() => _valid(generation) && !player.blockedBySyncPlay;
    bool canReplace() =>
        current() &&
        _canOpen &&
        command.expiresAt.isAfter(now()) &&
        player.snapshot?.binding == previous;
    try {
      if (canReplace()) {
        await onOpenItem!(
          command.itemId,
          command.position,
          current,
          canReplace,
        );
      }
      if (_valid(generation) &&
          player.snapshot?.binding.itemId == command.itemId) {
        _queueReport(generation);
      }
    } catch (_) {
      // No positive acknowledgement on a failed or cancelled item load.
    } finally {
      _opening = false;
      _drainingGeneration = null;
      _refresh(_generation);
    }
  }

  int _category(RemoteActionType type) => switch (type) {
    RemoteActionType.play || RemoteActionType.pause => 0,
    RemoteActionType.seek => 1,
    RemoteActionType.subtitle => 2,
    RemoteActionType.audio => 3,
    RemoteActionType.subtitleOffset => 4,
    RemoteActionType.quality => 5,
  };

  Future<void> _drain(int generation) async {
    _drainingGeneration = generation;
    try {
      while (_valid(generation) && _pending.isNotEmpty) {
        final command = _pending.removeAt(0);
        final snapshot = player.snapshot;
        if (!_available ||
            snapshot?.binding != command.binding ||
            !command.expiresAt.isAfter(now())) {
          continue;
        }
        try {
          switch (command.action.type) {
            case RemoteActionType.play:
              await player.play(command.binding);
            case RemoteActionType.pause:
              await player.pause(command.binding);
            case RemoteActionType.seek:
              final position = command.action.position!;
              final ticks = position.inMicroseconds * 10;
              if (!snapshot!.canSeek ||
                  ticks < 0 ||
                  (snapshot.durationTicks != null &&
                      ticks > snapshot.durationTicks!)) {
                continue;
              }
              await player.seek(position, command.binding);
            case RemoteActionType.audio:
            case RemoteActionType.subtitleOffset:
            case RemoteActionType.quality:
              if (player is! RemotePlaybackSettings) continue;
              await (player as RemotePlaybackSettings).applySetting(
                command.action,
                command.binding,
              );
            case RemoteActionType.subtitle:
              await player.setSubtitle(
                command.action.subtitleIndex!,
                command.binding,
              );
          }
          if (_valid(generation) &&
              _available &&
              player.snapshot?.binding == command.binding) {
            _queueReport(generation);
          }
        } catch (_) {
          // A failed selection is not a confirmed selection of Off.
        }
      }
    } finally {
      if (_drainingGeneration == generation) {
        _drainingGeneration = null;
        _refresh(_generation);
      }
      // A new opt-in can arrive while an old player's callback finishes.
      // A synchronous state listener may already have started its drain.
      if (_drainingGeneration == null &&
          _valid(_generation) &&
          _pending.isNotEmpty) {
        unawaited(_drain(_generation));
      }
    }
  }

  void _queueReport(int generation) {
    if (!_valid(generation) || !_available) return;
    _latestReport = player.snapshot;
    if (!_reporting) unawaited(_drainReports(generation));
  }

  Future<void> _drainReports(int generation) async {
    _reporting = true;
    try {
      while (_valid(generation) && _latestReport != null) {
        final snapshot = _latestReport!;
        _latestReport = null;
        if (!_available || player.snapshot?.binding != snapshot.binding) {
          continue;
        }
        try {
          await api.report(snapshot.toProgress());
        } catch (_) {
          // Do not retry an old progress payload after a connection failure.
        }
      }
    } finally {
      _reporting = false;
      if (_valid(_generation) && _latestReport != null) {
        unawaited(_drainReports(_generation));
      }
    }
  }

  Future<void> _disconnect(int generation, {bool failed = false}) async {
    if (generation != _generation || _closed) return;
    ++_generation;
    _enabled = false;
    await _release(generation);
    if (_generation == generation + 1) {
      _setState(
        failed ? RemoteReceiverState.error : RemoteReceiverState.disconnected,
      );
    }
  }

  Future<void> _release(int generation) async {
    // Revoke before the first await: socket cleanup can outlive this lease,
    // and a late old cleanup must not cancel a new lease's input.
    if (player case RemotePlaybackCancellation cancellation) {
      cancellation.cancelPendingInput();
    }
    _ready = false;
    _sessionId = null;
    _pending.clear();
    _latestReport = null;
    // Opt-out/reconnect revokes pending work, but must not make an already
    // executed envelope replayable while its wire TTL is still valid.
    _progressTimer?.cancel();
    _keepAliveTimer?.cancel();
    _progressTimer = null;
    _keepAliveTimer = null;
    final subscription = _subscription;
    final socket = _socket;
    _subscription = null;
    _socket = null;
    try {
      await subscription?.cancel().timeout(cleanupTimeout);
    } catch (_) {}
    try {
      await socket?.close().timeout(cleanupTimeout);
    } catch (_) {}
    try {
      await _capabilities(false, generation).timeout(cleanupTimeout);
    } catch (_) {
      _clearCapabilityCache();
    }
  }

  Future<void> disable() async {
    if (_closed) return;
    _enabled = false;
    final generation = ++_generation;
    await _release(generation);
    if (_generation == generation) _setState(RemoteReceiverState.disabled);
  }

  Future<void> close() {
    if (_closeFuture != null) return _closeFuture!;
    _closing = true;
    return _closeFuture = _finishClose();
  }

  Future<void> _finishClose() async {
    await disable();
    _closed = true;
    _guard.clear();
    _queries.clear();
    _desiredCapabilities = null;
    _clearCapabilityCache();
    await _states.close();
  }
}
