import 'dart:async';

import 'syncplay_clock.dart';
import 'syncplay_models.dart';

class _InitialQueueIntent {
  _InitialQueueIntent(this.source, this.operation, {this.paused = true});
  final int source;
  final int operation;
  bool paused;
  bool settling = true;
  bool uncertain = false;
}

// Track which operation failed because several operations share error codes.
class _ClockSyncFailure extends SyncPlayFailure {
  const _ClockSyncFailure(super.code);
}

/// A room code is an exact, publicly listable GroupName (`JMS-123456`), not a
/// password or an access grant. Jellyfin authenticates each participant.
///
/// Ports are captured per identity. No network client or player is constructed.
class SyncPlayController {
  SyncPlayController({
    required SyncPlayIdentity identity,
    required SyncPlayApiPort api,
    required SyncPlayPlayerPort player,
    required Stream<Map<String, dynamic>> events,
    SyncPlayClock? clock,
    SyncPlayScheduler? scheduler,
    bool Function()? isPlayerBuffering,
    void Function()? cancelPendingPlayerActions,
    bool Function()? mediaReadiness,
    Duration? Function()? bufferedAhead,
    Duration? Function()? targetBufferedAhead,
    this.slowWaitBudget = const Duration(seconds: 30),
    this.mediaLoadTimeout,
    this.maximumCatchupAttempts = 2,
    this.operationTimeout = const Duration(seconds: 10),
    this.clockPollInterval = const Duration(seconds: 60),
    this.driftCheckInterval = const Duration(seconds: 3),
    this.driftThreshold = const Duration(milliseconds: 500),
    this.maximumDriftCorrection = const Duration(seconds: 30),
  })  : _identity = identity,
        _api = api,
        _player = player,
        _isPlayerBuffering = isPlayerBuffering,
        _cancelPendingPlayerActions = cancelPendingPlayerActions,
        _mediaReadiness = mediaReadiness,
        _bufferedAhead = bufferedAhead,
        _targetBufferedAhead = targetBufferedAhead,
        clock = clock ?? SyncPlayClock(),
        _scheduler = scheduler ?? const SyncPlayTimerScheduler() {
    _listen(events);
  }

  final SyncPlayClock clock;
  final SyncPlayScheduler _scheduler;
  final Duration operationTimeout;
  final Duration clockPollInterval;
  final Duration driftCheckInterval;
  final Duration driftThreshold;
  final Duration maximumDriftCorrection;
  final Duration slowWaitBudget;
  final Duration? mediaLoadTimeout;
  final int maximumCatchupAttempts;
  final bool Function()? _mediaReadiness;
  final Duration? Function()? _bufferedAhead;
  final Duration? Function()? _targetBufferedAhead;
  SyncPlayIdentity _identity;
  SyncPlayApiPort _api;
  SyncPlayPlayerPort _player;
  final bool Function()? _isPlayerBuffering;
  final void Function()? _cancelPendingPlayerActions;
  final _states =
      StreamController<SyncPlayControllerState>.broadcast(sync: true);
  StreamSubscription<Map<String, dynamic>>? _subscription;
  SyncPlayStatus _status = SyncPlayStatus.idle;
  SyncPlayGroup? _group;
  SyncPlayQueue? _queue;
  SyncPlayFailure? _failure;
  bool _connected = true;
  bool _disposed = false;
  bool _loading = false;
  _InitialQueueIntent? _initialQueueIntent;
  bool _needsReady = false;
  bool _buffering = false;
  bool? _lastReportedBuffering;
  bool? _reportingBuffering;
  int? _reportingPlaybackEpoch;
  int? _reportingCommandSerial;
  Future<void>? _bufferReportPump;
  bool _bufferReportWakeup = false;
  int _sourceEpoch = 0;
  int _operation = 0;
  int _playbackEpoch = 0;
  int _remoteDepth = 0;
  int _commandSerial = 0;
  int _participantRefresh = 0;
  Future<void>? _participantRefreshFlight;
  Future<List<SyncPlayGroup>>? _participantRequest;
  String? _expectedGroupId;
  String? _expectedGroupName;
  bool _awaitingConfirmation = false;
  DateTime? _joinedAt;
  DateTime? _lastEmittedAt;
  final Map<String, DateTime> _commandIds = {};
  String? _lastCommandFingerprint;
  Completer<SyncPlayGroup>? _confirmation;
  bool Function()? _automaticRecoveryCurrent;
  SyncPlayCommand? _deferredCommand;
  SyncPlayCancellation? _scheduledCommand;
  SyncPlayCancellation? _clockPoll;
  SyncPlayCancellation? _driftTimer;
  SyncPlayCommand? _anchor;
  int? _clockRequestEpoch;
  int _clockSerial = 0;
  final Set<void Function()> _pendingCalls = {};
  Future<SyncPlayFailure?>? _membershipRest;
  Future<SyncPlayFailure?>? _leaveRest;
  Future<void>? _leaveFlight;
  bool _leaveRequested = false;
  bool get leaveRequested => _leaveRequested;
  Duration? _lastDrift;
  Duration? _lastMeasuredPosition;
  bool _driftBeforeCorrection = false;
  DateTime? _driftObservedAt;
  Duration? _lastCorrection;
  int _correctionCount = 0;
  int _mediaBufferEpoch = 0;
  DateTime? _membershipCheckedAt;
  bool _membershipUncertain = false;
  int get mediaBufferEpoch => _mediaBufferEpoch;
  bool get isLoading => _loading;
  bool? _mediaReadySample;
  Duration? _aheadSample;
  Duration? _targetSample;
  DateTime? _waitStartedAt;
  SyncPlayCancellation? _slowWaitTimer;
  Future<SyncPlayFailure?>? _ignoreWaitRest;
  Future<SyncPlayFailure?>? _bufferPostRest;
  bool _ignoreWaitUncertain = false;
  bool? _ignoreWaitSupported;
  int _ignoreSerial = 0;
  int _catchupAttempts = 0;
  SyncPlayWaitParticipation _waitParticipation =
      SyncPlayWaitParticipation.following;

  bool get _adaptive => _mediaReadiness != null;
  bool get _holdingInitialReady {
    final intent = _initialQueueIntent;
    return intent != null &&
        _current(intent.source, intent.uncertain ? null : intent.operation);
  }

  bool get initialQueueUncertain =>
      _holdingInitialReady && _initialQueueIntent!.uncertain;

  bool get _suppressBufferRequests => const {
        SyncPlayWaitParticipation.ignoring,
        SyncPlayWaitParticipation.ignored,
        SyncPlayWaitParticipation.recovering,
        SyncPlayWaitParticipation.ignoredRecovered,
        SyncPlayWaitParticipation.uncertain,
      }.contains(_waitParticipation);

  bool _sampleMedia() {
    if (!_adaptive) return true;
    try {
      _mediaReadySample = _mediaReadiness!();
      _aheadSample = _bufferedAhead?.call();
      _targetSample = _targetBufferedAhead?.call();
      if (_aheadSample?.isNegative == true) _aheadSample = null;
      if (_targetSample?.isNegative == true) _targetSample = null;
    } catch (_) {
      _mediaReadySample = false;
      _aheadSample = null;
      _targetSample = null;
    }
    return _mediaReadySample == true;
  }

  /// The adapter/coordinator calls this for a real media reload, not position
  /// ticks or ordinary pause/unpause. No player or room command is generated.
  void notifyMediaReloaded() {
    if (_disposed) return;
    _clearDriftSample();
    _mediaBufferEpoch++;
    _mediaReadySample = null;
    _aheadSample = null;
    _targetSample = null;
    _slowWaitTimer?.cancel();
    _slowWaitTimer = null;
    _waitStartedAt = null;
    _catchupAttempts = 0;
    _needsReady = true;
    _armSlowWait();
    _emit();
  }

  /// Policy samples use media time/throughput, never the clock's RTT estimate.
  /// Low ahead only withholds Ready; it does not manufacture a Buffer request.
  Future<void> notifyMediaReadinessChanged() async {
    if (_disposed || !_adaptive) return;
    final previous = _mediaReadySample;
    final ready = _sampleMedia() && !_rawBuffering;
    if (!ready || _loading) {
      _clearDriftSample();
      _armSlowWait();
    } else {
      _slowWaitTimer?.cancel();
      _slowWaitTimer = null;
      _waitStartedAt = null;
      if (previous != true) _needsReady = true;
      if (_suppressBufferRequests &&
          !_ignoreWaitUncertain &&
          _waitParticipation != SyncPlayWaitParticipation.ignoredRecovered) {
        _waitParticipation = SyncPlayWaitParticipation.recovering;
      }
      await _flushBufferReports();
      _drainCommand();
    }
    _emit();
  }

  void _armSlowWait() {
    if (!_adaptive || _disposed || _holdingInitialReady) return;
    final awaitingPlayback = _loading ||
        _needsReady ||
        _buffering ||
        _rawBuffering ||
        _deferredCommand?.type == SyncPlayCommandType.unpause;
    if (!_adaptive ||
        !awaitingPlayback ||
        _disposed ||
        !state.isJoined ||
        !_connected ||
        _queue?.current == null ||
        _slowWaitTimer != null ||
        _ignoreWaitSupported == false ||
        _suppressBufferRequests) {
      return;
    }
    _waitStartedAt ??= clock.now;
    final source = _sourceEpoch, epoch = _playbackEpoch;
    _slowWaitTimer = _scheduler.schedule(slowWaitBudget, () {
      _slowWaitTimer = null;
      if (!_current(source) ||
          epoch != _playbackEpoch ||
          !state.isJoined ||
          !_connected) {
        return;
      }
      if (_loading || _rawBuffering || !_sampleMedia()) {
        unawaited(_ignoreOwnWait());
      }
    });
  }

  Future<void> _ignoreOwnWait() async {
    if (_disposed ||
        _holdingInitialReady ||
        !_connected ||
        !state.isJoined ||
        _suppressBufferRequests ||
        _ignoreWaitSupported == false) {
      return;
    }
    final source = _sourceEpoch, groupId = _group!.groupId;
    final operation = _operation;
    final serial = ++_ignoreSerial;
    final api = _api;
    _waitParticipation = SyncPlayWaitParticipation.ignoring;
    _emit();
    // A late Buffer arriving after IgnoreWait can put even an ignored member's
    // group back into Waiting. Settle the actual previous post before bypass.
    final bufferPost = _bufferPostRest;
    if (bufferPost != null) {
      try {
        final outcome = await _bounded(bufferPost);
        if (outcome != null) throw outcome;
      } catch (error) {
        if (_operation != operation &&
            error is SyncPlayFailure &&
            error.code == SyncPlayFailureCode.disconnected) {
          return; // Local retirement: the actual HTTP future remains tracked.
        }
        if (_current(source) && _group?.groupId == groupId) {
          _ignoreWaitUncertain = true;
          _waitParticipation = SyncPlayWaitParticipation.uncertain;
          _failure = _safeFailure(error);
          _emit();
        }
        return;
      }
      if (!_current(source) ||
          _group?.groupId != groupId ||
          serial != _ignoreSerial ||
          !state.isJoined ||
          !_connected) {
        return;
      }
    }
    if (!_loading && !_rawBuffering && _sampleMedia()) {
      _waitParticipation = SyncPlayWaitParticipation.following;
      _needsReady = true;
      await notifyMediaReadinessChanged();
      return;
    }
    final result = Completer<void>();
    // Track the actual HTTP future before invoking a port. A bounded timeout
    // cannot prove that this session-only mutation stopped on the server.
    _ignoreWaitRest = result.future.then<SyncPlayFailure?>((_) => null,
        onError: (Object error, StackTrace _) => _safeFailure(error));
    Future<void>.sync(() => api.sendRequest(SyncPlayRequest(
            SyncPlayRequestType.setIgnoreWait, {'IgnoreWait': true})))
        .then(result.complete, onError: result.completeError);
    try {
      await _bounded(result.future);
      if (!_current(source) ||
          serial != _ignoreSerial ||
          _group?.groupId != groupId) {
        return;
      }
      _ignoreWaitSupported = true;
      _waitParticipation = SyncPlayWaitParticipation.ignored;
      _needsReady = true;
      await notifyMediaReadinessChanged();
    } catch (error) {
      if (_operation != operation &&
          error is SyncPlayFailure &&
          error.code == SyncPlayFailureCode.disconnected) {
        return; // Leave/reconnect waits for the real acknowledgement below.
      }
      if (!_current(source) ||
          serial != _ignoreSerial ||
          _group?.groupId != groupId) {
        return;
      }
      _failure = _safeFailure(error);
      if (_failure!.code == SyncPlayFailureCode.unsupported ||
          _failure!.code == SyncPlayFailureCode.denied) {
        _ignoreWaitSupported = false;
        _waitParticipation = SyncPlayWaitParticipation.unsupported;
      } else {
        _ignoreWaitUncertain = true;
        _waitParticipation = SyncPlayWaitParticipation.uncertain;
      }
      _emit();
    }
  }

  Future<void> _settleIgnoreMutation() async {
    final bufferPost = _bufferPostRest;
    if (_adaptive && bufferPost != null) {
      final outcome = await _bounded(bufferPost);
      if (outcome != null) {
        throw const SyncPlayFailure(SyncPlayFailureCode.timeoutUnknown);
      }
    }
    final pending = _ignoreWaitRest;
    if (pending == null) return;
    final outcome = await _bounded(pending);
    if (outcome != null &&
        outcome.code != SyncPlayFailureCode.denied &&
        outcome.code != SyncPlayFailureCode.unsupported) {
      throw const SyncPlayFailure(SyncPlayFailureCode.timeoutUnknown);
    }
    // No new membership mutation has been sent while this exact request was
    // unresolved. An actual late ACK can therefore settle the old ambiguity;
    // a transport-level timeout result remains ambiguous and never reaches here.
    _ignoreWaitUncertain = false;
    if (outcome == null && _suppressBufferRequests) {
      _ignoreWaitSupported = true;
      _waitParticipation = SyncPlayWaitParticipation.ignored;
    }
  }

  SyncPlayIdentity get identity => _identity;
  bool get isApplyingRemote => _remoteDepth > 0;
  Stream<SyncPlayControllerState> get states => _states.stream;
  SyncPlayControllerState get state => SyncPlayControllerState(
        status: _status,
        group: _group,
        queue: _queue,
        connected: _connected,
        clockSynchronized: clock.isSynchronized,
        failure: initialQueueUncertain
            ? const SyncPlayFailure(SyncPlayFailureCode.creationUnconfirmed)
            : _failure,
        diagnostics: _diagnostics,
        waitParticipation: _waitParticipation,
        mediaReady: _mediaReadySample,
        bufferedAhead: _aheadSample,
        targetBufferedAhead: _targetSample,
        waitAge: _waitStartedAt == null
            ? null
            : clock.now.difference(_waitStartedAt!),
        catchupAttempts: _catchupAttempts,
        mediaBufferEpoch: _mediaBufferEpoch,
        membershipFreshness: _membershipUncertain
            ? SyncPlayMembershipFreshness.uncertain
            : _membershipCheckedAt == null
                ? SyncPlayMembershipFreshness.unverified
                : clock.now.difference(_membershipCheckedAt!) >
                        const Duration(minutes: 2)
                    ? SyncPlayMembershipFreshness.stale
                    : SyncPlayMembershipFreshness.confirmed,
        membershipCheckAge: _membershipCheckedAt == null
            ? null
            : clock.now.difference(_membershipCheckedAt!),
      );

  SyncPlayDiagnostics get _diagnostics {
    final joined = !_disposed &&
        _connected &&
        _status == SyncPlayStatus.joined &&
        _group != null;
    final estimate = joined ? clock.estimate : null;
    final observed = _driftObservedAt;
    final age = observed == null ? null : clock.now.difference(observed);
    final driftCurrent = estimate != null &&
        _anchor?.type == SyncPlayCommandType.unpause &&
        !_loading &&
        !_buffering &&
        !_rawBuffering &&
        _playerMatchesQueue() &&
        _player.isPlaying &&
        age != null &&
        !age.isNegative &&
        age <= driftCheckInterval * 2;
    return SyncPlayDiagnostics(
      networkRoundTrip: estimate?.networkRoundTrip,
      clockOffset: estimate?.offset,
      clockSampleAge: estimate?.age,
      playbackDrift: driftCurrent ? _lastDrift : null,
      driftSampleAge: driftCurrent ? age : null,
      driftBeforeCorrection: driftCurrent && _driftBeforeCorrection,
      lastCorrection: joined ? _lastCorrection : null,
      correctionCount: joined ? _correctionCount : 0,
    );
  }

  void _emit() {
    if (!_states.isClosed) _states.add(state);
  }

  bool _current(int source, [int? operation]) =>
      !_disposed &&
      source == _sourceEpoch &&
      (operation == null || operation == _operation);

  void _listen(Stream<Map<String, dynamic>> events) {
    final source = _sourceEpoch;
    _subscription = events.listen((event) {
      if (_current(source) && _connected) _handleEvent(event);
    }, onError: (Object error, StackTrace stack) {
      if (!_current(source)) return;
      if (error is SyncPlayFailure &&
          error.code == SyncPlayFailureCode.protocol) {
        _failure = error;
        _emit();
      } else {
        setConnected(false);
      }
    }, onDone: () {
      if (_current(source)) setConnected(false);
    });
  }

  Future<T> _bounded<T>(Future<T> task, {Duration? timeoutDuration}) {
    final result = Completer<T>();
    late SyncPlayCancellation timeout;
    late void Function() cancel;
    void completeError(Object error, [StackTrace? stack]) {
      if (result.isCompleted) return;
      timeout.cancel();
      _pendingCalls.remove(cancel);
      result.completeError(error, stack);
    }

    cancel = () =>
        completeError(const SyncPlayFailure(SyncPlayFailureCode.disconnected));
    timeout = _scheduler.schedule(
        timeoutDuration ?? operationTimeout,
        () => completeError(
            const SyncPlayFailure(SyncPlayFailureCode.timeoutUnknown)));
    _pendingCalls.add(cancel);
    task.then((value) {
      if (!result.isCompleted) {
        timeout.cancel();
        _pendingCalls.remove(cancel);
        result.complete(value);
      }
    },
        onError: (Object error, StackTrace stack) =>
            completeError(error, stack));
    return result.future;
  }

  SyncPlayFailure _safeFailure(Object error) => error is SyncPlayFailure
      ? error
      : SyncPlayFailure(error is TimeoutException
          ? SyncPlayFailureCode.timeoutUnknown
          : SyncPlayFailureCode.server);

  Future<T> _membershipRequest<T>(Future<T> Function() request) {
    final result = Completer<T>();
    // Install tracking BEFORE invoking a port: a synchronous WS confirmation
    // can cause the user to stop while New/Join has not returned its response.
    _membershipRest = result.future.then<SyncPlayFailure?>((_) => null,
        onError: (Object error, StackTrace _) => _safeFailure(error));
    Future<T>.sync(request).then(result.complete,
        onError: (Object error, StackTrace stack) =>
            result.completeError(error, stack));
    return result.future;
  }

  bool _canBegin({bool reconnect = false}) {
    if (_disposed) return false;
    if (!_connected) {
      _failure = const SyncPlayFailure(SyncPlayFailureCode.disconnected);
      _emit();
      return false;
    }
    if (!reconnect && _status != SyncPlayStatus.idle) {
      _failure = const SyncPlayFailure(SyncPlayFailureCode.busy);
      _emit();
      return false;
    }
    return true;
  }

  String? _roomName(String code) {
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      _failure = const SyncPlayFailure(SyncPlayFailureCode.invalidCode);
      _emit();
      return null;
    }
    return 'JMS-$code';
  }

  int _begin(SyncPlayStatus status, String name,
      {String? groupId, bool preserveQueue = false}) {
    _automaticRecoveryCurrent = null;
    _operation++;
    _status = status;
    _failure = null;
    _expectedGroupName = name;
    _expectedGroupId = groupId;
    _awaitingConfirmation = false;
    _confirmation = Completer<SyncPlayGroup>();
    // A WS denial can precede the REST acknowledgement. Attach an error handler
    // now rather than allowing an unhandled asynchronous error while awaiting it.
    unawaited(_confirmation!.future.then<void>((_) {}, onError: (Object _) {}));
    _invalidatePlayback();
    if (!preserveQueue) _queue = null;
    _joinedAt = null;
    _emit();
    return _operation;
  }

  Future<void> createRoom(String code, {bool? startPaused}) async {
    final name = _roomName(code);
    if (name == null || !_canBegin()) return;
    final source = _sourceEpoch;
    final op = _begin(SyncPlayStatus.creating, name);
    _initialQueueIntent = startPaused == null
        ? null
        : _InitialQueueIntent(source, op, paused: startPaused);
    var sent = false;
    try {
      final groups = await _bounded(_api.listGroups());
      if (!_current(source, op)) return;
      if (groups.any((group) => group.groupName == name)) {
        throw const SyncPlayFailure(SyncPlayFailureCode.ambiguousCode);
      }
      _awaitingConfirmation = true;
      sent = true;
      final group =
          await _bounded(_membershipRequest(() => _api.newGroup(name)));
      if (!_current(source, op) || state.isJoined) return;
      if (group == null) {
        // Legacy New returns only HTTP 204. Keep waiting for the matching
        // authenticated GroupJoined; never infer a room from the request/code.
        await _bounded(_confirmation!.future);
        return;
      }
      if (group.groupName != name) {
        throw const FormatException('Unexpected room');
      }
      _confirmGroup(group);
    } catch (error) {
      if (_current(source, op) && !state.isJoined) {
        _operationFailed(error, sent);
      }
    }
  }

  Future<void> joinRoom(String code, {String? expectedGroupId}) async {
    final name = _roomName(code);
    if (name == null || !_canBegin()) return;
    final source = _sourceEpoch;
    final op = _begin(SyncPlayStatus.joining, name);
    var sent = false;
    try {
      final groups = await _bounded(_api.listGroups());
      if (!_current(source, op)) return;
      final matches = groups.where((group) => group.groupName == name).toList();
      if (matches.isEmpty) {
        throw const SyncPlayFailure(SyncPlayFailureCode.noGroup);
      }
      if (matches.length != 1) {
        throw const SyncPlayFailure(SyncPlayFailureCode.ambiguousCode);
      }
      if (expectedGroupId != null &&
          syncPlayId(matches.single.groupId) != syncPlayId(expectedGroupId)) {
        throw const SyncPlayFailure(SyncPlayFailureCode.noGroup);
      }
      _expectedGroupId = syncPlayId(matches.single.groupId);
      _awaitingConfirmation = true;
      sent = true;
      await _bounded(
          _membershipRequest(() => _api.joinGroup(_expectedGroupId!)));
      if (!_current(source, op) || state.isJoined) return;
      await _bounded(_confirmation!.future);
    } catch (error) {
      if (_current(source, op) && !state.isJoined) {
        _operationFailed(error, sent);
      }
    }
  }

  void _operationFailed(Object error, bool sent) {
    if (!_awaitingConfirmation &&
        _status == SyncPlayStatus.idle &&
        const {SyncPlayFailureCode.denied, SyncPlayFailureCode.noGroup}
            .contains(_failure?.code)) {
      return; // A conclusive WS denial is stronger than an ambiguous HTTP reply.
    }
    _failure = error is FormatException
        ? const SyncPlayFailure(SyncPlayFailureCode.protocol)
        : _safeFailure(error);
    _status = sent &&
            !const {SyncPlayFailureCode.denied, SyncPlayFailureCode.noGroup}
                .contains(_failure!.code)
        ? SyncPlayStatus.unknown
        : SyncPlayStatus.idle;
    if (_status != SyncPlayStatus.unknown) {
      _awaitingConfirmation = false;
      _group = null;
    }
    _emit();
  }

  void _confirmGroup(SyncPlayGroup group) {
    final id = syncPlayId(group.groupId);
    if (_leaveRequested ||
        !_awaitingConfirmation ||
        _automaticRecoveryCurrent?.call() == false ||
        group.groupName != _expectedGroupName ||
        (_expectedGroupId != null && id != _expectedGroupId)) {
      return;
    }
    _expectedGroupId = id;
    _group = group;
    _joinedAt = group.lastUpdatedAt;
    _membershipCheckedAt = clock.now;
    _membershipUncertain = false;
    _status = SyncPlayStatus.joined;
    _failure = null;
    _awaitingConfirmation = false;
    if (_playerMatchesQueue()) _needsReady = true;
    if (!(_confirmation?.isCompleted ?? true)) _confirmation!.complete(group);
    _emit();
    unawaited(synchronizeClock());
  }

  Future<void> leaveRoom() {
    if (_disposed || _status == SyncPlayStatus.idle) {
      return Future<void>.value();
    }
    _leaveRequested = true;
    final existing = _leaveFlight;
    if (existing != null) return existing;
    final result = Completer<void>();
    final task = result.future;
    _leaveFlight = task;
    unawaited(_finishLeave().then<void>((_) {
      if (identical(_leaveFlight, task)) _leaveFlight = null;
      result.complete();
    }, onError: (Object error, StackTrace stack) {
      if (identical(_leaveFlight, task)) _leaveFlight = null;
      result.completeError(error, stack);
    }));
    return task;
  }

  Future<void> _finishLeave() async {
    final source = _sourceEpoch;
    final op = ++_operation;
    final pending = _membershipRest;
    _awaitingConfirmation = false;
    if (!(_confirmation?.isCompleted ?? true)) {
      _confirmation!.completeError(
          const SyncPlayFailure(SyncPlayFailureCode.disconnected));
    }
    for (final cancel in _pendingCalls.toList()) {
      cancel();
    }
    _status = SyncPlayStatus.leaving;
    _invalidatePlayback();
    _clockPoll?.cancel();
    _clockPoll = null;
    _clockRequestEpoch = null;
    _emit();
    try {
      // One budget covers prior mutations and Leave together. Sequential
      // per-request timeouts must not keep the UI in a pending state for
      // several budgets; the real request remains tracked for its late ACK.
      await _bounded(_settleLeave(source, op, pending));
    } catch (error) {
      if (_current(source, op)) {
        _failure = _safeFailure(error);
        _status = SyncPlayStatus.unknown;
        _emit();
      }
    }
  }

  Future<void> _settleLeave(
      int source, int op, Future<SyncPlayFailure?>? pending) async {
    // Leave is authenticated HTTP and does not require a live room socket.
    // A lost websocket must not force the user through reconnect or rejoin.
    await _settleIgnoreMutation();
    if (!_current(source, op)) return;
    if (pending != null) {
      final outcome = await pending;
      if (!_current(source, op)) return;
      if (outcome != null &&
          outcome.code != SyncPlayFailureCode.denied &&
          outcome.code != SyncPlayFailureCode.noGroup) {
        throw const SyncPlayFailure(SyncPlayFailureCode.timeoutUnknown);
      }
    } else if (_group == null) {
      _clearMembership();
      return;
    }
    var rest = _leaveRest;
    if (rest == null) {
      final result = Completer<void>();
      rest = result.future.then<SyncPlayFailure?>((_) => null,
          onError: (Object error, StackTrace _) => _safeFailure(error));
      _leaveRest = rest;
      final request = rest;
      // A timeout retires this await, not the real Leave request. Keep the
      // intent and settle a late acknowledgement without ever issuing Join.
      unawaited(request.then<void>((failure) {
        if (!_current(source) ||
            !_leaveRequested ||
            !identical(_leaveRest, request)) {
          return;
        }
        if (failure == null) {
          _clearMembership();
        } else {
          _leaveRest =
              null; // The actual request ended; explicit retry may act.
          _failure = failure;
          _status = SyncPlayStatus.unknown;
          _emit();
        }
      }));
      Future<void>.sync(_api.leaveGroup)
          .then(result.complete, onError: result.completeError);
    }
    final outcome = await rest;
    if (outcome != null) throw outcome;
    if (_current(source, op)) _clearMembership();
  }

  void _clearMembership() {
    _initialQueueIntent = null;
    _invalidatePlayback();
    _clockPoll?.cancel();
    _clockPoll = null;
    _clockRequestEpoch = null;
    _group = null;
    _membershipCheckedAt = null;
    _membershipUncertain = false;
    _queue = null;
    _joinedAt = null;
    _expectedGroupId = null;
    _expectedGroupName = null;
    _membershipRest = null;
    _leaveRest = null;
    _leaveFlight = null;
    _leaveRequested = false;
    _ignoreWaitRest = null;
    _bufferPostRest = null;
    _ignoreWaitUncertain = false;
    _waitParticipation = SyncPlayWaitParticipation.following;
    _awaitingConfirmation = false;
    _status = SyncPlayStatus.idle;
    _failure = null;
    _emit();
  }

  void setConnected(bool connected) {
    if (_disposed || _connected == connected) return;
    _connected = connected;
    _operation++;
    _invalidatePlayback();
    _clockPoll?.cancel();
    _clockPoll = null;
    _clockRequestEpoch = null;
    clock.reset();
    for (final cancel in _pendingCalls.toList()) {
      cancel();
    }
    _status = _group != null || _expectedGroupName != null
        ? SyncPlayStatus.disconnected
        : SyncPlayStatus.idle;
    _failure = connected
        ? null
        : const SyncPlayFailure(SyncPlayFailureCode.disconnected);
    _emit();
  }

  /// Rejoin the last exact group after reconnect; never issues New automatically.
  Future<void> reconnect(
      {bool automatic = false, bool Function()? isRecoveryCurrent}) async {
    if (_leaveRequested) {
      if (!automatic) await leaveRoom();
      return;
    }
    if (initialQueueUncertain) {
      return; // Rejoining cannot order an unknown old Queue/Pause mutation.
    }
    if (automatic &&
        (_group == null ||
            const {
              SyncPlayFailureCode.denied,
              SyncPlayFailureCode.noGroup,
              SyncPlayFailureCode.protocol,
              SyncPlayFailureCode.unsupported
            }.contains(_failure?.code))) {
      return;
    }
    if (!_canBegin(reconnect: true) ||
        (_status != SyncPlayStatus.disconnected &&
            _status != SyncPlayStatus.unknown)) {
      return;
    }
    final id = _group?.groupId ?? _expectedGroupId;
    final name = _group?.groupName ?? _expectedGroupName;
    if (name == null) return;
    final source = _sourceEpoch;
    final pending = _membershipRest;
    final op = _begin(SyncPlayStatus.joining, name,
        groupId: id, preserveQueue: _group != null && _playerMatchesQueue());
    _automaticRecoveryCurrent = automatic ? isRecoveryCurrent : null;
    bool current() =>
        _current(source, op) &&
        (!automatic || isRecoveryCurrent?.call() != false);
    try {
      var previousRequestAmbiguous = false;
      await _settleIgnoreMutation();
      if (!current()) return;
      if (pending != null) {
        // A list can be empty while the previous New/Join is still being
        // processed. Settle that exact request before treating absence as
        // conclusive, otherwise another New could create a duplicate room.
        final outcome = await _bounded(pending);
        if (!current()) return;
        previousRequestAmbiguous = outcome != null &&
            outcome.code != SyncPlayFailureCode.denied &&
            outcome.code != SyncPlayFailureCode.noGroup;
        // A timed-out transport result does not prove whether Join happened.
        // Automatic recovery never repeats that uncertain mutation.
        if (automatic && outcome != null) throw outcome;
      }
      if (automatic) {
        // Visibility only confirms that this exact retained target is still
        // available. Membership still requires the subsequent GroupJoined.
        final matches = (await _bounded(_api.listGroups()))
            .where((group) => group.groupId == id && group.groupName == name)
            .toList();
        if (!current()) return;
        if (matches.length != 1) {
          throw SyncPlayFailure(matches.isEmpty
              ? SyncPlayFailureCode.noGroup
              : SyncPlayFailureCode.ambiguousCode);
        }
      }
      if (_expectedGroupId == null) {
        final matches = (await _bounded(_api.listGroups()))
            .where((group) => group.groupName == name)
            .toList();
        if (!current()) return;
        if (matches.length != 1) {
          throw SyncPlayFailure(matches.isEmpty
              ? previousRequestAmbiguous
                  ? SyncPlayFailureCode.timeoutUnknown
                  : SyncPlayFailureCode.noGroup
              : SyncPlayFailureCode.ambiguousCode);
        }
        _expectedGroupId = syncPlayId(matches.single.groupId);
      }
      _awaitingConfirmation = true;
      await _bounded(
          _membershipRequest(() => _api.joinGroup(_expectedGroupId!)));
      if (current() && !state.isJoined) {
        await _bounded(_confirmation!.future);
      }
    } catch (error) {
      if (_current(source, op) && !state.isJoined) {
        if (automatic) {
          // Keep the last-known room for explicit recovery. Neither absence
          // from List nor an ambiguous request authorizes leaving/recreating it.
          if (!const {SyncPlayFailureCode.denied, SyncPlayFailureCode.noGroup}
              .contains(_failure?.code)) {
            _failure = _safeFailure(error);
          }
          _status = SyncPlayStatus.unknown;
          _awaitingConfirmation = false;
          _emit();
        } else {
          _operationFailed(error, true);
        }
      }
    } finally {
      if (automatic &&
          _current(source, op) &&
          !current() &&
          _status == SyncPlayStatus.joining) {
        _awaitingConfirmation = false;
        _status = SyncPlayStatus.unknown;
        _failure = const SyncPlayFailure(SyncPlayFailureCode.timeoutUnknown);
        _emit();
      }
      if (identical(_automaticRecoveryCurrent, isRecoveryCurrent)) {
        _automaticRecoveryCurrent = null;
      }
    }
  }

  Future<void> switchIdentity({
    required SyncPlayIdentity identity,
    required SyncPlayApiPort api,
    required Stream<Map<String, dynamic>> events,
    SyncPlayPlayerPort? player,
  }) async {
    if (_disposed) return;
    _participantRequest = null;
    _participantRefreshFlight = null;
    _automaticRecoveryCurrent = null;
    _sourceEpoch++;
    _operation++;
    _invalidatePlayback();
    _clockPoll?.cancel();
    _clockPoll = null;
    _clockRequestEpoch = null;
    for (final cancel in _pendingCalls.toList()) {
      cancel();
    }
    final previous = _subscription;
    _identity = identity;
    _api = api;
    if (player != null) _player = player;
    clock.reset();
    _connected = true;
    _failure = null;
    _membershipRest = null;
    _ignoreWaitRest = null;
    _bufferPostRest = null;
    _ignoreWaitUncertain = false;
    _ignoreWaitSupported = null;
    _ignoreSerial++;
    _remoteDepth = 0;
    _clearMembership();
    _listen(events);
    await previous?.cancel();
  }

  Future<void> synchronizeClock() async {
    if (_disposed ||
        !_connected ||
        !state.isJoined ||
        _clockRequestEpoch != null) {
      return;
    }
    final source = _sourceEpoch, op = _operation;
    final flight = ++_clockSerial;
    _clockRequestEpoch = flight;
    final sent = clock.now;
    try {
      final time = await _bounded(_api.getServerTime());
      if (!_current(source, op) || !_connected || !state.isJoined) return;
      if (!clock.recordSample(
          sentAt: sent, receivedAt: clock.now, serverTime: time)) {
        throw const SyncPlayFailure(SyncPlayFailureCode.clock);
      }
      await _bounded(_api.sendRequest(SyncPlayRequest(SyncPlayRequestType.ping,
          {'Ping': (clock.ping.inMicroseconds / 1000).round()})));
      if (!_current(source, op)) return;
      if (_failure is _ClockSyncFailure) _failure = null;
      _emit();
      if (_needsReady && !_loading) await reportReady();
      _drainCommand();
    } catch (error) {
      if (_current(source, op)) {
        _failure = _ClockSyncFailure(_safeFailure(error).code);
        _emit();
      }
    } finally {
      if (_clockRequestEpoch == flight) _clockRequestEpoch = null;
      if (_current(source, op)) {
        _clockPoll?.cancel();
        if (state.isJoined && _connected) {
          _clockPoll = _scheduler.schedule(clockPollInterval, () {
            _clockPoll = null;
            unawaited(synchronizeClock());
          });
        }
        _drainCommand();
      }
    }
  }

  Future<void> requestPause({bool userInitiated = false}) =>
      _requestPlaybackIntent(true, userInitiated);
  Future<void> requestUnpause({bool userInitiated = false}) =>
      _requestPlaybackIntent(false, userInitiated);

  Future<void> _requestPlaybackIntent(bool paused, bool userInitiated) async {
    final intent = _initialQueueIntent;
    if (userInitiated && intent != null && _holdingInitialReady) {
      // A bounded timeout does not cancel the real HTTP mutation. Contradicting
      // it could let a late Pause overwrite Play or restart the initial queue.
      // Keep the safe error/paused state until Leave retires this membership.
      if (intent.uncertain) return;
      intent.paused = paused;
      // Keep explicit changes ordered behind SetNewQueue and any already-sent
      // Pause. Otherwise a late initial Pause could overwrite a newer Play.
      if (!intent.settling) {
        intent.settling = true;
        await _settleInitialQueueIntent(intent);
      }
      return;
    }
    await _request(
        SyncPlayRequest(
            paused ? SyncPlayRequestType.pause : SyncPlayRequestType.unpause),
        userInitiated: userInitiated);
  }

  Future<void> requestSeek(Duration position,
      {bool userInitiated = false}) async {
    try {
      await _request(
          SyncPlayRequest(SyncPlayRequestType.seek,
              {'PositionTicks': syncPlayTicks(position)}),
          userInitiated: userInitiated);
    } on FormatException {
      _failure = const SyncPlayFailure(SyncPlayFailureCode.protocol);
      _emit();
    }
  }

  Future<bool> setQueue(List<String> mediaIds,
      {int startIndex = 0,
      Duration position = Duration.zero,
      bool startPaused = false,
      bool userInitiated = false}) async {
    try {
      if (mediaIds.isEmpty || startIndex < 0 || startIndex >= mediaIds.length) {
        throw const FormatException('Invalid queue');
      }
      final ids = mediaIds.map(syncPlayId).toList();
      final existingIntent = _initialQueueIntent;
      final intent = existingIntent != null && _holdingInitialReady
          ? existingIntent
          : startPaused
              ? _InitialQueueIntent(_sourceEpoch, _operation)
              : null;
      _initialQueueIntent = intent;
      final accepted = await _request(
          SyncPlayRequest(SyncPlayRequestType.setNewQueue, {
            'PlayingQueue': ids,
            'PlayingItemPosition': startIndex,
            'StartPositionTicks': syncPlayTicks(position),
          }),
          requireClock: false,
          userInitiated: intent != null || userInitiated);
      if (intent != null) {
        if (accepted && _current(intent.source, intent.operation)) {
          // SetNewQueue makes Jellyfin's Waiting state resume by default.
          // Preserve a paused creator before the first Ready can start it.
          await _settleInitialQueueIntent(intent, acknowledgedPause: false);
        } else {
          _markInitialQueueUncertain(intent);
          intent.settling = false;
        }
      }
      return accepted && !initialQueueUncertain;
    } on FormatException {
      _failure = const SyncPlayFailure(SyncPlayFailureCode.protocol);
      _emit();
      return false;
    }
  }

  Future<void> _settleInitialQueueIntent(_InitialQueueIntent intent,
      {bool? acknowledgedPause}) async {
    bool current() =>
        identical(intent, _initialQueueIntent) &&
        _current(intent.source, intent.operation) &&
        state.isJoined;
    try {
      var serverPaused = acknowledgedPause;
      while (current() && intent.paused != serverPaused) {
        final paused = intent.paused;
        final accepted = await _request(
            SyncPlayRequest(paused
                ? SyncPlayRequestType.pause
                : SyncPlayRequestType.unpause),
            requireClock: false,
            userInitiated: true);
        if (!accepted || !current()) {
          if (!accepted) _markInitialQueueUncertain(intent);
          return;
        }
        serverPaused = paused;
      }
      if (!current()) return;
      _initialQueueIntent = null;
      unawaited(reportReady());
      _drainCommand();
    } finally {
      intent.settling = false;
    }
  }

  void _markInitialQueueUncertain(_InitialQueueIntent intent) {
    intent.uncertain = true;
    if (identical(intent, _initialQueueIntent) &&
        _current(intent.source) &&
        !_leaveRequested) {
      _emit();
    }
  }

  Future<bool> _request(SyncPlayRequest request,
      {bool report = false,
      bool requireClock = true,
      bool userInitiated = false}) async {
    if (initialQueueUncertain) return false;
    // Backend callbacks must not echo a server command. An explicit user action
    // remains valid while that command's asynchronous player work is pending.
    if (_disposed || (!report && !userInitiated && isApplyingRemote)) {
      return false;
    }
    if (!state.isJoined ||
        !_connected ||
        (requireClock && !clock.isSynchronized)) {
      _failure = SyncPlayFailure(!_connected
          ? SyncPlayFailureCode.disconnected
          : SyncPlayFailureCode.clock);
      _emit();
      return false;
    }
    final source = _sourceEpoch, op = _operation;
    try {
      await _bounded(_api.sendRequest(request));
      return _current(source, op) && state.isJoined;
    } catch (error) {
      if (_current(source, op)) {
        _failure = _safeFailure(error);
        _emit();
      }
      return false;
    }
  }

  Future<void> reportBuffering(bool buffering) async {
    try {
      if (_disposed || !state.isJoined) return;
      // A true edge has already passed the player's sustained-wait debounce.
      // The raw probe is authoritative when available; it never creates a
      // Buffer request on its own, and short seek pulses need no group pause.
      _buffering = buffering;
      if (buffering) _clearDriftSample(notify: true);
      if (_adaptive && (buffering || !_sampleMedia())) _armSlowWait();
      if (!buffering &&
          (_lastReportedBuffering != false || _reportingBuffering == true)) {
        _needsReady = true;
      }
      await _flushBufferReports();
    } catch (_) {
      if (!_disposed) {
        _failure = const SyncPlayFailure(SyncPlayFailureCode.player);
        _emit();
      }
    }
  }

  Future<void> reportReady() async {
    if (_disposed || !state.isJoined) return;
    // Pure protocol clients without a raw backend probe explicitly declare
    // readiness here. Production clients retain the actual probe's result.
    if (_isPlayerBuffering == null) _buffering = false;
    if (_reportingBuffering != false ||
        _reportingPlaybackEpoch != _playbackEpoch ||
        _reportingCommandSerial != _commandSerial) {
      _needsReady = true;
    }
    await _flushBufferReports();
  }

  bool get _rawBuffering => _isPlayerBuffering?.call() ?? _buffering;

  Future<void> _flushBufferReports() async {
    if (_holdingInitialReady) return;
    final active = _bufferReportPump;
    if (active != null) {
      _bufferReportWakeup = true;
      return active;
    }
    if (_disposed || _loading || !state.canControl || !_playerMatchesQueue()) {
      return;
    }
    final completed = Completer<void>();
    _bufferReportPump = completed.future;
    try {
      do {
        _bufferReportWakeup = false;
        if (!_disposed &&
            !_loading &&
            state.canControl &&
            _playerMatchesQueue()) {
          final succeeded = await _sendBufferReports(
              _sourceEpoch, _playbackEpoch, _queue!.current!.playlistItemId);
          if (!succeeded) break;
        }
      } while (_bufferReportWakeup && !_disposed);
    } finally {
      // Release waiters only after retiring the pump. A new item's loader may
      // be waiting here, and its remote-completion callback must start a fresh
      // readiness drain rather than attach to an already completed old send.
      _bufferReportPump = null;
      completed.complete();
    }
  }

  Future<bool> _sendBufferReports(int source, int epoch, String queueId) async {
    final api = _api;
    try {
      while (_current(source) &&
          epoch == _playbackEpoch &&
          !_loading &&
          state.canControl &&
          _playerMatchesQueue() &&
          _queue!.current!.playlistItemId == queueId) {
        final raw = _rawBuffering;
        final mediaReady = _sampleMedia();
        if (_adaptive && (_loading || raw || !mediaReady)) _armSlowWait();
        if (!raw && _buffering) {
          _buffering = false;
          if (_lastReportedBuffering == true) _needsReady = true;
        }
        final buffering = _buffering && raw;
        if (buffering) {
          if (_suppressBufferRequests) return true;
          if (_lastReportedBuffering == true) return true;
        } else {
          if (raw || !mediaReady || isApplyingRemote || !_needsReady) {
            return true;
          }
          _slowWaitTimer?.cancel();
          _slowWaitTimer = null;
          _waitStartedAt = null;
          _needsReady = false;
        }
        _reportingBuffering = buffering;
        _reportingPlaybackEpoch = epoch;
        _reportingCommandSerial = _commandSerial;
        final post = Future<void>.sync(() => api.sendRequest(SyncPlayRequest(
                buffering
                    ? SyncPlayRequestType.buffering
                    : SyncPlayRequestType.ready,
                {
                  'When': clock.serverNow.toIso8601String(),
                  'PositionTicks': syncPlayTicks(_player.position),
                  'IsPlaying': _player.isPlaying,
                  'PlaylistItemId': queueId,
                })));
        if (_adaptive) {
          _bufferPostRest = post.then<SyncPlayFailure?>((_) => null,
              onError: (Object error, StackTrace _) => _safeFailure(error));
        }
        await _bounded(post);
        if (!_current(source) || epoch != _playbackEpoch) return true;
        _lastReportedBuffering = buffering;
      }
      return true;
    } catch (error) {
      if (_current(source) && epoch == _playbackEpoch) {
        _failure = _safeFailure(error);
        _emit();
      }
      // A failed or ambiguous POST is not automatically retried.
      return false;
    } finally {
      _reportingBuffering = null;
      _reportingPlaybackEpoch = null;
      _reportingCommandSerial = null;
    }
  }

  void _finishRemote(int source) {
    if (source != _sourceEpoch) return;
    _remoteDepth--;
    if (!isApplyingRemote) unawaited(_flushBufferReports());
  }

  void _cancelPlayerActions() {
    try {
      _cancelPendingPlayerActions?.call();
    } catch (_) {
      // Cleanup cannot replace the safe player failure with callback details.
    }
  }

  bool _playerMatchesQueue() =>
      _queue?.current != null &&
      _player.mediaId == _queue!.current!.mediaId &&
      _player.playlistItemId == _queue!.current!.playlistItemId;

  void _handleEvent(Map<String, dynamic> event) {
    try {
      switch (event['MessageType']) {
        case 'SyncPlayCommand':
          _receiveCommand(SyncPlayCommand.fromJson(syncPlayMap(event['Data'])));
        case 'SyncPlayGroupUpdate':
          final update = syncPlayMap(event['Data']);
          final groupId = syncPlayId(update['GroupId']);
          final type = update['Type'];
          if (type is! String) {
            throw const FormatException('Invalid group update type');
          }
          if (type == 'GroupJoined') {
            final group = SyncPlayGroup.fromJson(syncPlayMap(update['Data']));
            if (groupId != group.groupId) {
              throw const FormatException('Mismatched group');
            }
            _confirmGroup(group);
            return;
          }
          if (groupId != _group?.groupId &&
              groupId != _expectedGroupId &&
              !(_awaitingConfirmation &&
                  _expectedGroupId == null &&
                  const {'CreateGroupDenied', 'SyncPlayIsDisabled'}
                      .contains(type))) {
            return;
          }
          switch (type) {
            case 'PlayQueue':
              if (state.isJoined) {
                _receiveQueue(
                    SyncPlayQueue.fromJson(syncPlayMap(update['Data'])));
              }
            case 'GroupLeft':
              if (syncPlayId(update['Data']) != groupId) {
                throw const FormatException('Mismatched leave');
              }
              _operation++;
              _clearMembership();
            case 'GroupUpdate':
              final group = SyncPlayGroup.fromJson(syncPlayMap(update['Data']));
              if (group.groupId != groupId) {
                throw const FormatException('Mismatched group');
              }
              if (state.isJoined) {
                _participantRefresh++;
                _group = group;
                _membershipCheckedAt = clock.now;
                _membershipUncertain = false;
                _emit();
              }
            case 'StateUpdate':
              final data = syncPlayMap(update['Data']);
              if (!const {'Idle', 'Waiting', 'Paused', 'Playing'}
                      .contains(data['State']) ||
                  data['Reason'] is! String) {
                throw const FormatException('Invalid group state');
              }
              final group = _group;
              if (group != null) {
                _group = SyncPlayGroup(
                    groupId: group.groupId,
                    groupName: group.groupName,
                    lastUpdatedAt: group.lastUpdatedAt,
                    state: data['State'] as String,
                    participants: group.participants);
                _emit();
              }
            case 'UserJoined':
            case 'UserLeft':
              if (update['Data'] is! String) {
                throw const FormatException('Invalid participant');
              }
              unawaited(refreshMembership());
            case 'NotInGroup':
            case 'GroupDoesNotExist':
            case 'CreateGroupDenied':
            case 'JoinGroupDenied':
            case 'LibraryAccessDenied':
            case 'SyncPlayIsDisabled':
              if (update['Data'] != null && update['Data'] is! String) {
                throw const FormatException('Invalid denial');
              }
              final failure = SyncPlayFailure(type == 'GroupDoesNotExist'
                  ? SyncPlayFailureCode.noGroup
                  : SyncPlayFailureCode.denied);
              if (!(_confirmation?.isCompleted ?? true)) {
                _confirmation!.completeError(failure);
              }
              _failure = failure;
              _status =
                  _group == null ? SyncPlayStatus.idle : SyncPlayStatus.unknown;
              _awaitingConfirmation = false;
              _invalidatePlayback();
              _emit();
            default:
              throw const FormatException('Unknown group update');
          }
      }
    } on FormatException {
      _failure = const SyncPlayFailure(SyncPlayFailureCode.protocol);
      _emit();
    }
  }

  Future<void> refreshMembership() {
    final pending = _participantRefreshFlight;
    if (pending != null) return pending;
    final task = _refreshParticipants();
    _participantRefreshFlight = task;
    unawaited(task.whenComplete(() {
      if (identical(_participantRefreshFlight, task)) {
        _participantRefreshFlight = null;
      }
    }));
    return task;
  }

  Future<void> _refreshParticipants() async {
    if (!state.isJoined || !_connected) return;
    final source = _sourceEpoch, op = _operation;
    final refresh = ++_participantRefresh;
    final groupId = _group!.groupId;
    try {
      var request = _participantRequest;
      if (request == null) {
        request = Future<List<SyncPlayGroup>>.sync(_api.listGroups);
        _participantRequest = request;
        final owned = request;
        unawaited(request.then<void>((_) {
          if (identical(_participantRequest, owned)) _participantRequest = null;
        }, onError: (Object _, StackTrace _) {
          if (identical(_participantRequest, owned)) _participantRequest = null;
        }));
      }
      final groups = await _bounded(request);
      if (!_current(source, op) ||
          refresh != _participantRefresh ||
          !state.isJoined ||
          _group?.groupId != groupId) {
        return;
      }
      final matches =
          groups.where((group) => group.groupId == groupId).toList();
      if (matches.length == 1 &&
          matches.single.groupName == _group!.groupName) {
        _group = matches.single;
        // List is access-scoped visibility, not proof of session membership.
        _emit();
      } else {
        // This credential-scoped list did not confirm membership. Preserve the
        // last-known room for explicit recovery, never claim global deletion.
        _membershipUncertain = true;
        _emit();
      }
    } catch (error) {
      if (_current(source, op) && refresh == _participantRefresh) {
        _failure = _safeFailure(error);
        _emit();
      }
    }
  }

  void _receiveQueue(SyncPlayQueue queue) {
    if (_queue != null && !queue.lastUpdate.isAfter(_queue!.lastUpdate)) return;
    final changed =
        _queue?.current?.playlistItemId != queue.current?.playlistItemId;
    _queue = queue;
    _emit();
    if (!changed) return;
    _invalidatePlayback();
    final current = queue.current;
    if (current == null) return;
    final source = _sourceEpoch, epoch = _playbackEpoch;
    _loading = true;
    _sampleMedia();
    _armSlowWait();
    _emit();
    unawaited(() async {
      try {
        _remoteDepth++;
        await _bounded(
            _player.applyRemote(SyncPlayPlayerAction(
                type: SyncPlayPlayerActionType.load,
                position: queue.position,
                queueItem: current,
                queue: queue)),
            timeoutDuration: mediaLoadTimeout ??
                (_adaptive
                    ? slowWaitBudget + operationTimeout
                    : operationTimeout));
        if (!_current(source) || epoch != _playbackEpoch) return;
        _loading = false;
        // Even a reload of the same queue item needs a fresh backend sample.
        // Preserve the total slow wait budget while invalidating old readiness.
        _mediaBufferEpoch++;
        _mediaReadySample = null;
        _aheadSample = null;
        _targetSample = null;
        if (_failure?.code == SyncPlayFailureCode.player) _failure = null;
        _needsReady = true;
        _emit();
        await reportReady();
        _drainCommand();
      } catch (_) {
        if (_current(source) && epoch == _playbackEpoch) {
          _cancelPlayerActions();
          _loading = false;
          _needsReady = false;
          _failure = const SyncPlayFailure(SyncPlayFailureCode.player);
          _emit();
        }
      } finally {
        _finishRemote(source);
      }
    }());
  }

  void _receiveCommand(SyncPlayCommand command) {
    if (!state.isJoined ||
        command.groupId != _group!.groupId ||
        _joinedAt == null ||
        command.emittedAt.isBefore(_joinedAt!) ||
        (_lastEmittedAt != null &&
            command.emittedAt.isBefore(_lastEmittedAt!))) {
      return;
    }
    if (command.type != SyncPlayCommandType.stop &&
        command.playlistItemId != _queue?.current?.playlistItemId) {
      return;
    }
    if (_holdingInitialReady &&
        _initialQueueIntent!.paused &&
        command.type == SyncPlayCommandType.unpause) {
      return;
    }
    final previous = _commandIds[command.fingerprint];
    if (previous != null) {
      if (!command.emittedAt.isAfter(previous) ||
          _lastCommandFingerprint != command.fingerprint) {
        return;
      }
      _commandIds[command.fingerprint] = command.emittedAt;
      _lastEmittedAt = command.emittedAt;
      // The server resends the same target when Ready reports an incorrect
      // position. Fresh corrections are not replays of the original packet.
      if (command.when.isAfter(clock.serverNow)) return;
      final aligned =
          (_player.position - command.position).abs() <= driftThreshold;
      if (command.type == SyncPlayCommandType.unpause && _player.isPlaying) {
        return;
      }
      if ((command.type == SyncPlayCommandType.pause ||
              command.type == SyncPlayCommandType.seek) &&
          !_player.isPlaying &&
          aligned) {
        if (command.type == SyncPlayCommandType.seek) {
          // A corrective WS packet can precede the previous Ready HTTP ack.
          // Its acknowledgement is a new generation, not a duplicate edge.
          _commandSerial++;
          unawaited(reportReady());
        }
        return;
      }
    } else {
      _commandIds[command.fingerprint] = command.emittedAt;
      if (_commandIds.length > 64) {
        _commandIds.remove(_commandIds.keys.first);
      }
    }
    _lastCommandFingerprint = command.fingerprint;
    _lastEmittedAt = command.emittedAt;
    if (command.type == SyncPlayCommandType.seek) {
      _mediaBufferEpoch++;
      _mediaReadySample = null;
      _aheadSample = null;
      _slowWaitTimer?.cancel();
      _slowWaitTimer = null;
      _waitStartedAt = null;
      if (!_suppressBufferRequests) _catchupAttempts = 0;
    }
    _commandSerial++;
    _driftTimer?.cancel();
    _driftTimer = null;
    _anchor = null;
    _clearDriftSample();
    _scheduledCommand?.cancel();
    _scheduledCommand = null;
    _deferredCommand = command;
    _drainCommand();
    _emit();
  }

  void _drainCommand() {
    final command = _deferredCommand;
    if (command == null || _loading || !state.isJoined || !_connected) return;
    if (_holdingInitialReady && command.type == SyncPlayCommandType.unpause) {
      return;
    }
    if (!clock.isSynchronized) {
      // A failed time read retains this command until the scheduled poll.
      // Draining or receiving another correction must not bypass that wait
      // and recursively retry the unavailable endpoint without a delay.
      if (_clockPoll == null) unawaited(synchronizeClock());
      return;
    }
    if (command.type != SyncPlayCommandType.stop && !_playerMatchesQueue()) {
      return;
    }
    if (_adaptive &&
        command.type == SyncPlayCommandType.unpause &&
        (!_sampleMedia() || _rawBuffering)) {
      // Keep only the latest authoritative target while refilling locally.
      // IgnoreWait is not a license to manufacture Ready or a room Unpause.
      _armSlowWait();
      return;
    }
    _deferredCommand = null;
    final source = _sourceEpoch, epoch = _playbackEpoch;
    final serial = _commandSerial;
    final delay = clock.toLocal(command.when).difference(clock.now);
    if (delay > const Duration(minutes: 1)) {
      _failure = const SyncPlayFailure(SyncPlayFailureCode.protocol);
      _emit();
      return;
    }
    _scheduledCommand?.cancel();
    _scheduledCommand =
        _scheduler.schedule(delay.isNegative ? Duration.zero : delay, () {
      _scheduledCommand = null;
      if (_current(source) &&
          epoch == _playbackEpoch &&
          serial == _commandSerial &&
          state.canControl &&
          (command.type == SyncPlayCommandType.stop || _playerMatchesQueue())) {
        if (_adaptive &&
            command.type == SyncPlayCommandType.unpause &&
            (!_sampleMedia() || _rawBuffering)) {
          // Readiness can expire or the backend can starve between scheduling
          // and the server deadline. Keep this current command, not a local
          // play request; a newer Pause/queue/identity still supersedes it.
          _deferredCommand = command;
          _armSlowWait();
          _emit();
          return;
        }
        unawaited(_applyCommand(command, source, epoch, serial));
      } else if (_current(source) &&
          epoch == _playbackEpoch &&
          _connected &&
          state.isJoined &&
          !clock.isSynchronized) {
        _deferredCommand = command;
        _drainCommand();
      }
    });
  }

  Future<void> _applyCommand(
      SyncPlayCommand command, int source, int epoch, int serial) async {
    final recovering = _suppressBufferRequests &&
        (command.type == SyncPlayCommandType.unpause ||
            command.type == SyncPlayCommandType.seek);
    if (recovering) {
      if (_catchupAttempts >= maximumCatchupAttempts) {
        _waitParticipation = _ignoreWaitUncertain
            ? SyncPlayWaitParticipation.uncertain
            : SyncPlayWaitParticipation.ignored;
        _failure = const SyncPlayFailure(SyncPlayFailureCode.player);
        _needsReady = false;
        _emit();
        return;
      }
      _catchupAttempts++;
    }
    var position = command.position;
    if (command.type == SyncPlayCommandType.unpause) {
      final elapsed = clock.serverNow.difference(command.when);
      if (!elapsed.isNegative) position += elapsed;
    }
    try {
      syncPlayTicks(position);
    } on FormatException {
      if (_current(source) &&
          epoch == _playbackEpoch &&
          serial == _commandSerial) {
        _failure = const SyncPlayFailure(SyncPlayFailureCode.protocol);
        _emit();
      }
      return;
    }
    try {
      _remoteDepth++;
      await _bounded(_player.applyRemote(SyncPlayPlayerAction(
          type: switch (command.type) {
            SyncPlayCommandType.pause => SyncPlayPlayerActionType.pause,
            SyncPlayCommandType.unpause => SyncPlayPlayerActionType.unpause,
            SyncPlayCommandType.seek => SyncPlayPlayerActionType.seek,
            SyncPlayCommandType.stop => SyncPlayPlayerActionType.stop,
          },
          position: position,
          queueItem: _queue?.current,
          queue: _queue)));
      if (_current(source) &&
          epoch == _playbackEpoch &&
          serial == _commandSerial &&
          (command.type == SyncPlayCommandType.seek ||
              command.type == SyncPlayCommandType.unpause)) {
        await reportReady();
      }
      if (_current(source) &&
          epoch == _playbackEpoch &&
          serial == _commandSerial &&
          command.type != SyncPlayCommandType.stop) {
        _anchor = command;
        if (command.type == SyncPlayCommandType.unpause) {
          _lastMeasuredPosition = _player.position;
        }
        if (recovering && !_ignoreWaitUncertain) {
          final elapsed = clock.serverNow.difference(command.when);
          final currentTarget =
              command.position + (elapsed.isNegative ? Duration.zero : elapsed);
          final aligned =
              (_player.position - currentTarget).abs() <= driftThreshold;
          _waitParticipation = _player.isPlaying && aligned && !_rawBuffering
              ? SyncPlayWaitParticipation.ignoredRecovered
              : SyncPlayWaitParticipation.recovering;
          if (_waitParticipation ==
              SyncPlayWaitParticipation.ignoredRecovered) {
            _catchupAttempts = 0;
          }
          // Keep IgnoreWait=true for this membership. A Ready in Playing does
          // not clear the server's old IsBuffering flag. Rejoining after a
          // confirmed Leave is the safe reset boundary; never guess from 204.
          _emit();
        }
        _scheduleDrift();
      }
    } catch (_) {
      if (_current(source) &&
          epoch == _playbackEpoch &&
          serial == _commandSerial) {
        _cancelPlayerActions();
        _needsReady = false;
        _failure = const SyncPlayFailure(SyncPlayFailureCode.player);
        _emit();
      }
    } finally {
      _finishRemote(source);
    }
  }

  void _scheduleDrift() {
    _driftTimer?.cancel();
    _driftTimer = null;
    if (_disposed ||
        !_connected ||
        !state.isJoined ||
        _anchor?.type != SyncPlayCommandType.unpause) {
      return;
    }
    final source = _sourceEpoch,
        epoch = _playbackEpoch,
        serial = _commandSerial;
    _driftTimer = _scheduler.schedule(driftCheckInterval, () {
      _driftTimer = null;
      if (_current(source) &&
          epoch == _playbackEpoch &&
          serial == _commandSerial) {
        unawaited(_correctDrift(source, epoch, serial));
      }
    });
  }

  void _clearDriftSample({bool notify = false, Duration? frozenPosition}) {
    final hadSample = _lastDrift != null;
    _lastMeasuredPosition = frozenPosition;
    _lastDrift = null;
    _driftObservedAt = null;
    _driftBeforeCorrection = false;
    if (notify && hadSample) _emit();
  }

  Future<void> _correctDrift(int source, int epoch, int serial) async {
    bool current() => _current(source) &&
        epoch == _playbackEpoch &&
        serial == _commandSerial;
    // A reload can replace the backend without changing the room command.
    // Ignore that previous backend's result, but keep the sampling loop.
    var mediaEpoch = _mediaBufferEpoch;
    try {
      final anchor = _anchor;
      final estimate = clock.estimate;
      if (anchor == null ||
          anchor.type != SyncPlayCommandType.unpause ||
          estimate == null ||
          _loading ||
          _buffering ||
          _rawBuffering ||
          (_adaptive && !_sampleMedia()) ||
          !state.canControl ||
          !_playerMatchesQueue() ||
          !_player.isPlaying) {
        _clearDriftSample(notify: true);
        return;
      }
      final now = clock.now;
      final elapsed = now.add(estimate.offset).difference(anchor.when);
      final position = _player.position;
      if (elapsed.isNegative || position.isNegative) {
        _clearDriftSample(notify: true);
        return;
      }
      // Some backends retain "playing" and the last position during a stall.
      // Wait for media time to advance instead of repeatedly seeking a frozen
      // frame. A new room command or queue entry starts a fresh observation.
      if (position == _lastMeasuredPosition) {
        _clearDriftSample(notify: true, frozenPosition: position);
        return;
      }
      _lastMeasuredPosition = position;
      var target = anchor.position + elapsed;
      final difference = target - position;
      _lastDrift = difference;
      _driftObservedAt = now;
      _driftBeforeCorrection = false;
      // A midpoint clock estimate can be off by half the round trip if the
      // network delay is asymmetric. Do not chase that uncertainty with seeks.
      if (difference.abs() <= driftThreshold + estimate.networkRoundTrip ~/ 2) {
        _emit();
        return;
      }
      // Bound each correction, so a bad sample cannot make one enormous jump.
      if (difference.abs() > maximumDriftCorrection) {
        target = position +
            (difference.isNegative
                ? -maximumDriftCorrection
                : maximumDriftCorrection);
      }
      syncPlayTicks(target);
      mediaEpoch = ++_mediaBufferEpoch;
      _mediaReadySample = null;
      _aheadSample = null;
      _remoteDepth++;
      try {
        await _bounded(_player.applyRemote(SyncPlayPlayerAction(
          type: SyncPlayPlayerActionType.unpause,
          position: target,
          queueItem: _queue?.current,
          queue: _queue,
        )));
        if (current() && mediaEpoch == _mediaBufferEpoch) {
          _lastCorrection = target - position;
          _correctionCount++;
          _driftBeforeCorrection = _lastDrift != null;
          _emit();
        }
      } finally {
        _finishRemote(source);
      }
    } catch (_) {
      if (current() && mediaEpoch == _mediaBufferEpoch) {
        _cancelPlayerActions();
        _needsReady = false;
        _anchor = null;
        _failure = const SyncPlayFailure(SyncPlayFailureCode.player);
        _emit();
      }
    } finally {
      if (current()) _scheduleDrift();
    }
  }

  void _invalidatePlayback() {
    _playbackEpoch++;
    _mediaBufferEpoch++;
    _mediaReadySample = null;
    _aheadSample = null;
    _targetSample = null;
    _slowWaitTimer?.cancel();
    _slowWaitTimer = null;
    _waitStartedAt = null;
    _catchupAttempts = 0;
    _commandSerial++;
    // Controller epochs also revoke work already awaiting the real backend.
    // A disconnect, removed room or replaced queue must not resume an old
    // Unpause when buffering happens to finish after invalidation.
    _cancelPlayerActions();
    _clearDriftSample();
    _lastCorrection = null;
    _correctionCount = 0;
    _participantRefresh++;
    _scheduledCommand?.cancel();
    _scheduledCommand = null;
    _deferredCommand = null;
    _driftTimer?.cancel();
    _driftTimer = null;
    _anchor = null;
    _loading = false;
    _needsReady = false;
    _buffering = false;
    _lastReportedBuffering = null;
    _lastEmittedAt = null;
    _commandIds.clear();
    _lastCommandFingerprint = null;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _sourceEpoch++;
    _operation++;
    _invalidatePlayback();
    _clockPoll?.cancel();
    _clockPoll = null;
    for (final cancel in _pendingCalls.toList()) {
      cancel();
    }
    _status = SyncPlayStatus.disposed;
    _emit();
    await _subscription?.cancel();
    await _states.close();
  }
}
