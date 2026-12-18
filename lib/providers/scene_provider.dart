import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/series_track_memory_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/scene_store.dart';

final continuityAccount = Provider<String?>((ref) {
  if (ref.watch(incognitoProvider)) return null;
  final account = ref.watch(
    userProvider.select(
      (u) =>
          u == null ||
              u.policy?.isDisabled == true ||
              u.policy?.enableMediaPlayback == false
          ? null
          : (u.credentials.serverId, u.id),
    ),
  );
  if (account == null || account.$1.isEmpty || account.$2.isEmpty) return null;
  return jsonEncode([account.$1, account.$2]);
});

final sceneProvider = Provider.autoDispose<SceneStore?>((ref) {
  final model = ref.watch(playBackModel);
  if (model == null ||
      model.serverManagedQueue ||
      model.reportingScope?.isOwned == false ||
      (model.item is! MovieModel && model.item is! EpisodeModel)) {
    return null;
  }
  if (ref.watch(continuityAccount) == null) return null;
  if (model is OfflinePlaybackModel &&
      !ownsOfflineEpisode(ref, model.syncedItem)) {
    return null;
  }
  final user = ref.read(userProvider)!;
  return SceneStore(
    ref.read(sharedPreferencesProvider),
    user.credentials.serverId,
    user.id,
    model.item.id,
  );
});

class RewindSetting extends Notifier<int> {
  @override
  int build() {
    final value = ref
        .watch(sharedUtilityProvider)
        .sharedPreferences
        .get(rewindKey);
    return value is int && rewindOptions.contains(value) ? value : 0;
  }

  Future<void> save(int value) async {
    if (!rewindOptions.contains(value)) return;
    final ok = await ref
        .read(sharedUtilityProvider)
        .sharedPreferences
        .setInt(rewindKey, value);
    if (ok && ref.mounted) state = value;
  }
}

final rewindSettingProvider = NotifierProvider<RewindSetting, int>(
  RewindSetting.new,
);
