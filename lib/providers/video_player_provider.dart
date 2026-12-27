import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path/path.dart' as p;

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/playback_queue_state.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/diagnostics_provider.dart';
import 'package:jms/providers/series_track_memory_provider.dart';
import 'package:jms/providers/primary_subtitle_selection_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/services/playback_diagnostics.dart';
import 'package:jms/services/playback_health.dart';
import 'package:jms/util/diagnostic_event.dart';
import 'package:jms/util/subtitle_selection_failure.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/wrappers/players/player_states.dart';

final mediaPlaybackProvider =
    StateProvider<MediaPlaybackModel>((ref) => MediaPlaybackModel());

final playBackModel = StateProvider<PlaybackModel?>((ref) => null);

final videoPlayerProvider =
    StateNotifierProvider<VideoPlayerNotifier, MediaControlsWrapper>((ref) {
  final videoPlayer = VideoPlayerNotifier(ref);
  // The first renderer can fail before a video surface exists. Keep the error
  // on the notifier for the next explicit play instead of leaving an
  // unhandled startup future behind.
  unawaited(videoPlayer
      .init()
      .then<void>((_) {}, onError: (Object error, StackTrace stack) {}));
  return videoPlayer;
});

class VideoPlayerNotifier extends StateNotifier<MediaControlsWrapper> {
  VideoPlayerNotifier(this.ref) : super(MediaControlsWrapper(ref: ref));

  final Ref ref;

  /// Native backends have different automatic-track return conventions. Web
  /// must confirm the actual choice before its requested label is shown applied.
  @visibleForTesting
  bool get confirmsInitialSubtitleSelection => kIsWeb;

  List<StreamSubscription> subscriptions = [];
  Future<void> _initialization = Future<void>.value();
  Future<void>? _rendererRecovery;
  bool _usingSyncPlayPlayer = false;
  String? _initializationErrorClass;
  bool _initializationTimedOut = false;
  int _rendererEpoch = 0;
  PlaybackAttemptRef? _currentPlaybackAttempt;
  bool _currentAttemptRequestedStart = false;
  int? _acceptedRendererEpoch;
  int? _acceptedStopEpoch;

  PlaybackAttemptRef? _choice;

  /// Channel and queue preparation may finish out of order. Keep the current
  /// movie valid until its replacement actually reaches loadPlaybackItem.
  bool Function() reservePlaybackChoice(PlaybackAttemptRef choice) {
    _choice = choice;
    final previous = _currentPlaybackAttempt;
    final stop = state.playbackStopEpoch;
    return () =>
        mounted &&
        identical(_choice, choice) &&
        (identical(_currentPlaybackAttempt, choice) ||
            (identical(_currentPlaybackAttempt, previous) && state.playbackStopEpoch == stop));
  }

  bool isPlaybackAttemptCurrent(PlaybackAttemptRef attempt) =>
      mounted &&
      identical(_currentPlaybackAttempt, attempt) &&
      (_acceptedRendererEpoch == null ||
          _acceptedRendererEpoch == _rendererEpoch) &&
      (_acceptedStopEpoch == null ||
          _acceptedStopEpoch == state.playbackStopEpoch);

  void _invalidatePlaybackAttempt() {
    _rendererEpoch++;
    _currentPlaybackAttempt = null;
    _choice = null;
    _acceptedRendererEpoch = null;
    _acceptedStopEpoch = null;
  }

  Future<void> _waitForStableInitialization() async {
    while (mounted) {
      final pending = _initialization;
      await pending;
      if (identical(pending, _initialization)) return;
    }
  }

  /// Retry a failed early renderer setup once when playback is explicitly
  /// requested. Concurrent loads share the same setup; a user stop revokes it
  /// without allowing the older request to open media or start playback.
  Future<void> _recoverMissingRenderer() {
    final pending = _rendererRecovery;
    if (pending != null) return pending;
    final stopEpoch = state.playbackStopEpoch;
    final previous = _initialization;
    late final Future<void> recovery;
    recovery = previous.then((_) async {
      if (!mounted || state.hasPlayer || state.playbackStopEpoch != stopEpoch) {
        return;
      }
      try {
        await _initialize(
          isCurrent: () => mounted && state.playbackStopEpoch == stopEpoch,
        );
      } catch (error) {
        _rememberInitializationError(error);
      }
    }).whenComplete(() {
      if (identical(_rendererRecovery, recovery)) _rendererRecovery = null;
    });
    _rendererRecovery = recovery;
    _initialization = recovery;
    return recovery;
  }

  void _rememberInitializationError(Object error) {
    _initializationErrorClass = error.runtimeType.toString();
    _initializationTimedOut = error is TimeoutException;
  }

  late final mediaState = ref.read(mediaPlaybackProvider.notifier);

  MediaPlaybackModel get playbackState => ref.read(mediaPlaybackProvider);

  Future<bool> waitUntilReady() async {
    await _waitForStableInitialization();
    return mounted && state.hasPlayer;
  }

  /// A room may supply the first video, even when normal playback uses Native.
  /// Keep the user's saved preference intact and serialize renderer changes.
  Future<bool> prepareSyncPlayPlayback({required bool Function() isCurrent}) {
    final task = _initialization.then((_) async {
      bool current() => mounted && isCurrent();
      if (!current()) return false;
      if (state.supportsSyncPlay) return true;
      _usingSyncPlayPlayer = true;
      try {
        await _initialize(
            overridePlayer: PlayerOptions.libMPV, isCurrent: current);
        return current() && state.supportsSyncPlay;
      } catch (error) {
        _rememberInitializationError(error);
        return false;
      }
    });
    _initialization =
        task.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return task;
  }

  Future<bool> _restoreConfiguredPlayer({bool Function()? isCurrent}) {
    final task = _initialization.then((_) async {
      bool current() => mounted && (isCurrent?.call() ?? true);
      if (!current()) return false;
      if (!_usingSyncPlayPlayer) return true;
      try {
        final configuredPlayer =
            ref.read(videoPlayerSettingsProvider).wantedPlayer;
        if (state.backend != configuredPlayer) {
          await _initialize(isCurrent: current);
        }
        if (!current()) return false;
        _usingSyncPlayPlayer = false;
        return state.hasPlayer;
      } catch (error) {
        _rememberInitializationError(error);
        return false;
      }
    });
    _initialization =
        task.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return task;
  }

  ProviderSubscription<VideoPlayerSettingsModel>? settingsChanged;

  void applySettingsChanged(VideoPlayerSettingsModel settings) {
    final currentItem = ref.read(playBackModel)?.item;
    if (currentItem != null) {
      unawaited(state.applyReplayGain(currentItem, settings: settings));
    }
  }

  @override
  void dispose() {
    _invalidatePlaybackAttempt();
    settingsChanged?.close();
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    subscriptions.clear();
    final player = state;
    unawaited(_initialization.then((_) => player.dispose()));
    super.dispose();
  }

  Future<void> init() {
    _invalidatePlaybackAttempt();
    final task = _initialization.then((_) async {
      await _initialize();
      _initializationErrorClass = null;
      _initializationTimedOut = false;
      if (mounted) _usingSyncPlayPlayer = false;
    });
    _initialization =
        task.then<void>((_) {}, onError: (Object error, StackTrace stack) {
      _rememberInitializationError(error);
    });
    return task;
  }

  Future<void> _initialize(
      {PlayerOptions? overridePlayer, bool Function()? isCurrent}) async {
    bool current() => mounted && (isCurrent?.call() ?? true);
    if (!current()) return;
    _rendererEpoch++;
    _initializationErrorClass = null;
    _initializationTimedOut = false;
    final player = state;
    settingsChanged?.close();
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    subscriptions.clear();
    if (!current()) return;
    await player.stopBeforePlayback(preserveSleepTimer: false);
    if (!current()) return;
    await player.dispose();
    if (!current()) return;
    await player.init(overridePlayer: overridePlayer);
    // A cancelled request may finish a renderer already being initialized.
    // Keep its local state subscriptions usable for the next explicit request.
    if (!mounted) return;

    settingsChanged = ref.listen(
      videoPlayerSettingsProvider,
      (_, next) => applySettingsChanged(next),
    );

    subscriptions.add(state.stateStream.listen(_applySnapshot));
  }

  // A renderer snapshot may change the buffer, position and playing flag at
  // once. Keep the raw stream intact and notify the UI once with coherent
  // values, preserving both reporting edges and the existing time thresholds.
  void _applySnapshot(PlayerState snapshot) {
    final current = playbackState;
    final active = state.hasPlayer && current.state != VideoPlayerState.disposed;
    final playingChanged = active && current.playing != snapshot.playing;
    final positionChanged = active &&
        snapshot.playing &&
        (snapshot.position - current.position).inSeconds.abs() >= 1;
    final bufferChanged = (snapshot.buffer - current.buffer).inSeconds.abs() >= 1;
    final durationChanged = (snapshot.duration - current.duration).inSeconds.abs() >= 1;
    if (!playingChanged &&
        !positionChanged &&
        !bufferChanged &&
        !durationChanged &&
        current.buffering == snapshot.buffering) {
      return;
    }
    final reportPosition = positionChanged &&
        (snapshot.position.inMilliseconds - current.lastPosition.inMilliseconds).abs() >
            const Duration(seconds: 10).inMilliseconds;
    final next = current.copyWith(
      buffering: snapshot.buffering,
      buffer: bufferChanged ? snapshot.buffer : null,
      duration: durationChanged ? snapshot.duration : null,
      playing: playingChanged ? snapshot.playing : null,
      position: positionChanged ? snapshot.position : null,
      lastPosition: reportPosition ? snapshot.position : null,
    );
    mediaState.state = next;
    if (playingChanged) {
      ref.read(playBackModel)?.updatePlaybackPosition(current.position, next.playing, ref);
    }
    if (reportPosition) {
      ref.read(playBackModel)?.updatePlaybackPosition(next.position, next.playing, ref);
    }
  }

  Future<bool> loadPlaybackItem(PlaybackModel model, Duration startPosition,
      {bool playWhenReady = true,
      bool Function()? isCurrent,
      PlaybackAttemptRef? diagnosticAttempt}) async {
    final diagnostics = PlaybackDiagnostics.instance;
    final attempt = diagnosticAttempt ?? diagnostics.startAttempt();
    if (!mounted || !(isCurrent?.call() ?? true)) {
      diagnostics.record(attempt, PlaybackStage.lifecycle,
          cancelled: true, detail: 'request_invalidated');
      return false;
    }
    _currentPlaybackAttempt = attempt;
    final session = DiagnosticSession.start(ref.read(diagnosticSinkProvider));
    session?.mark(DiagnosticAction.load);
    void reportFailure([DiagnosticAction action = DiagnosticAction.load]) {
      session?.record(DiagnosticEvent.playback(PlaybackIssue.playbackError,
          method: playbackMethod(model), action: action));
    }
    _currentAttemptRequestedStart = false;
    // Renderer binding is deferred during initial setup/restore. An explicit
    // user/room stop revokes this request even while that renderer is pending.
    _acceptedRendererEpoch = null;
    _acceptedStopEpoch = state.playbackStopEpoch;
    int? rendererEpoch;
    state.attachPlaybackAttempt(attempt);
    diagnostics.record(attempt, PlaybackStage.syncPlay,
        detail: 'active=${state.syncPlayActive}');
    bool current() =>
        isPlaybackAttemptCurrent(attempt) &&
        (isCurrent?.call() ?? true) &&
        (rendererEpoch == null || rendererEpoch == _rendererEpoch);
    bool stillCurrent() {
      if (current()) return true;
      diagnostics.record(attempt, PlaybackStage.lifecycle,
          cancelled: true, detail: 'request_invalidated');
      return false;
    }

    var stage = PlaybackStage.playerInit;
    var step = 'wait_for_renderer';
    PrimarySubtitleSelectionController? subtitleSelections;
    MediaControlsWrapper? initialSubtitlePlayer;
    Object? initialSubtitleToken;
    bool initialSubtitleRecorded = false;
    diagnostics.record(attempt, stage,
        event: PlaybackEvent.started, detail: step);
    try {
      await _waitForStableInitialization();
      if (!stillCurrent()) return false;
      if (!state.hasPlayer) {
        diagnostics.record(attempt, stage,
            errorClass: _initializationErrorClass, detail: 'renderer_retry');
        await _recoverMissingRenderer();
        if (!stillCurrent()) return false;
      }
      if (_usingSyncPlayPlayer && !model.serverManagedQueue) {
        step = 'restore_renderer';
        final restored = await _restoreConfiguredPlayer(isCurrent: current);
        if (!stillCurrent()) return false;
        if (!restored) {
          reportFailure();
          diagnostics.record(attempt, stage,
              event: PlaybackEvent.failed,
              errorClass: _initializationErrorClass,
              timedOut: _initializationTimedOut,
              detail: step);
          return false;
        }
        if (!stillCurrent()) return false;
      }
      rendererEpoch = _rendererEpoch;
      _acceptedRendererEpoch = rendererEpoch;
      if (!state.hasPlayer) {
        reportFailure();
        diagnostics.record(attempt, stage,
            event: PlaybackEvent.failed,
            errorClass: _initializationErrorClass,
            timedOut: _initializationTimedOut,
            detail: 'renderer_unavailable');
        mediaState.update((value) => value.copyWith(
            errorPlaying: true, buffering: false, playing: false));
        return false;
      }
      diagnostics.record(attempt, stage,
          event: PlaybackEvent.succeeded, detail: 'renderer_ready');
      stage = PlaybackStage.lifecycle;
      step = 'stop_previous';
      final previousModel = ref.read(playBackModel);
      await state.stopBeforePlayback();
      previousModel?.dispose();
      if (!stillCurrent()) return false;
      ref.read(playbackRateProvider.notifier).state = 1.0;
      ref.read(subtitleTimingOffsetProvider.notifier).state = Duration.zero;

      final useMinimizedPlayer = model.item.type == FladderItemType.audio ||
          model.mediaStreams?.videoStreams.isEmpty == true;

      final media = model.media;
      PlaybackModel? newPlaybackModel = model;
      stage = PlaybackStage.resume;
      step = 'resolve_start_position';
      diagnostics.record(attempt, stage,
          event: PlaybackEvent.started, detail: step);
      final effectiveStartPosition =
          await model.resolvedStartPosition(startPosition);
      if (!stillCurrent()) return false;
      diagnostics.record(attempt, stage,
          event: PlaybackEvent.succeeded, detail: step);

      mediaState.update((state) => state.copyWith(
            state: useMinimizedPlayer
                ? VideoPlayerState.minimized
                : VideoPlayerState.fullScreen,
            fullScreen: !useMinimizedPlayer,
            buffering: true,
            errorPlaying: false,
            skippedSegments: {},
          ));

      if (media != null) {
        ref.read(playBackModel.notifier).update((state) => newPlaybackModel);
        if (confirmsInitialSubtitleSelection) {
          final subtitleController =
              ref.read(primarySubtitleSelectionProvider.notifier);
          final subtitlePlayer = state;
          subtitleSelections = subtitleController;
          initialSubtitlePlayer = subtitlePlayer;
          initialSubtitleToken =
              subtitleController.beginInitial(model, subtitlePlayer);
        }
        // Stop cleared the previous UI position. A paused open has no playing
        // position ticks to restore it, so publish this load's resolved resume
        // point once before opening; later seeks and lifecycle changes win.
        mediaState.update((value) => value.copyWith(
              position: effectiveStartPosition,
              lastPosition: effectiveStartPosition,
            ));
        stage = PlaybackStage.mediaOpen;
        step = 'open_request';
        diagnostics.record(attempt, stage,
            event: PlaybackEvent.started, detail: step);
        await state.loadVideo(model, effectiveStartPosition, playWhenReady,
            isCurrent: current);
        if (!stillCurrent()) return false;
        // Accepted by the backend; this is not evidence of a decoded frame.
        diagnostics.record(attempt, stage,
            event: PlaybackEvent.succeeded, detail: 'open_request_returned');
        step = 'volume_setup';
        await state.setVolume(ref.read(videoPlayerSettingsProvider).volume);
        if (!stillCurrent()) return false;

        step = 'audio_track_setup';
        await state.setAudioTrack(null, model);
        if (!stillCurrent()) return false;
        step = 'subtitle_track_setup';
        try {
          final appliedSubtitle = await state.setSubtitleTrack(null, model);
          if (!stillCurrent()) return false;
          if (subtitleSelections != null) {
            requireSubtitleSelectionIndex(
                model.mediaStreams?.defaultSubStreamIndex, appliedSubtitle);
            subtitleSelections.recordInitial(model, state,
                token: initialSubtitleToken!, appliedIndex: appliedSubtitle);
            initialSubtitleRecorded = true;
          }
          final streams = model.mediaStreams;
          if (streams != null && state.supportsSecondarySubtitles && appliedSubtitle >= 0 &&
              appliedSubtitle == streams.defaultSubStreamIndex && identical(ref.read(playBackModel), model)) {
            final secondary = playbackTracks(ref, model)?.secondary(streams);
            if (secondary != null) {
              try {
                await state.setSecondarySubtitleTrack(secondary, model);
              } catch (_) {
                reportFailure(DiagnosticAction.subtitle);
              }
              if (!stillCurrent()) return false;
            }
          }
        } on SubtitleSelectionFailure catch (failure) {
          if (!stillCurrent()) return false;
          if (subtitleSelections == null) rethrow;
          subtitleSelections.recordInitial(model, state,
              token: initialSubtitleToken!, failure: failure);
          initialSubtitleRecorded = true;
          // A failed optional text track does not make the video unplayable.
          reportFailure(DiagnosticAction.subtitle);
          diagnostics.record(attempt, stage,
              detail: 'subtitle_selection_unavailable');
        }

        ref
            .read(mediaPlaybackProvider.notifier)
            .update((state) => state.copyWith(
                  state: useMinimizedPlayer
                      ? VideoPlayerState.minimized
                      : VideoPlayerState.fullScreen,
                  errorPlaying: false,
                  skippedSegments: {},
                ));

        stage = PlaybackStage.lifecycle;
        step = 'start_requested';
        if (playWhenReady) {
          _currentAttemptRequestedStart = true;
          await state.play(userInitiated: false);
        }
        return stillCurrent();
      }

      reportFailure();
      diagnostics.record(attempt, PlaybackStage.streamSelection,
          event: PlaybackEvent.failed, detail: 'missing_media');
      mediaState.update((state) => state.copyWith(errorPlaying: true));
      return false;
    } catch (error) {
      if (!current()) {
        diagnostics.record(attempt, PlaybackStage.lifecycle,
            cancelled: true, detail: 'request_invalidated');
        return false;
      }
      reportFailure(switch (step) {
        'subtitle_track_setup' => DiagnosticAction.subtitle,
        'audio_track_setup' => DiagnosticAction.audio,
        _ => DiagnosticAction.load,
      });
      diagnostics.record(attempt, stage,
          event: PlaybackEvent.failed,
          errorClass: error.runtimeType.toString(),
          timedOut: error is TimeoutException,
          detail: step);
      rethrow;
    } finally {
      if (initialSubtitleToken != null) {
        if (!initialSubtitleRecorded && initialSubtitlePlayer != null) {
          subtitleSelections?.recordInitial(model, initialSubtitlePlayer,
              token: initialSubtitleToken,
              failure: const SubtitleSelectionFailure(
                  SubtitleSelectionFailureReason.unavailable));
        }
        subtitleSelections?.cancelInitial(initialSubtitleToken);
      }
    }
  }

  Future<void> cancelPlaybackAttempt(
      PlaybackAttemptRef attempt, PlaybackModel model) async {
    if (!isPlaybackAttemptCurrent(attempt) ||
        !identical(ref.read(playBackModel), model) ||
        model.reportingScope?.isOwned == false) {
      return;
    }
    if (_currentAttemptRequestedStart) {
      await state.stopBeforePlayback();
    } else {
      await state.cancelPendingVideo();
    }
  }

  Future<bool> loadAudioPlaybackItem(
    PlaybackModel model,
    List<ItemBaseModel> queue,
    int currentIndex,
    Duration startPosition, {
    bool Function()? isCurrent,
  }) async {
    // A library page owns the choice until playback succeeds. After that the
    // player owns pagination and must not retain the page or its WidgetRef.
    var pendingChoice = isCurrent;
    bool current() => mounted && (pendingChoice?.call() ?? true);
    if (queue.isEmpty || !current()) return false;
    await _waitForStableInitialization();
    if (!current()) return false;
    if (!state.hasPlayer && isCurrent != null) {
      await _recoverMissingRenderer();
      if (!current()) return false;
    }
    if (_usingSyncPlayPlayer && !model.serverManagedQueue) {
      if (!await _restoreConfiguredPlayer(isCurrent: current)) return false;
    }
    if (!current() || !state.hasPlayer) return false;
    final currentPlayerState = ref.read(mediaPlaybackProvider).state;
    final keepFullScreenLayout =
        currentPlayerState == VideoPlayerState.fullScreen;
    final playbackSettings = ref.read(mediaPlaybackProvider);

    final selected = queue[currentIndex.clamp(0, queue.length - 1)];
    // A download lookup can stall. Resolve a pending choice outside the
    // serialized backend queue so a newer tap can overtake it.
    final url = isCurrent == null ? null : await state.resolveAudioQueueItem(selected);
    if (!current() || url?.isEmpty == true) return false;
    final initializedQueueState = PlaybackQueueState.fromQueue(
      queue,
      initialItemId: selected.id,
      initialPlaylistId: selected.playlistId,
      initialIndex: currentIndex.clamp(0, queue.length - 1),
      shuffleEnabled: playbackSettings.shuffleEnabled,
      repeatMode: playbackSettings.repeatMode,
    );
    final queuedModel = model.updatePlaybackQueue(initializedQueueState);
    final effectiveStartPosition =
        await queuedModel.resolvedStartPosition(startPosition);
    if (!current()) return false;
    // Home chooses before preparing the queue. Keep the previous track alive
    // until the new choice is ready, and retain its normal stop reporting.
    if (isCurrent != null && ref.read(playBackModel) != null) {
      await state.stopBeforePlayback(preserveSleepTimer: false);
      if (!current()) return false;
    }

    ref.read(playBackModel.notifier).update((state) => queuedModel);
    ref.read(playbackRateProvider.notifier).state = 1.0;

    mediaState.update((state) => state.copyWith(
          state: keepFullScreenLayout
              ? VideoPlayerState.fullScreen
              : VideoPlayerState.minimized,
          fullScreen: keepFullScreenLayout,
          buffering: true,
          errorPlaying: false,
          skippedSegments: {},
          duration: queuedModel.item.overview.runTime ?? Duration.zero,
        ));

    final loaded = await state.loadAudioQueue(
      queue, currentIndex, effectiveStartPosition, true,
      isCurrent: current,
      preparedUrl: url,
    );
    bool ownsStart() => mounted && state.ownsAudioStart(queuedModel);
    var volumeFailed = false;
    if (loaded && ownsStart() && current()) {
      try {
        await state.setVolume(ref.read(videoPlayerSettingsProvider).volume);
      } catch (_) {
        volumeFailed = true;
      }
    }
    if (!loaded || volumeFailed || !ownsStart() || !current()) {
      if (loaded && mounted && (ownsStart() || identical(ref.read(playBackModel), queuedModel))) {
        // Playback can already be audible. Retire just this cancelled start
        // without sending an unwatched progress update or stopping a successor.
        await state.cancelPendingVideo();
      } else if (mounted && identical(ref.read(playBackModel), queuedModel)) {
        ref.read(playBackModel.notifier).state = null;
        mediaState.update((state) => state.copyWith(
              state: VideoPlayerState.disposed,
              buffering: false,
              playing: false,
              fullScreen: false,
              errorPlaying: !loaded && current(),
            ));
      }
      return false;
    }
    pendingChoice = null;
    mediaState.update((state) => state.copyWith(
          buffering: false,
          playing: true,
          position: effectiveStartPosition,
          duration: queuedModel.item.overview.runTime ?? Duration.zero,
        ));
    return true;
  }

  Future<void> reorderAudioQueueSection(
    AudioQueueSection section,
    int oldIndex,
    int newIndex,
  ) async {
    await state.reorderAudioQueueSection(section, oldIndex, newIndex);
  }

  // Loading an album must not reserve playback or cancel an earlier append.
  // A stop or a fresh selection retires the old destination even before a new
  // player is ready. An empty queue can otherwise turn an append into a start.
  bool Function() captureQueueTarget() {
    final choice = _choice;
    final stop = state.playbackStopEpoch;
    final empty = ref.read(playBackModel) == null;
    return () => mounted && identical(_choice, choice) && state.playbackStopEpoch == stop &&
        (ref.read(playBackModel) == null) == empty && _canEditQueue;
  }

  bool get _canEditQueue => !state.syncPlayActive && ref.read(playBackModel)?.serverManagedQueue != true;

  Future<bool> addToTemporaryQueue(List<ItemBaseModel> items) async {
    if (items.isEmpty || !mounted || !_canEditQueue) return false;
    if (ref.read(playBackModel) != null) return state.addToTemporaryQueue(items);

    // Only an empty queue is a play request. Keep signed-out downloads valid,
    // but revoke a pending start even if the user signs back into the same account.
    final attempt = PlaybackDiagnostics.instance.startAttempt();
    final owns = reservePlaybackChoice(attempt);
    var sameAccount = true;
    final account = ref.listen(userProvider, (previous, next) {
      if (previous?.id != next?.id ||
          previous?.credentials != next?.credentials ||
          next?.policy?.isDisabled == true ||
          next?.policy?.enableMediaPlayback == false) {
        sameAccount = false;
      }
    });
    bool current() => owns() && sameAccount && _canEditQueue;
    try {
      final queue = List<ItemBaseModel>.of(items);
      final model = await ref.read(playbackModelHelper).createPlaybackModel(
            null, queue.first, libraryQueue: queue, diagnosticAttempt: attempt);
      // Check emptiness only at handoff: the loader publishes its own model
      // before opening the renderer and still needs the live choice guard.
      if (!current() || model == null || model.item.id != queue.first.id || ref.read(playBackModel) != null) return false;
      return await loadAudioPlaybackItem(model, queue, 0, Duration.zero, isCurrent: current);
    } finally {
      account.close();
    }
  }

  Future<void> clearTemporaryQueue() => state.clearTemporaryQueue();

  Future<void> removeAudioQueueItem(ItemBaseModel item) async {
    await state.removeAudioQueueItem(item.id, playlistId: item.playlistId, occurrence: item);
  }

  Future<void> removeAudioQueueSectionItem(
    AudioQueueSection section,
    int sectionIndex,
  ) async {
    await state.removeAudioQueueSectionItem(section, sectionIndex);
  }

  Future<void> playAudioQueueItem(ItemBaseModel item) async {
    if (ref.read(playBackModel) == null) return;
    await state.jumpToQueueItem(item);
  }

  Future<void> openPlayer(BuildContext context) async {
    if (ref.read(lowResourceModeProvider)) PaintingBinding.instance.imageCache.clear();
    return state.openPlayer(context);
  }

  Future<void> openPlaybackAttempt(
      BuildContext context, PlaybackAttemptRef attempt,
      {bool Function()? isCurrent}) async {
    bool current() =>
        isPlaybackAttemptCurrent(attempt) && (isCurrent?.call() ?? true);
    if (!current()) return;
    await _waitForStableInitialization();
    if (!current() || !state.hasPlayer) return;
    await openPlayer(context);
  }

  Future<bool> takeScreenshot() async {
    final syncPath = ref.read(clientSettingsProvider).syncPath;
    // Early return here if we don't have a set/valid path. Skips actually taking the screenshot
    // which would be discarded.
    if (syncPath == null) {
      return false;
    }

    final screenshotsPath = p.join(syncPath, "Screenshots");
    final screenshotBuf = await state.takeScreenshot();

    if (screenshotBuf != null) {
      final savePathDirectory = Directory(screenshotsPath);

      // Should we try to create the directory instead?
      if (!await savePathDirectory.exists()) {
        return false;
      }

      final fileExtension = "png";
      final paddingAmount = 3;

      int maxNumber = 0;

      await for (var file in savePathDirectory.list()) {
        final finalSegment = file.uri.pathSegments.last;

        if (file is File && p.extension(finalSegment) == ".$fileExtension") {
          final match = RegExp(r'(\d+)').firstMatch(finalSegment);

          if (match != null) {
            final fileNumber = int.parse(match.group(0)!);

            if (fileNumber > maxNumber) {
              maxNumber = fileNumber;
            }
          }
        }
      }

      maxNumber += 1;

      final maxNumberStr = maxNumber.toString().padLeft(paddingAmount, '0');
      final screenshotName = '$maxNumberStr.$fileExtension';
      final screenshotPath = p.join(screenshotsPath, screenshotName);

      final screenshotFile = File(screenshotPath);
      await screenshotFile.writeAsBytes(screenshotBuf);

      return true;
    }

    return false;
  }
}
