import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/services/playback_tuning.dart';

typedef TuningSettings = ({bool learning, bool mobileSaver, int revision});

final playbackTuningProvider = NotifierProvider<PlaybackTuning, TuningSettings>(
  PlaybackTuning.new,
);

class PlaybackTuning extends Notifier<TuningSettings> {
  static const _learning = 'jms.playback.learn';
  static const _saver = 'jms.playback.mobileSaver';
  static const _prefix = 'jms.playback.profile1.';
  SharedPreferences? _prefs;

  @override
  TuningSettings build() {
    // A player without a preferences store still supports normal playback.
    try {
      _prefs = ref.read(sharedPreferencesProvider);
    } catch (_) {
      _prefs = null;
    }
    return (
      learning: _prefs?.get(_learning) == true,
      mobileSaver: _prefs?.get(_saver) == true,
      revision: 0,
    );
  }

  Future<void> setLearning(bool value) async {
    if (await _prefs?.setBool(_learning, value) == true && ref.mounted) {
      state = (
        learning: value,
        mobileSaver: state.mobileSaver,
        revision: state.revision + 1,
      );
    }
  }

  Future<void> setSaver(bool value) async {
    if (await _prefs?.setBool(_saver, value) == true && ref.mounted) {
      state = (
        learning: state.learning,
        mobileSaver: value,
        revision: state.revision,
      );
    }
  }

  PlaybackProfile? lookup(VideoStreamModel? stream) {
    final key = playbackBucket(stream);
    return !state.learning || key == null
        ? null
        : parsePlaybackProfile(_prefs?.get('$_prefix$key'));
  }

  Future<void> remember(
    VideoStreamModel stream,
    PlaybackProfile profile,
  ) async {
    final key = playbackBucket(stream);
    if (!state.learning || key == null || lookup(stream) == profile) return;
    final encoded =
        '${profile.decoder.name}.${profile.subtitle.name}.${profile.ambient.name}';
    if (await _prefs?.setString('$_prefix$key', encoded) == true &&
        ref.mounted) {
      _notify();
    }
  }

  Future<void> clearProfiles() async {
    final prefs = _prefs;
    if (prefs == null) return;
    for (final key
        in prefs.getKeys().where((key) => key.startsWith(_prefix)).toList()) {
      await prefs.remove(key);
    }
    if (ref.mounted) _notify();
  }

  void _notify() {
    state = (
      learning: state.learning,
      mobileSaver: state.mobileSaver,
      revision: state.revision + 1,
    );
  }
}
