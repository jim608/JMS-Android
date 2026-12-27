part of 'media_control_wrapper.dart';

// One source and cursor per opened queue. Track changes and edits within this
// queue keep the cursor, while a new load owns a distinct session.
class _AudioQueueSession {
  _AudioQueueSession(this.model, this.offset, bool Function() current)
    : source = model.queueSource,
      _current = model.queueSource?.supportsRefill == true ? current : null;

  PlaybackModel model;
  int offset;
  final PlaybackQueueSource? source;
  final bool Function()? _current;
  bool ready = false;
  ProviderSubscription? account;
  bool fetching = false;
  bool exhausted = false;
  (int, int)? waiting;

  bool get canFetch {
    if (!ready || exhausted) return false;
    try {
      return _current?.call() ?? false;
    } catch (_) {
      // The caller's provider can be disposed while a page is in flight.
      return false;
    }
  }
}

extension AudioQueueHandler on MediaControlsWrapper {
  Future<void> _serial(Future<void> Function() op) {
    _pendingQueueOps++;
    final owner = _audioSession;
    final next = _queueOps
        .then((_) async {
          if (identical(owner, _audioSession) && ref.mounted) await op();
        })
        .catchError((Object _) {
          log('Queue operation failed.');
        })
        .whenComplete(() => _pendingQueueOps--);
    _queueOps = next;
    return next;
  }

  Future<void> _updateQueueState(PlaybackQueueState Function(PlaybackQueueState) updater) => _serial(() async {
    final model = ref.read(playBackModel);
    if (model == null) return;
    final updated = updater(model.playbackQueue);
    if (identical(updated, model.playbackQueue)) return;
    ref.read(playBackModel.notifier).state = model.updatePlaybackQueue(updated);
    await _syncNext();
  });

  Future<void> applyReplayGain(ItemBaseModel item, {VideoPlayerSettingsModel? settings}) async {
    if (_player is LibMPV) {
      final libMPV = _player as LibMPV;
      if (settings != null) {
        await libMPV.updateSettings(settings);
      }
      await libMPV.applyReplayGainForItem(item);
    }
  }

  Future<String> resolveAudioQueueItem(ItemBaseModel item) => AudioUrlResolver(ref).resolve(item);

  // While setVolume waits, a refill may replace the queue list. Only the
  // session that started this occurrence may finish publishing its UI.
  bool ownsAudioStart(PlaybackModel initial) {
    final session = _audioSession;
    return session != null && session.ready && identical(session.model, initial) && _ownsAudioQueue(session);
  }

  Future<bool> loadAudioQueue(
    List<ItemBaseModel> queue,
    int initialIndex,
    Duration startPosition,
    bool startPlayback, {
    required bool Function() isCurrent,
    String? preparedUrl,
  }) async {
    if (queue.isEmpty || !ref.mounted || !isCurrent()) return false;
    final initial = ref.read(playBackModel);
    if (initial == null) return false;
    _endAudioQueue();
    final stop = _playbackStopEpoch;
    final session = _AudioQueueSession(initial, queue.length, isCurrent);
    _audioSession = session;
    session.account = ref.listen(userProvider, (previous, next) {
      if (!identical(_audioSession, session)) return;
      if (previous?.id != next?.id ||
          previous?.credentials != next?.credentials ||
          next?.policy?.isDisabled == true ||
          next?.policy?.enableMediaPlayback == false) {
        _endAudioQueue();
      }
    });
    bool current() => stop == _playbackStopEpoch && _ownsAudioQueue(session) && isCurrent();

    // _serial isolates backend failures from later queue operations. Report
    // success only after the selected song actually reaches the play command.
    var loaded = false;
    int? playGeneration;
    await _serial(() async {
      if (!current()) return;
      final currentItem = queue[initialIndex.clamp(0, queue.length - 1)];
      final url = preparedUrl ?? await resolveAudioQueueItem(currentItem);
      if (!current() || url.isEmpty) return;

      if (!_isAudioQueueMode) {
        final previous = _player;
        await previous?.stop();
        if (!current()) return;
        _previousPlayer = previous;
        await setup(LibMPV());
        if (!hasPlayer) return;
        _isAudioQueueMode = true;
        if (!current()) return;
      }

      final player = _player;
      if (player is LibMPV) {
        player.setMusicPlaybackMode(true);
        await _playlistIndexSub?.cancel();
        if (!current()) return;
        _playlistIndexSub = player.playlistIndexStream.listen(_onMpvPlaylistIndexChanged);
      }

      await _loadTrack(currentItem, url, play: false, startPosition: startPosition, isCurrent: current);
      if (!current()) return;

      final context = ref.read(localizationContextProvider);
      if (context != null) {
        ref.read(windowTitleProvider.notifier).setPlayTitle(currentItem.windowTitle(context.localized));
      }
      unawaited(ref.read(audioLyricsProvider.notifier).loadForTrack(currentItem.id));

      final playbackModel = ref.read(playBackModel);
      if (playbackModel != null) {
        await _refreshMediaControls(model: playbackModel, playing: false, isCurrent: current);
      }

      if (!current()) return;
      if (startPlayback) {
        // Playing can become audible before the remote start report returns.
        playGeneration = _videoLoadGeneration;
        await play();
      }
      if (!current()) return;
      session.ready = true;
      loaded = true;
      _requestAudioPage();
      // Never wait on an optional download lookup or page before the first play.
      unawaited(_serial(() => _syncNext(isCurrent: current, refill: false)));
    });
    // Stop outside _serial: restoring the previous player also uses that queue.
    // Account changes can drop the session or model before play() returns.
    if (!loaded &&
        playGeneration == _videoLoadGeneration &&
        ref.mounted &&
        (_audioSession == null || identical(_audioSession, session))) {
      final model = ref.read(playBackModel);
      if (model == null || identical(model, initial) || _ownsAudioQueue(session)) {
        await cancelPendingVideo();
      }
    }
    if (!loaded && identical(_audioSession, session)) _endAudioQueue();
    return loaded;
  }

  Future<void> setShuffleEnabled(bool enabled) async {
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(shuffleEnabled: enabled));
    await _updateQueueState((qs) => qs.withShuffleEnabled(enabled, currentId: ref.read(playBackModel)?.item.id));
  }

  Future<void> setAudioRepeatMode(AudioRepeatMode repeatMode) async {
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(repeatMode: repeatMode));
    await _updateQueueState((qs) => qs.withRepeatMode(repeatMode));
  }

  // A tap or a reorder can wait behind a track transition. Never interpret
  // an old row index against the queue that happens to be active later.
  Future<void> _editDisplayedQueue(PlaybackQueueState Function(PlaybackQueueState, String, bool) edit) {
    final model = ref.read(playBackModel);
    if (model == null) return Future.value();
    bool wrapping() => ref.read(mediaPlaybackProvider).repeatMode == AudioRepeatMode.all;
    final wrap = wrapping();
    return _updateQueueState((queue) {
      if (!identical(queue, model.playbackQueue) ||
          model.item.id != ref.read(playBackModel)?.item.id ||
          wrapping() != wrap) {
        return queue;
      }
      return edit(queue, model.item.id, wrap);
    });
  }

  Future<void> removeAudioQueueItem(String itemId, {String? playlistId, ItemBaseModel? occurrence}) =>
      _editDisplayedQueue(
        (queue, _, _) => queue.removeItemById(itemId, playlistId: playlistId, occurrence: occurrence),
      );

  Future<void> removeAudioQueueSectionItem(AudioQueueSection section, int sectionIndex) => _editDisplayedQueue(
    (queue, current, wrap) => queue.removeSectionItem(section, sectionIndex, currentId: current, wrapAround: wrap),
  );

  Future<void> reorderAudioQueueSection(AudioQueueSection section, int oldIndex, int newIndex) => _editDisplayedQueue(
    (queue, current, wrap) => queue.reorderSection(section, oldIndex, newIndex, currentId: current, wrapAround: wrap),
  );

  List<ItemBaseModel> fullAudioQueue() {
    return ref.read(playBackModel)?.playbackQueue.queue ?? const <ItemBaseModel>[];
  }

  Future<bool> addToTemporaryQueue(List<ItemBaseModel> items) async {
    if (items.isEmpty) return false;
    var added = false;
    await _updateQueueState((queue) {
      if (syncPlayActive || ref.read(playBackModel)?.serverManagedQueue == true) return queue;
      final updated = queue.addToNextUp(items);
      added = !identical(updated, queue);
      return updated;
    });
    return added;
  }

  Future<void> clearTemporaryQueue() => _editDisplayedQueue((queue, _, _) => queue.clearNextUp());

  void _onAudioTrackCompleted() {
    final generation = _mpvGeneration;
    unawaited(
      _serial(() async {
        if (generation != _mpvGeneration) return;
        await _playNextQueueItem();
      }),
    );
  }

  void _onMpvPlaylistIndexChanged(int index) {
    if (!_isAudioQueueMode) return;
    final generation = _mpvGeneration;
    unawaited(
      _serial(() async {
        if (generation != _mpvGeneration) return;
        if (index == _mpvCurrentIndex + 1) await _advanceToMpvNext();
        await _syncNext();
      }),
    );
  }

  Future<void> _advanceToMpvNext() async {
    final next = _mpvNext;
    final playbackModel = ref.read(playBackModel);
    final session = _audioSession;
    if (next == null || playbackModel == null || !_ownsAudioQueue(session)) return;
    _mpvCurrentIndex++;
    _mpvNext = null;
    await applyReplayGain(next);
    if (!_ownsAudioQueue(session)) return;
    final newQueueState = playbackModel.playbackQueue.advanceFromCurrentTo(
      playbackModel.item.id,
      next.id,
      playlistId: next.playlistId,
      occurrence: next,
    );
    await _applyQueueItem(next, newQueueState, playbackModel, load: false);
  }

  int get _pauseMark => _player is LibMPV ? (_player as LibMPV).pauseCount : 0;

  Future<void> _skipQueue(int step) async {
    final session = _audioSession;
    if (!_ownsAudioQueue(session)) return;
    final now = DateTime.now();
    if (now.difference(_lastSkipAt) < const Duration(seconds: 2)) _skipHardCut = true;
    _lastSkipAt = now;
    _skipPauseMark = _pauseMark;
    _skipSteps += step;
    final player = _player;
    if (player is LibMPV) player.finishCrossfade();
    if (_skipQueued) return;
    _skipQueued = true;

    await _disableRepeatOneForSkip();
    if (!_ownsAudioQueue(session)) return;
    await _serial(() async {
      final steps = _skipSteps;
      final hardCut = _skipHardCut || steps.abs() > 1;
      final resume = _skipPauseMark == _pauseMark;
      _skipSteps = 0;
      _skipHardCut = false;
      _skipQueued = false;

      final model = ref.read(playBackModel);
      if (model == null || steps == 0) return;

      final next = _mpvNext;
      final player = _player;
      if (steps == 1 &&
          resume &&
          next != null &&
          player is LibMPV &&
          (hardCut || !_shouldCrossfade(model.item, next, manual: true))) {
        await player.playerNext();
        if (!_ownsAudioQueue(session)) return;
        await _advanceToMpvNext();
        if (!_ownsAudioQueue(session)) return;
        await player.play();
        await _syncNext();
        return;
      }

      var item = model.item;
      var state = model.playbackQueue;
      for (var i = 0; i < steps.abs(); i++) {
        final transition = steps > 0 ? state.nextTransition(item.id) : state.previousTransition(item.id);
        if (transition == null) break;
        item = transition.item;
        state = transition.state;
      }

      if (item.id == model.item.id &&
          state.mainQueueEntryId == model.playbackQueue.mainQueueEntryId &&
          identical(state.currentOccurrence, model.playbackQueue.currentOccurrence) &&
          identical(state.nextUpQueue, model.playbackQueue.nextUpQueue)) {
        if (steps < 0) await _player?.seek(Duration.zero);
        if (steps > 0) _requestAudioPage(waitAtEnd: true);
        return;
      }
      await _applyQueueItem(item, state, model, manual: true, crossfade: !hardCut, resume: resume);
      await _syncNext();
    });
  }

  Future<void> jumpToQueueItem(ItemBaseModel item) {
    final expected = ref.read(playBackModel)?.playbackQueue;
    final pauseMark = _pauseMark;
    return _serial(() async {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null || !identical(expected, playbackModel.playbackQueue)) return;
      await _applyQueueItem(
        item,
        playbackModel.playbackQueue.jumpToItem(item.id, playlistId: item.playlistId, occurrence: item),
        playbackModel,
        resume: pauseMark == _pauseMark,
      );
      await _syncNext();
    });
  }

  Future<void> _playNextQueueItem({bool manual = false}) async {
    final playbackModel = ref.read(playBackModel);
    if (playbackModel == null) return;
    final transition = playbackModel.playbackQueue.nextTransition(playbackModel.item.id);
    if (transition == null) {
      _requestAudioPage(waitAtEnd: true);
      return;
    }
    await _applyQueueItem(transition.item, transition.state, playbackModel, manual: manual);
    await _syncNext();
  }

  bool _shouldCrossfade(ItemBaseModel current, ItemBaseModel next, {bool manual = false}) {
    if (!ref.read(videoPlayerSettingsProvider).enableCrossfade) return false;
    if (manual) return true;
    if (current is! AudioModel || next is! AudioModel) return false;
    final currentAlbumId = current.albumId;
    final nextAlbumId = next.albumId;
    if (currentAlbumId == null || currentAlbumId.isEmpty) return true;
    if (currentAlbumId != nextAlbumId) return true;
    final currentTrack = current.trackNumber;
    final nextTrack = next.trackNumber;
    if (currentTrack == null || nextTrack == null || currentTrack <= 0 || nextTrack <= 0) return true;
    return nextTrack != currentTrack + 1;
  }

  Future<void> _loadTrack(
    ItemBaseModel item,
    String url, {
    required bool play,
    Duration startPosition = Duration.zero,
    bool crossfade = false,
    bool Function()? isCurrent,
  }) async {
    _mpvNext = null;
    _mpvCurrentIndex = 0;
    final player = _player;
    if (crossfade && player is LibMPV) {
      final gain = item is AudioModel ? item.normalizationGain : null;
      await player.crossfadeToUrl(url, startPosition, replayGainDb: gain != null && gain.isFinite ? gain : null);
    } else {
      await applyReplayGain(item);
      if (isCurrent?.call() == false) return;
      await player?.loadVideo(url, play, startPosition: startPosition);
    }
    if (isCurrent?.call() == false) return;
    _mpvGeneration++;
    _player?.applySubtitleSettings(ref.read(subtitleSettingsProvider));
  }

  Future<void> _applyQueueItem(
    ItemBaseModel item,
    PlaybackQueueState newQueueState,
    PlaybackModel currentModel, {
    bool load = true,
    bool manual = false,
    bool crossfade = true,
    bool resume = true,
  }) async {
    final session = _audioSession;
    if (session == null || !_ownsAudioQueue(session) || !identical(session.source, currentModel.queueSource)) return;
    session.waiting = null;
    if (currentModel.item.id != item.id ||
        currentModel.playbackQueue.mainQueueEntryId != newQueueState.mainQueueEntryId ||
        !identical(currentModel.playbackQueue.currentOccurrence, newQueueState.currentOccurrence)) {
      final stopPosition = _player?.lastState.position ?? Duration.zero;
      final stopDuration = currentModel.item.overview.runTime ?? _player?.lastState.duration;
      await currentModel.playbackStopped(stopPosition, stopDuration, ref);
      if (!_ownsAudioQueue(session)) return;
    }

    final nextModel = await ref
        .read(playbackModelHelper)
        .createPlaybackModel(
          null,
          item,
          oldModel: currentModel,
          libraryQueue: newQueueState.queue,
          showPlaybackOptions: false,
        );
    if (nextModel == null || !_ownsAudioQueue(session) || !identical(nextModel.queueSource, session.source)) return;

    final updatedModel = nextModel.updatePlaybackQueue(newQueueState);
    session.model = updatedModel;
    ref.read(playBackModel.notifier).update((_) => updatedModel);

    if (load) {
      await _loadTrack(
        item,
        updatedModel.media?.url ?? '',
        play: resume,
        isCurrent: () => _ownsAudioQueue(session),
        crossfade: resume && crossfade && _shouldCrossfade(currentModel.item, item, manual: manual),
      );
      if (resume && _ownsAudioQueue(session)) await _player?.play();
    }

    if (!_ownsAudioQueue(session)) return;
    final context = ref.read(localizationContextProvider);
    if (context != null) {
      ref.read(windowTitleProvider.notifier).setPlayTitle(item.windowTitle(context.localized));
    }

    await updatedModel.playbackStarted(Duration.zero, ref);
    if (!_ownsAudioQueue(session)) return;
    unawaited(ref.read(audioLyricsProvider.notifier).loadForTrack(item.id));
    await _refreshMediaControls(model: updatedModel, playing: !load || resume);
  }

  int? temporaryQueueCountInDisplay() {
    final playbackModel = ref.read(playBackModel);
    return playbackModel?.playbackQueue.nextUpCountInDisplay(playbackModel.item.id);
  }

  List<ItemBaseModel> audioQueueForDisplay({required bool wrapAround}) {
    final playbackModel = ref.read(playBackModel);
    if (playbackModel == null) return const <ItemBaseModel>[];
    return playbackModel.playbackQueue.queueForDisplay(playbackModel.item.id, wrapAround: wrapAround);
  }

  Future<void> _syncNext({bool Function()? isCurrent, bool refill = true}) async {
    final player = _player;
    if (!_isAudioQueueMode || player is! LibMPV) return;
    final session = _audioSession;
    bool current() => session?.ready == true && _ownsAudioQueue(session) && (isCurrent?.call() ?? true);
    if (!current()) return;
    if (refill) _requestAudioPage();
    final model = ref.read(playBackModel);
    if (model == null) return;

    final repeatOne = model.playbackQueue.repeatMode == AudioRepeatMode.one;
    await player.setLoopFile(repeatOne);
    if (!current()) return;

    final desired = repeatOne ? null : model.playbackQueue.nextItem(model.item.id);
    if (desired?.id == _mpvNext?.id && desired?.playlistId == _mpvNext?.playlistId) {
      _mpvNext = desired; // Same URL, possibly another row after a move.
      return;
    }
    if (player.playlistIndex != _mpvCurrentIndex) return;

    if (_mpvNext != null) {
      await player.removeFromPlaylist(_mpvCurrentIndex + 1);
      _mpvNext = null;
    }
    if (desired == null || !current()) return;

    final url = await AudioUrlResolver(ref).resolve(desired);
    if (url.isEmpty || !current() || player.playlistIndex != _mpvCurrentIndex) return;
    await player.addToPlaylist(url);
    if (current()) _mpvNext = desired;
  }

  bool _ownsAudioQueue(_AudioQueueSession? session) {
    if (session == null || !identical(session, _audioSession) || !ref.mounted) return false;
    final model = ref.read(playBackModel);
    return model != null &&
        identical(session.source, model.queueSource) &&
        session.model.playbackQueue.mainQueueEntryId == model.playbackQueue.mainQueueEntryId &&
        identical(session.model.playbackQueue.currentOccurrence, model.playbackQueue.currentOccurrence) &&
        _samePlaybackOccurrence(session.model, model) &&
        (model.reportingScope?.capture.isCurrent ?? true);
  }

  void _endAudioQueue() {
    final session = _audioSession;
    if (session == null) return;
    _audioSession = null;
    _skipSteps = 0;
    _skipQueued = false;
    _skipHardCut = false;
    session.account?.close();
    if (session.fetching && ref.mounted) _setQueueRefilling(false);
  }

  void _setQueueRefilling(bool value) =>
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(queueRefilling: value));

  void _requestAudioPage({bool waitAtEnd = false}) {
    final session = _audioSession;
    if (session == null || !_ownsAudioQueue(session) || !session.canFetch) return;
    final source = session.source;
    if (source == null) return;
    if (waitAtEnd) session.waiting = (_mpvGeneration, _pauseMark);
    if (session.fetching || ref.read(playBackModel)!.playbackQueue.prefetchCount > 5) return;
    session.fetching = true;
    _setQueueRefilling(true);
    unawaited(_fetchAudioPage(session, source));
  }

  Future<void> _fetchAudioPage(_AudioQueueSession session, PlaybackQueueSource source) async {
    bool current() => _ownsAudioQueue(session) && session.canFetch;
    try {
      // Continue past entirely overlapping pages, but yield back to the user
      // if a non-paging server keeps sending the same response.
      for (var page = 0; current() && page < 6; page++) {
        final items = await source.fetchQueue(
          <T>(provider) {
            if (!current()) throw StateError('Audio queue changed');
            return ref.read(provider);
          },
          limit: source.limit,
          startIndex: session.offset,
        );
        if (!current()) return;

        var overlap = false;
        // Only the commit joins the backend queue. Always apply it to the
        // latest order, temporary picks and current song, not the request snapshot.
        await _serial(() async {
          if (!current()) return;
          if (items.isEmpty) {
            session.exhausted = true;
            return;
          }
          final latest = ref.read(playBackModel)!;
          final queue = latest.playbackQueue.appendToQueue(items, playlist: source is PlaylistAudioQueueSource);
          session.offset += items.length;
          if (identical(queue, latest.playbackQueue)) {
            overlap = queue.prefetchCount <= 5;
            return;
          }
          ref.read(playBackModel.notifier).state = latest.updatePlaybackQueue(queue);
          if (!current()) return;
          if (session.waiting == (_mpvGeneration, _pauseMark)) {
            session.waiting = null;
            await _playNextQueueItem();
          } else {
            await _syncNext(isCurrent: current, refill: false);
          }
        });
        if (!overlap) break;
      }
    } catch (_) {
      if (current()) log('Audio queue refill failed.');
    } finally {
      if (identical(session, _audioSession)) {
        session.fetching = false;
        if (ref.mounted) _setQueueRefilling(false);
      }
    }
  }

  Future<void> _disableRepeatOneForSkip() async {
    if (ref.read(playBackModel)?.playbackQueue.repeatMode == AudioRepeatMode.one) {
      await setAudioRepeatMode(AudioRepeatMode.all);
    }
  }
}
