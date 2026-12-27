import 'dart:async';

import 'remote_control_models.dart';

class _Intent {
  _Intent(this.target, this.action, this.generation);
  final RemoteTarget target;
  final RemoteAction action;
  final int generation;
  final done = Completer<void>();
  void complete() {
    if (!done.isCompleted) done.complete();
  }
}

class _AwaitingReport {
  _AwaitingReport(this.intent, this.baseline, this.acceptedAt, this.readSerial);
  final _Intent intent;
  final RemoteTarget baseline;
  final DateTime acceptedAt;
  final int readSerial;
}

/// A sender with one mutation in flight and one queued intent per command category.
/// Its owner closes the shared API separately after receiver disposal.
class RemoteControlController {
  RemoteControlController({
    required RemoteControlApi api,
    bool Function()? isCurrent,
    DateTime Function()? now,
    this.pollInterval = const Duration(seconds: 2),
    this.confirmationTimeout = const Duration(seconds: 6),
    this.openTimeout = const Duration(seconds: 30),
  }) : _api = api,
       _isCurrent = isCurrent ?? _alwaysCurrent,
       _now = now ?? DateTime.now;

  final RemoteControlApi _api;
  final bool Function() _isCurrent;
  final DateTime Function() _now;
  final Duration pollInterval;
  final Duration confirmationTimeout;
  final Duration openTimeout;
  String? _openingItemId;
  int? _openAfterRead;
  DateTime? _openStarted;
  final _states = StreamController<RemoteControlState>.broadcast(sync: true);
  final _pending = <RemoteActionType, _Intent>{};
  RemoteControlState _state = const RemoteControlState();
  Timer? _poll;
  Timer? _confirmation;
  Future<void>? _refreshing;
  Future<void>? _draining;
  _AwaitingReport? _awaiting;
  int _generation = 0;
  int _readSerial = 0;
  bool _closed = false;
  static const _unchanged = Object();

  RemoteControlState get state => _state;
  Stream<RemoteControlState> get states => _states.stream;
  static bool _alwaysCurrent() => true;
  bool get _current {
    if (_closed) return false;
    try {
      return _isCurrent();
    } catch (_) {
      return false;
    }
  }

  void _emit({
    List<RemoteTarget>? targets,
    Object? target = _unchanged,
    List<RemoteSubtitle>? audioTracks,
    List<RemoteSubtitle>? subtitles,
    RemoteCommandStatus? status,
    Object? failure = _unchanged,
    bool? refreshing,
  }) {
    if (!_current) return;
    _state = RemoteControlState(
      targets: targets == null ? _state.targets : List.unmodifiable(targets),
      target: identical(target, _unchanged)
          ? _state.target
          : target as RemoteTarget?,
      audioTracks: audioTracks == null
          ? _state.audioTracks
          : List.unmodifiable(audioTracks),
      subtitles: subtitles == null
          ? _state.subtitles
          : List.unmodifiable(subtitles),
      status: status ?? _state.status,
      failure: identical(failure, _unchanged)
          ? _state.failure
          : failure as RemoteControlFailure?,
      refreshing: refreshing ?? _state.refreshing,
      openingItemId: _openingItemId,
    );
    _states.add(_state);
  }

  Future<void> start() async {
    if (!_current) return;
    _poll ??= Timer.periodic(pollInterval, (_) => unawaited(_discover()));
    await refresh();
  }

  void _invalidateSelection() {
    _generation++;
    _openingItemId = null;
    _openAfterRead = null;
    _nextSettingsRead = null;
    _openStarted = null;
    if (_api case RemoteControlCancellation cancellation) {
      cancellation.invalidatePending();
    }
    _confirmation?.cancel();
    _confirmation = null;
    _awaiting = null;
    for (final intent in _pending.values) {
      intent.complete();
    }
    _pending.clear();
  }

  bool _sameScope(int generation, RemoteTarget target) =>
      _current &&
      generation == _generation &&
      _state.target?.samePlayback(target) == true;

  Future<void> select(RemoteTarget? target) async {
    if (!_current) return;
    _invalidateSelection();
    RemoteTarget? candidate;
    if (target != null) {
      final matches = _state.targets
          .where((entry) => entry.sameEndpoint(target))
          .toList();
      if (matches.length != 1) {
        _emit(
          target: null,
          subtitles: const [],
          audioTracks: const [],
          status: RemoteCommandStatus.failed,
          failure: const RemoteControlFailure(RemoteFailureCode.stale),
        );
        return;
      }
      candidate = matches.single;
    }
    _emit(
      target: candidate,
      subtitles: const [],
      audioTracks: const [],
      status: RemoteCommandStatus.idle,
      failure: null,
    );
    if (candidate?.canControl == true) {
      await _loadTracks(candidate!, _generation);
    }
  }

  Future<void> _loadTracks(RemoteTarget target, int generation) async {
    final api = _api;
    if (target.supportsSettings) {
      unawaited(_readSettings(target, generation, _readSerial));
    }
    if (!target.supportsSubtitles && !target.supportsAudio) return;
    try {
      final options = api is RemoteSettingsApi
          ? await (api as RemoteSettingsApi).tracks(target)
          : (
              audio: const <RemoteSubtitle>[],
              subtitles: await api.subtitles(target),
            );
      if (_sameScope(generation, target)) {
        _emit(
          subtitles: target.supportsSubtitles ? options.subtitles : const [],
          audioTracks: target.supportsAudio ? options.audio : const [],
        );
      }
    } catch (error) {
      // Track lookup can finish after an unrelated command was rejected.
      if (_sameScope(generation, target) && _state.failure == null) {
        _emit(failure: _safeFailure(error));
      }
    }
  }

  (int, int)? _readingSettings;
  int? _nextSettingsRead;
  Future<void> _readSettings(
    RemoteTarget target,
    int generation,
    int readSerial,
  ) async {
    final api = _api;
    if (api is! RemoteSettingsApi) return;
    // The transport has one settings challenge slot. Keep only the newest
    // selection or the first read that can actually confirm a pending action.
    if (_readingSettings case (final active, final serial)) {
      final waiting = _awaiting;
      if (active != generation ||
          (waiting != null &&
              serial <= waiting.readSerial &&
              readSerial > waiting.readSerial)) {
        _nextSettingsRead = readSerial;
      }
      return;
    }
    bool relevant() =>
        _nextSettingsRead == null &&
        _sameScope(generation, target) &&
        _state.target!.supportsSettings;
    void clearSettings() {
      // A slow challenge can finish after a newer progress poll.
      if (!relevant()) return;
      final latest = _state.targets.where(
        (entry) => entry.samePlayback(target),
      );
      if (latest.length == 1) _emit(target: latest.single);
    }

    _readingSettings = (generation, readSerial);
    try {
      final settings = await (api as RemoteSettingsApi).readSettings(target);
      if (!relevant()) return;
      if (settings == null) {
        clearSettings();
        return;
      }
      final verified = _state.target!.withSettings(settings);
      _emit(target: verified);
      _confirmFrom(verified, readSerial);
    } catch (_) {
      // Loss of a settings reply does not revoke basic playback control.
      clearSettings();
    } finally {
      _readingSettings = null;
      final next = _nextSettingsRead;
      _nextSettingsRead = null;
      final current = _state.target;
      if (_current &&
          next != null &&
          current != null &&
          current.canControl &&
          current.supportsSettings) {
        unawaited(_readSettings(current, _generation, next));
      }
    }
  }

  /// Bind the controls only after a fresh report for a new occurrence of the
  /// requested movie/episode. Never replay a launch on timeout or reconnect.
  Future<void> openItem(
    RemoteTarget target,
    String itemId,
    Duration position,
  ) async {
    if (!_current || _openingItemId != null) return;
    final api = _api;
    final matches = _state.targets.where((t) => t.sameEndpoint(target));
    if (api is! RemoteItemApi ||
        matches.length != 1 ||
        !matches.single.canOpenItem ||
        matches.single.binding != target.binding ||
        !target.canOpenItem ||
        itemId.isEmpty ||
        position.isNegative ||
        _draining != null) {
      _emit(
        status: RemoteCommandStatus.failed,
        failure: const RemoteControlFailure(RemoteFailureCode.invalidTarget),
      );
      return;
    }
    _invalidateSelection();
    final generation = _generation;
    _openingItemId = itemId;
    _openStarted = _now();
    _emit(
      target: matches.single,
      subtitles: const [],
      audioTracks: const [],
      status: RemoteCommandStatus.pending,
      failure: null,
    );
    void fail(RemoteControlFailure failure) {
      if (!_current || generation != _generation) return;
      _invalidateSelection();
      _emit(
        target: null,
        status: failure.code == RemoteFailureCode.timeoutUnknown
            ? RemoteCommandStatus.unknown
            : RemoteCommandStatus.failed,
        failure: failure,
      );
    }

    _confirmation = Timer(
      openTimeout,
      () => fail(const RemoteControlFailure(RemoteFailureCode.timeoutUnknown)),
    );
    try {
      await (api as RemoteItemApi).openItem(target, itemId, position);
      if (!_current || generation != _generation) return;
      _openAfterRead = _readSerial;
      _emit(status: RemoteCommandStatus.accepted);
      await _observeAcceptance(generation, _readSerial);
    } catch (error) {
      fail(_safeFailure(error));
    }
  }

  Future<void> refresh() => _discover(manual: true);

  // A discovery already under way cannot confirm a subsequent command.
  // Wait for it to settle and start one fresh read if no newer poll won.
  Future<void> _observeAcceptance(int generation, int serial) async {
    final active = _refreshing;
    if (active != null) await active;
    if (_current &&
        generation == _generation &&
        serial == _readSerial &&
        (_awaiting?.readSerial == serial || _openAfterRead == serial)) {
      await _discover();
    }
  }

  Future<void> _discover({bool manual = false}) {
    if (!_current) return Future.value();
    final request = _refreshing ??= Future<void>.microtask(
      _refresh,
    ).whenComplete(() => _refreshing = null);
    if (manual && !_state.refreshing) _emit(refreshing: true);
    return request;
  }

  Future<void> _refresh() async {
    if (!_current) return;
    final generation = _generation;
    final readSerial = ++_readSerial;
    try {
      final targets = await _api.discover();
      if (!_current || generation != _generation) return;
      final selected = _state.target;
      if (selected == null) {
        _emit(targets: targets, failure: null);
        return;
      }
      final matches = targets
          .where((entry) => entry.sameEndpoint(selected))
          .toList();
      if (_openingItemId != null) {
        // Session progress may disappear briefly while a renderer is replaced.
        // Never adopt another device, a paused preload, or the previous stream.
        _emit(targets: targets);
        if (matches.length != 1 ||
            _openAfterRead == null ||
            readSerial <= _openAfterRead!) {
          return;
        }
        final fresh = matches.single;
        final report = fresh.lastPlaybackCheckIn;
        final previous = selected.lastPlaybackCheckIn;
        if (!fresh.canControl ||
            fresh.binding!.itemId != _openingItemId ||
            fresh.binding!.playbackId == selected.binding?.playbackId ||
            fresh.paused != false ||
            report == null ||
            (previous != null && !report.isAfter(previous)) ||
            report.isBefore(
              _openStarted!.subtract(const Duration(seconds: 5)),
            )) {
          return;
        }
        _invalidateSelection();
        _emit(
          target: fresh,
          subtitles: const [],
          audioTracks: const [],
          status: RemoteCommandStatus.confirmed,
          failure: null,
        );
        unawaited(_loadTracks(fresh, _generation));
        return;
      }
      if (matches.length != 1) {
        _invalidateSelection();
        _emit(
          targets: targets,
          target: null,
          subtitles: const [],
          audioTracks: const [],
          status: RemoteCommandStatus.failed,
          failure: const RemoteControlFailure(RemoteFailureCode.stale),
        );
        return;
      }
      final fresh = matches.single;
      final changed = fresh.binding != selected.binding;
      if (changed) {
        // A stream renegotiation can issue a new Jellyfin PlaySessionId.
        // Show the new state but never confirm the old command from it.
        final unknown =
            _awaiting != null &&
            fresh.binding?.itemId == selected.binding?.itemId &&
            fresh.binding?.mediaSourceId == selected.binding?.mediaSourceId;
        _invalidateSelection();
        _emit(
          targets: targets,
          target: fresh,
          subtitles: const [],
          audioTracks: const [],
          status: unknown
              ? RemoteCommandStatus.unknown
              : RemoteCommandStatus.idle,
          failure: unknown
              ? const RemoteControlFailure(RemoteFailureCode.timeoutUnknown)
              : null,
        );
        if (fresh.canControl) unawaited(_loadTracks(fresh, _generation));
      } else {
        final query = fresh.supportsSettings && fresh.canControl;
        // Keep the open controls stable during polling. Only a new, bound
        // response can confirm an input, never this retained UI snapshot.
        _emit(
          targets: targets,
          target: query && selected.supportsSettings
              ? fresh.withSettings(selected.settings, verified: false)
              : fresh,
        );
        _confirmFrom(fresh, readSerial);
        if (query) unawaited(_readSettings(fresh, generation, readSerial));
      }
    } catch (error) {
      if (!_current || generation != _generation) return;
      final failure = _safeFailure(error);
      if (const {
        RemoteFailureCode.denied,
        RemoteFailureCode.stale,
        RemoteFailureCode.closed,
        RemoteFailureCode.unsupported,
      }.contains(failure.code)) {
        _invalidateSelection();
        _emit(
          targets: const [],
          target: null,
          subtitles: const [],
          audioTracks: const [],
          status: RemoteCommandStatus.failed,
          failure: failure,
        );
      } else {
        _emit(failure: failure);
      }
    } finally {
      if (_state.refreshing) _emit(refreshing: false);
    }
  }

  static RemoteControlFailure _safeFailure(Object error) =>
      error is RemoteControlFailure
      ? error
      : const RemoteControlFailure(RemoteFailureCode.server);

  void _confirmFrom(RemoteTarget fresh, int readSerial) {
    final waiting = _awaiting;
    if (waiting == null ||
        readSerial <= waiting.readSerial ||
        !fresh.samePlayback(waiting.intent.target)) {
      return;
    }
    final report = fresh.lastPlaybackCheckIn;
    final baseline = waiting.baseline.lastPlaybackCheckIn;
    if (report == null ||
        (baseline != null && !report.isAfter(baseline)) ||
        (baseline == null &&
            report.isBefore(
              waiting.acceptedAt.subtract(const Duration(seconds: 5)),
            ))) {
      return;
    }
    final action = waiting.intent.action;
    final elapsed = _now().difference(waiting.acceptedAt);
    final elapsedTicks = elapsed.isNegative ? 0 : elapsed.inMicroseconds * 10;
    final confirmed = switch (action.type) {
      RemoteActionType.play => fresh.paused == false,
      RemoteActionType.pause => fresh.paused == true,
      RemoteActionType.subtitle =>
        (!fresh.supportsSettings || fresh.settingsVerified) &&
            fresh.subtitleIndex == action.subtitleIndex,
      RemoteActionType.audio =>
        fresh.supportsAudio &&
            (!fresh.supportsSettings || fresh.settingsVerified) &&
            fresh.audioIndex == action.audioIndex,
      RemoteActionType.quality =>
        fresh.settingsVerified && fresh.quality == action.bitrate,
      RemoteActionType.subtitleOffset =>
        fresh.settingsVerified &&
            fresh.subtitleIndex == action.subtitleIndex &&
            fresh.subtitleOffset == action.offset,
      RemoteActionType.seek =>
        fresh.positionTicks != null &&
            (fresh.positionTicks! - action.position!.inMicroseconds * 10)
                    .abs() <=
                20000000 + (fresh.paused == false ? elapsedTicks : 0),
    };
    if (!confirmed) return;
    _confirmation?.cancel();
    _confirmation = null;
    _awaiting = null;
    _emit(status: RemoteCommandStatus.confirmed, failure: null);
  }

  Future<void> dispatch(RemoteAction action) {
    if (!_current || _openingItemId != null) return Future.value();
    final target = _state.target;
    if (target?.canControl != true) {
      _emit(
        status: RemoteCommandStatus.failed,
        failure: const RemoteControlFailure(RemoteFailureCode.invalidTarget),
      );
      return Future.value();
    }
    final key = action.type == RemoteActionType.pause
        ? RemoteActionType.play
        : action.type;
    if (action.type == RemoteActionType.subtitleOffset) {
      if (!target!.supportsSubtitleOffset ||
          (action.subtitleIndex != null &&
              action.subtitleIndex != target.subtitleIndex)) {
        _emit(
          status: RemoteCommandStatus.failed,
          failure: const RemoteControlFailure(RemoteFailureCode.invalidAction),
        );
        return Future.value();
      }
      action = RemoteAction.subtitleOffset(
        action.offset!,
        subtitleIndex: target.subtitleIndex,
      );
    }
    final intent = _Intent(target!, action, _generation);
    _pending.remove(key)?.complete();
    _pending[key] = intent;
    _ensureDrain();
    return intent.done.future;
  }

  void _ensureDrain() {
    if (_draining != null || !_current || _pending.isEmpty) return;
    _draining = Future<void>.microtask(_drain).whenComplete(() {
      _draining = null;
      _ensureDrain();
    });
  }

  Future<void> _drain() async {
    while (_current && _pending.isNotEmpty) {
      final key = _pending.keys.first;
      final intent = _pending.remove(key)!;
      if (!_sameScope(intent.generation, intent.target)) {
        intent.complete();
        continue;
      }
      _confirmation?.cancel();
      _awaiting = null;
      _emit(status: RemoteCommandStatus.pending, failure: null);
      try {
        await _api.send(intent.target, intent.action);
        if (!_sameScope(intent.generation, intent.target)) continue;
        final observed = _api is RemoteControlSendObservation
            ? (_api as RemoteControlSendObservation).lastAcceptedBaseline
            : null;
        final baseline = observed?.samePlayback(intent.target) == true
            ? observed!
            : intent.target;
        final waiting = _AwaitingReport(intent, baseline, _now(), _readSerial);
        _awaiting = waiting;
        _emit(status: RemoteCommandStatus.accepted, failure: null);
        _confirmation = Timer(confirmationTimeout, () {
          if (_sameScope(intent.generation, intent.target) &&
              identical(_awaiting, waiting)) {
            _awaiting = null;
            _emit(
              status: RemoteCommandStatus.unknown,
              failure: const RemoteControlFailure(
                RemoteFailureCode.timeoutUnknown,
              ),
            );
          }
        });
        // Intermediate intents are superseded by the next command. The
        // transport still performs its own preflight for every mutation.
        if (_pending.isEmpty) {
          unawaited(_observeAcceptance(intent.generation, waiting.readSerial));
        }
      } catch (error) {
        if (!_sameScope(intent.generation, intent.target)) continue;
        final failure = _safeFailure(error);
        _emit(
          status: failure.code == RemoteFailureCode.timeoutUnknown
              ? RemoteCommandStatus.unknown
              : RemoteCommandStatus.failed,
          failure: failure,
        );
      } finally {
        intent.complete();
      }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _invalidateSelection();
    _closed = true;
    _poll?.cancel();
    _poll = null;
    unawaited(_states.close());
  }
}
