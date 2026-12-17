import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/dual_subtitle.dart';
import 'package:jms/util/subtitle_offset_preference.dart';

typedef SeriesMemoryState = ({bool enabled, int count, bool failed});

final seriesTrackMemoryProvider =
    StateNotifierProvider<SeriesTrackMemory, SeriesMemoryState>((ref) {
      final account = ref.watch(
        userProvider.select(
          (user) =>
              user == null ||
                  user.policy?.isDisabled == true ||
                  user.policy?.enableMediaPlayback == false
              ? null
              : (user.credentials.serverId, user.id),
        ),
      );
      if (account == null ||
          account.$1.trim().isEmpty ||
          account.$2.trim().isEmpty) {
        return SeriesTrackMemory.disabled();
      }
      return SeriesTrackMemory(
        ref.read(sharedPreferencesProvider),
        account.$1,
        account.$2,
        private: ref.watch(incognitoProvider),
      );
    });

SeriesTracks? episodeTracks(Ref ref, ItemBaseModel item) {
  if (item is! EpisodeModel || item.parentId?.trim().isNotEmpty != true) {
    return null;
  }
  return ref.read(seriesTrackMemoryProvider.notifier).forSeries(item.parentId);
}

/// The sync database is keyed by user ID. An offline account with the same
/// user ID on another server must not inherit this copy's track preferences.
bool ownsOfflineEpisode(Ref ref, SyncedItem download) {
  final account = ref.read(userProvider);
  if (account == null || account.id != download.userId || account.credentials.serverId.isEmpty) {
    return false;
  }
  try {
    return download.data?.serverId == account.credentials.serverId;
  } catch (_) {
    return false;
  }
}

SeriesTracks? playbackTracks(Ref ref, PlaybackModel model) {
  if (model.serverManagedQueue || model.reportingScope?.isOwned == false) {
    return null;
  }
  if (model is OfflinePlaybackModel && !ownsOfflineEpisode(ref, model.syncedItem)) {
    return null;
  }
  return episodeTracks(ref, model.item);
}

String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

/// Device local. No episode URLs, filenames, track indices or display titles
/// are written to preferences.
class SeriesTrackMemory extends StateNotifier<SeriesMemoryState> {
  SeriesTrackMemory(
    SharedPreferences preferences,
    String server,
    String user, {
    bool private = false,
  }) : this._(
         preferences,
         'jms.series-tracks.v1.${_digest(jsonEncode([server, user]))}',
         private,
       );

  SeriesTrackMemory.disabled() : this._(null, '', true);

  SeriesTrackMemory._(this._prefs, this._key, this._private)
    : super((enabled: _prefs?.get(_key) == true, count: 0, failed: false)) {
    state = (enabled: state.enabled, count: _keys.length, failed: false);
  }

  final SharedPreferences? _prefs;
  final String _key;
  final bool _private;
  int _generation = 0;

  Iterable<String> get _keys =>
      _prefs?.getKeys().where((key) => key.startsWith('$_key.')) ?? const [];

  SeriesTracks? forSeries(String? id) {
    if (!mounted ||
        _private ||
        !state.enabled ||
        id == null ||
        id.trim().isEmpty) {
      return null;
    }
    return SeriesTracks._(this, '$_key.${_digest(id)}', _generation);
  }

  Future<void> _write(
    Future<bool> Function(SharedPreferences) operation,
  ) async {
    final preferences = _prefs;
    if (preferences == null || !mounted) return;
    var success = false;
    try {
      success = await operation(preferences);
    } catch (_) {
      // A preference write must never fail playback or a renderer operation.
    }
    if (mounted) {
      state = (
        enabled: preferences.get(_key) == true,
        count: _keys.length,
        failed: !success,
      );
    }
  }

  Future<void> setEnabled(bool enabled) {
    _generation++;
    return _write((prefs) => prefs.setBool(_key, enabled));
  }

  Future<void> clear() {
    _generation++;
    return _write((prefs) async {
      final results = await Future.wait(_keys.toList().map(prefs.remove));
      return results.every((success) => success);
    });
  }
}

enum SeriesTrack { audio, primary, secondary }

class SeriesTracks {
  SeriesTracks._(this._memory, this._key, this._generation);

  final SeriesTrackMemory _memory;
  final String _key;
  final int _generation;
  bool get _active => _memory.mounted && _generation == _memory._generation;

  Map<String, dynamic> _read() {
    if (!_active) return {};
    final raw = _memory._prefs?.get(_key);
    if (raw is String) {
      try {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) return value;
      } on FormatException {
        // Ignore an interrupted or invalid record.
      }
    }
    return {};
  }

  /// Call for explicit selections only. Automatic fallback, temporary hiding
  /// for screenshots and renderer resets must leave the saved choices intact.
  Future<void> remember(
    SeriesTrack channel,
    AudioAndSubStreamModel track, {
    Duration? offset,
    SubStreamModel? primary,
  }) async {
    if (!_active || track.index < -1) return;
    final data = _read();
    void set(SeriesTrack role, AudioAndSubStreamModel value, Duration? timing) {
      final identity = _identity(value);
      final old = data[role.name];
      if (value.index >= 0 && role != SeriesTrack.audio) {
        if (timing != null && timing.abs() <= subtitleOffsetLimit) {
          identity['ms'] = timing.inMilliseconds;
        } else if (old is Map && _sameTrack(old, identity)) {
          identity['ms'] = old['ms'];
        }
      }
      data[role.name] = identity;
    }

    if (channel == SeriesTrack.secondary && primary != null) {
      set(SeriesTrack.primary, primary, null);
    }
    if (channel == SeriesTrack.primary && track.index == -1) {
      data.remove(SeriesTrack.secondary.name);
    }
    set(channel, track, offset);
    await _memory._write(
      (preferences) => preferences.setString(_key, jsonEncode(data)),
    );
  }

  /// A queue entry may contain a source ID without any track metadata.
  /// Rehydrate that exact edition from the newly fetched episode.
  MediaStreamsModel? resolveSource(MediaStreamsModel? queued, MediaStreamsModel? details) {
    if (queued == null || queued.currentVersionStream == null) return details == null ? queued : apply(details);
    final source = queued.currentVersionStream!;
    final id = source.id;
    if (id == null || id.isEmpty || details == null) return apply(queued);
    final match = details.versionStreams.where((entry) => entry.id == id).singleOrNull;
    if (match == null || match.audioStreams.length < source.audioStreams.length ||
        match.subStreams.length < source.subStreams.length) {
      return apply(queued);
    }
    final fresh = MediaStreamsModel(
      versionStreams: details.versionStreams,
      versionStreamIndex: details.versionStreams.indexOf(match),
      defaultAudioStreamIndex: queued.defaultAudioStreamIndex == source.defaultAudioStreamIndex
          ? match.defaultAudioStreamIndex : queued.defaultAudioStreamIndex,
      defaultSubStreamIndex: queued.defaultSubStreamIndex == source.defaultSubStreamIndex
          ? match.defaultSubStreamIndex : queued.defaultSubStreamIndex,
    );
    return apply(fresh);
  }

  /// An explicit selection in the episode details screen has priority.
  MediaStreamsModel apply(MediaStreamsModel streams) {
    final source = streams.currentVersionStream;
    if (source == null) return streams;
    final audio =
        streams.defaultAudioStreamIndex == source.defaultAudioStreamIndex
        ? _match(SeriesTrack.audio, streams.audioStreams)?.index
        : null;
    final subtitle =
        streams.defaultSubStreamIndex == source.defaultSubStreamIndex
        ? _match(SeriesTrack.primary, streams.subStreams)?.index
        : null;
    return streams.copyWith(
      defaultAudioStreamIndex: audio,
      defaultSubStreamIndex: subtitle,
    );
  }

  bool has(SeriesTrack role) => _read()[role.name] is Map;

  SubStreamModel? secondary(MediaStreamsModel streams) {
    final primary = streams.currentSubStream;
    if (_match(SeriesTrack.primary, streams.subStreams)?.index !=
        primary?.index) {
      return null;
    }
    final candidate = _match(SeriesTrack.secondary, streams.subStreams);
    if (candidate is! SubStreamModel || candidate.index < 0) return null;
    return secondarySubtitleIssue(
              supportedBackend: true,
              primary: primary,
              candidate: candidate,
            ) ==
            null
        ? candidate
        : null;
  }

  Duration? offset(SeriesTrack role, List<SubStreamModel> tracks, int index) {
    final saved = _read()[role.name];
    if (saved is! Map || index < 0) return null;
    final ms = saved['ms'];
    if (ms is! int || ms.abs() > subtitleOffsetLimit.inMilliseconds) {
      return null;
    }
    final selected = _match(role, tracks);
    if (selected == null ||
        selected.index != index ||
        !_sameTrack(saved, _identity(selected))) {
      return null;
    }
    return Duration(milliseconds: ms);
  }

  AudioAndSubStreamModel? _match(
    SeriesTrack role,
    List<AudioAndSubStreamModel> candidates,
  ) {
    final saved = _read()[role.name];
    if (saved is! Map) return null;
    if (saved['off'] == true) {
      return role == SeriesTrack.audio
          ? AudioStreamModel.no()
          : SubStreamModel.no();
    }

    AudioAndSubStreamModel? best;
    int? bestScore;
    for (final track in candidates) {
      if (track.index < 0) continue;
      final candidate = _identity(track);
      final language = saved['language'];
      if (language != null && candidate['language'] != language) continue;
      if (saved['script'] != null && candidate['script'] != saved['script']) {
        continue;
      }
      final sameGroup =
          saved['group'] != null && saved['group'] == candidate['group'];
      final sameName =
          saved['name'] != null && saved['name'] == candidate['name'];
      final sameLabel =
          saved['label'] != null && saved['label'] == candidate['label'];
      if (language == null && !sameName && !sameGroup && !sameLabel) continue;
      final score =
          (sameGroup ? 32 : 0) +
          (sameName ? 16 : 0) +
          (sameLabel ? 8 : 0) +
          (saved['external'] == candidate['external'] ? 2 : 0) +
          (saved['codec'] == candidate['codec'] ? 1 : 0);
      if (bestScore == null || score > bestScore) {
        bestScore = score;
        best = track;
      } else if (score == bestScore) {
        best = null;
      }
    }
    return best;
  }
}

bool _sameTrack(Map saved, Map current) =>
    saved['language'] == current['language'] &&
    saved['script'] == current['script'] &&
    (saved['group'] != null
        ? saved['group'] == current['group']
        : saved['name'] != null
        ? saved['name'] == current['name']
        : saved['label'] == current['label']);

final _episodeNumber = RegExp(
  r'\bs\d{1,3}e\d{1,4}\b|\b(?:ep?|episode)\s*\d{1,4}\b|第\s*\d+\s*[集話话]',
);
final _group = RegExp(r'[\[【]([^\]】]+)[\]】]');
final _hant = RegExp(r'繁|正體|\b(hant|tw|hk|mo|cht|tc|traditional)\b');
final _hans = RegExp(r'简|簡|\b(hans|cn|sg|chs|sc|simplified)\b');

Map<String, dynamic> _identity(AudioAndSubStreamModel track) {
  if (track.index == -1) return {'off': true};
  String normalize(String value) => value
      .toLowerCase()
      .replaceAll(_episodeNumber, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final name = normalize(track.name);
  final label = normalize(track.displayTitle);
  final group = _group.firstMatch('$name $label')?.group(1)?.trim();
  final code = track.language.toLowerCase().trim().replaceAll('_', '-');
  final language = switch (code.split('-').first) {
    '' || 'und' || 'unknown' => null,
    'zho' || 'chi' || 'cmn' || 'cht' || 'chs' => 'zh',
    'eng' => 'en',
    'jpn' => 'ja',
    'kor' => 'ko',
    final other => other,
  };
  final description = '$code $name $label';
  final hant = _hant.hasMatch(description);
  final hans = _hans.hasMatch(description);
  return {
    if (language != null) 'language': _digest(language),
    if (language == 'zh' && hant != hans) 'script': hant ? 'hant' : 'hans',
    if (name.isNotEmpty) 'name': _digest(name),
    if (label.isNotEmpty) 'label': _digest(label),
    if (group != null && group.isNotEmpty) 'group': _digest(group),
    'codec': _digest(track.codec.toLowerCase()),
    'external': track.isExternal,
  };
}
