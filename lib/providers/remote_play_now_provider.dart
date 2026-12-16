import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart'
    show offlineStateProvider;
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/login/lock_screen.dart';
import 'package:jms/services/playback_diagnostics.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/wrappers/players/native_player.dart'
    show nativeActivityStarted;

final remotePlayNowNavigatorProvider = Provider(
  (_) => RemotePlayNowNavigator(),
);

/// The root wrapper owns the navigator. Never retain a screen's BuildContext.
class RemotePlayNowNavigator {
  GlobalKey<NavigatorState>? _key;

  void attach(GlobalKey<NavigatorState> key) => _key = key;

  void detach(GlobalKey<NavigatorState> key) {
    if (identical(_key, key)) _key = null;
  }

  BuildContext? get context => _key?.currentState?.overlay?.context;
}

abstract interface class RemotePlayNowPort {
  bool get available;

  Future<void> open(
    String itemId,
    Duration position,
    bool Function() isCurrent,
    bool Function() canReplace,
  );
}

final remotePlayNowProvider = Provider<RemotePlayNowPort>((ref) {
  ref.watch(userProvider.select((user) => (user?.id, user?.credentials)));
  return _RemotePlayNow(ref, ref.watch(remotePlayNowNavigatorProvider));
});

class _RemotePlayNow implements RemotePlayNowPort {
  _RemotePlayNow(this.ref, this.navigator);

  final Ref ref;
  final RemotePlayNowNavigator navigator;
  static final _itemId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static const _stale = RemoteControlFailure(RemoteFailureCode.stale);
  static const _unsupported = RemoteControlFailure(
    RemoteFailureCode.unsupported,
  );
  bool _opening = false;

  @override
  bool get available {
    if (!ref.mounted || navigator.context?.mounted != true) return false;
    final owner = ref.read(userProvider);
    if (owner == null ||
        owner.policy?.isDisabled == true ||
        owner.policy?.enableMediaPlayback == false ||
        ref.read(lockScreenActiveProvider) ||
        ref.read(offlineStateProvider)) {
      return false;
    }
    final sync = ref.read(syncPlayProvider);
    return !sync.busy &&
        !sync.preparingPlayback &&
        sync.readyHomeJoin == null &&
        !ref.read(syncPlayProvider.notifier).active &&
        (!ref.read(videoPlayerProvider.exists) ||
            !ref.read(videoPlayerProvider).syncPlayActive);
  }

  @override
  Future<void> open(
    String itemId,
    Duration position,
    bool Function() isCurrent,
    bool Function() canReplace,
  ) async {
    if (!_itemId.hasMatch(itemId) || position.isNegative) {
      throw const RemoteControlFailure(RemoteFailureCode.invalidAction);
    }
    if (_opening || !isCurrent() || !available || !canReplace()) throw _stale;
    _opening = true;
    try {
      final context = navigator.context!;
      bool current() =>
          ref.mounted &&
          isCurrent() &&
          available &&
          identical(navigator.context, context);
      bool replaceable() => current() && canReplace();
      bool playable(ItemBaseModel? item) =>
          item != null &&
          item.id == itemId &&
          (item is MovieModel || item is EpisodeModel) &&
          item.playAble;

      // Resolve only a server item under this receiver's current account.
      // JellyService may return HTTP 202 with a downloaded local fallback.
      final response = await ref
          .read(jellyApiProvider)
          .usersUserIdItemsItemIdGet(itemId: itemId);
      if (!replaceable()) throw _stale;
      final item = response.body;
      if (response.statusCode != 200 || item == null || !playable(item)) {
        throw _unsupported;
      }

      final attempt = PlaybackDiagnostics.instance.startAttempt();
      // A null context suppresses the downloaded-vs-online chooser. The normal
      // helper still negotiates this receiver's streams and reporting session.
      final model = await ref
          .read(playbackModelHelper)
          .createPlaybackModel(
            null,
            item,
            libraryQueue: [item],
            startPosition: position,
            diagnosticAttempt: attempt,
          );
      if (!replaceable()) {
        model?.dispose();
        throw _stale;
      }
      if (model == null ||
          !playable(model.item) ||
          model.media == null ||
          model.currentPlaylistItemId == null ||
          model.reportingScope?.isOwned != true ||
          model.mediaStreams?.currentVersionStream?.id?.isNotEmpty != true ||
          model.mediaStreams?.videoStreams.isNotEmpty != true) {
        model?.dispose();
        throw _unsupported;
      }

      final player = ref.read(videoPlayerProvider.notifier);
      final previous = ref.read(playBackModel);
      final reuse =
          ref.read(videoPlayerProvider).backend == PlayerOptions.nativePlayer
          ? nativeActivityStarted
          : previous != null &&
                !previous.isAudioPlayback &&
                ref.read(mediaPlaybackProvider).state ==
                    VideoPlayerState.fullScreen;
      // The old binding intentionally disappears while loadPlaybackItem stops
      // the existing player. Keep checking the account/room lease throughout.
      if (!replaceable()) {
        model.dispose();
        throw _stale;
      }
      try {
        final loaded = await player.loadPlaybackItem(
          model,
          position,
          playWhenReady: true,
          isCurrent: current,
          diagnosticAttempt: attempt,
        );
        if (!current() || !player.isPlaybackAttemptCurrent(attempt)) {
          throw _stale;
        }
        if (!loaded ||
            model.reportingScope?.isCurrent != true ||
            ref.read(mediaPlaybackProvider).errorPlaying) {
          throw _unsupported;
        }
        if (!reuse) {
          if (!context.mounted) throw _stale;
          // Both Navigator.push and the TV Activity complete on *exit*. Only
          // wait for dispatch errors, never for the viewer to leave the film.
          await Future.any<void>([
            player.openPlayer(context),
            Future<void>.delayed(Duration.zero),
          ]);
          if (!current() || !player.isPlaybackAttemptCurrent(attempt)) {
            throw _stale;
          }
        }
      } catch (_) {
        if (ref.mounted && player.isPlaybackAttemptCurrent(attempt)) {
          await player.cancelPlaybackAttempt(attempt, model);
        }
        rethrow;
      }
    } on RemoteControlFailure {
      rethrow;
    } catch (_) {
      throw const RemoteControlFailure(RemoteFailureCode.server);
    } finally {
      _opening = false;
    }
  }
}
