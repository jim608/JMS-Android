import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/providers/segment_skip_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/player_controller_navigation.dart';
import 'package:jms/services/playback/segment_skip_policy.dart';
import 'package:jms/util/localization_helper.dart';

/// Resolve only when the skip key is pressed. Navigation and volume keys
/// should not look up segments, and both control layouts use the same bounds.
void skipCurrentSegment(WidgetRef ref, VoidCallback onInteraction) {
  final playback = ref.read(mediaPlaybackProvider);
  if (playback.completed || playback.state == VideoPlayerState.disposed) return;
  final player = ref.read(videoPlayerProvider);
  final sync = ref.read(syncPlayProvider);
  if (!segmentSkipCanSeek(
    sync.room,
    wrapperActive: player.syncPlayActive,
    busy: sync.busy || sync.leavePending || sync.preparingPlayback || sync.recoveryActive,
  )) {
    return;
  }
  final model = ref.read(playBackModel);
  final targets = SegmentSkipPolicy.validSegments(
    model?.mediaSegments?.segments ?? const [],
    duration: playback.duration,
    chapters: model?.chapters,
  );
  for (final segment in targets) {
    if (!segment.inRange(playback.position)) continue;
    if (!segment.explicitBounds &&
        ref.read(videoPlayerSettingsProvider).segmentSkipSettings[segment.type] == SegmentSkip.none) {
      return;
    }
    onInteraction();
    ref.read(segmentSkipSessionProvider).policy.markSkipped(segment);
    unawaited(player.seek(segment.end));
    return;
  }
}

/// The prompt has its own lifetime, independent of the touch controls timer.
/// Only its visible card intercepts pointer input.
class SegmentSkipOverlay extends ConsumerStatefulWidget {
  const SegmentSkipOverlay({
    required this.onInteraction,
    this.focusIntro = false,
    this.reservedBottom = 0,
    this.cardBounds,
    super.key,
  });

  final VoidCallback onInteraction;
  final bool focusIntro;
  final double reservedBottom;
  final LayerLink? cardBounds;

  @override
  ConsumerState<SegmentSkipOverlay> createState() => _SegmentSkipOverlayState();
}

class _SegmentSkipOverlayState extends ConsumerState<SegmentSkipOverlay> {
  SegmentSkipDecision? _decision;
  Object? _decisionPlaybackId;
  Object? _decisionModel;
  bool _scheduled = false;
  bool _seeking = false;

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _evaluate();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _evaluate() {
    if (_seeking) return;
    final model = ref.read(playBackModel);
    final playback = ref.read(mediaPlaybackProvider);
    final player = ref.read(videoPlayerProvider);
    final sync = ref.read(syncPlayProvider);
    final session = ref.read(segmentSkipSessionProvider);
    final currentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    final decision = model == null || playback.completed || playback.state == VideoPlayerState.disposed
        ? null
        : session.policy.evaluate(
            playbackId: session.playbackId,
            segments: model.mediaSegments?.segments ?? const [],
            chapters: model.chapters,
            position: playback.position,
            duration: playback.duration,
            modes: ref.read(videoPlayerSettingsProvider).segmentSkipSettings,
            playing: playback.playing && !playback.buffering && currentRoute,
            canAutoSkip: segmentSkipCanAuto(
              sync.room,
              wrapperActive: player.syncPlayActive,
              busy: sync.busy || sync.leavePending || sync.preparingPlayback || sync.recoveryActive,
            ),
          );
    if (decision?.autoSkip == true) {
      setState(() => _decision = null);
      unawaited(
        _skip(decision!.segment, expectedPlaybackId: session.playbackId, expectedModel: model!, automatic: true),
      );
      return;
    }
    final previous = _decision?.segment;
    final changed = previous == null ? decision != null : !previous.sameTarget(decision?.segment);
    if (changed || _decisionPlaybackId != session.playbackId || !identical(_decisionModel, model)) {
      setState(() {
        _decision = decision;
        _decisionPlaybackId = session.playbackId;
        _decisionModel = model;
      });
    }
  }

  Future<void> _skip(
    MediaSegment segment, {
    required Object expectedPlaybackId,
    required Object expectedModel,
    bool automatic = false,
  }) async {
    if (!mounted || _seeking || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final player = ref.read(videoPlayerProvider);
    final playback = ref.read(mediaPlaybackProvider);
    final sync = ref.read(syncPlayProvider);
    final session = ref.read(segmentSkipSessionProvider);
    final mode = ref.read(videoPlayerSettingsProvider).segmentSkipSettings[segment.type] ?? SegmentSkip.askToSkip;
    final model = ref.read(playBackModel);
    final currentSegments = SegmentSkipPolicy.validSegments(
      model?.mediaSegments?.segments ?? const [],
      duration: playback.duration,
      chapters: model?.chapters,
    );
    if (session.playbackId != expectedPlaybackId ||
        playback.completed ||
        playback.state == VideoPlayerState.disposed ||
        !identical(model, expectedModel) ||
        mode == SegmentSkip.none ||
        (automatic && (!segment.explicitBounds || (mode != SegmentSkip.skip && mode != SegmentSkip.skipOnce))) ||
        !segment.inRange(playback.position) ||
        !currentSegments.any(segment.sameTarget) ||
        !segmentSkipCanSeek(
          sync.room,
          wrapperActive: player.syncPlayActive,
          busy: sync.busy || sync.leavePending || sync.preparingPlayback || sync.recoveryActive,
        ) ||
        (automatic && !segmentSkipCanAuto(sync.room, wrapperActive: player.syncPlayActive, busy: sync.busy))) {
      _schedule();
      return;
    }
    _seeking = true;
    session.policy.markSkipped(segment);
    setState(() => _decision = null);
    widget.onInteraction();
    try {
      if (automatic) {
        await player.seekSegmentAutomatically(segment.end);
      } else {
        await player.seek(segment.end);
      }
    } catch (_) {
      // An uncertain or failed request must not create a seek retry loop.
    } finally {
      _seeking = false;
      if (mounted) _schedule();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(mediaPlaybackProvider, (previous, next) {
      if (_scheduled || _seeking) return;
      final session = ref.read(segmentSkipSessionProvider);
      if (previous == null ||
          _decisionPlaybackId != session.playbackId ||
          previous.duration != next.duration ||
          previous.playing != next.playing ||
          previous.buffering != next.buffering ||
          previous.completed != next.completed ||
          previous.state != next.state ||
          session.policy.changesSegment(previous.position, next.position)) {
        _schedule();
      }
    });
    ref.listen(playBackModel, (_, _) => _schedule());
    ref.listen(videoPlayerSettingsProvider.select((value) => value.segmentSkipSettings), (_, _) => _schedule());
    ref.listen(syncPlayProvider, (_, _) => _schedule());
    _schedule();
    final sync = ref.watch(syncPlayProvider);
    final active = ref.watch(videoPlayerProvider).syncPlayActive;
    final decision = _decision;
    final decisionPlaybackId = _decisionPlaybackId;
    final decisionModel = _decisionModel;
    if (decision == null || !(ModalRoute.of(context)?.isCurrent ?? true)) return const SizedBox.shrink();
    final canSeek = segmentSkipCanSeek(
      sync.room,
      wrapperActive: active,
      busy: sync.busy || sync.leavePending || sync.preparingPlayback || sync.recoveryActive,
    );
    final enabled = canSeek && decisionPlaybackId != null && decisionModel != null;
    final card = SegmentSkipCard(
      skipFocusNode: widget.focusIntro && enabled && decision.segment.type == MediaSegmentType.intro
          ? PlayerControllerNavigation.promptFocusNodeOf(context)
          : null,
      compact: widget.reservedBottom > 0 && MediaQuery.sizeOf(context).height - widget.reservedBottom < 320,
      segment: decision.segment,
      groupPlayback: !segmentSkipCanAuto(sync.room, wrapperActive: active, busy: sync.busy),
      onSkip: enabled
          ? () => _skip(decision.segment, expectedPlaybackId: decisionPlaybackId, expectedModel: decisionModel)
          : null,
      onDismiss: () {
        final session = ref.read(segmentSkipSessionProvider);
        if (session.playbackId == decisionPlaybackId && identical(ref.read(playBackModel), decisionModel)) {
          session.policy.cancel(decision.segment);
        }
        setState(() => _decision = null);
        widget.onInteraction();
      },
    );
    final bounds = widget.cardBounds;
    return SafeArea(
      minimum: EdgeInsets.only(bottom: widget.reservedBottom),
      child: Align(
        // Keep a stationary hit target when the controls fade or reappear.
        alignment: widget.reservedBottom > 0 ? Alignment.bottomRight : Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: bounds == null ? card : CompositedTransformTarget(link: bounds, child: card),
        ),
      ),
    );
  }
}

/// A compact focusable card with no modal barrier, fade or tap-through.
class SegmentSkipCard extends StatelessWidget {
  const SegmentSkipCard({
    required this.segment,
    required this.onSkip,
    required this.onDismiss,
    this.skipFocusNode,
    this.groupPlayback = false,
    this.compact = false,
    super.key,
  });

  final MediaSegment segment;
  final VoidCallback? onSkip;
  final VoidCallback onDismiss;
  final FocusNode? skipFocusNode;
  final bool groupPlayback;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final label = Text(context.localized.skipButtonLabel(segment.type.label(context)));
    final skip = FilledButton.icon(
      key: const ValueKey('skip-segment'),
      focusNode: skipFocusNode,
      style: skipFocusNode == null
          ? null
          : ButtonStyle(
              side: WidgetStateProperty<BorderSide?>.fromMap({
                WidgetState.focused: BorderSide(color: Theme.of(context).colorScheme.onPrimary, width: 3),
              }),
            ),
      onPressed: onSkip,
      icon: const Icon(Icons.fast_forward_rounded),
      label: compact ? FittedBox(fit: BoxFit.scaleDown, child: label) : label,
    );
    final dismiss = context.localized.segmentDismiss;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        child: Material(
          color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (compact)
                  Row(
                    children: [
                      Expanded(child: skip),
                      IconButton(
                        key: const ValueKey('dismiss-segment'),
                        onPressed: onDismiss,
                        tooltip: dismiss,
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  )
                else
                  skip,
                if (groupPlayback)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      context.localized.segmentGroupManualHint,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                if (!compact)
                  TextButton(key: const ValueKey('dismiss-segment'), onPressed: onDismiss, child: Text(dismiss)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
