import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart'
    show DisplayPreferencesDto, $DisplayPreferencesDtoExtension;
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/rewatch_provider.dart';
import 'package:jms/providers/scene_provider.dart';
import 'package:jms/providers/series_track_memory_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/services/continuity_store.dart';

enum SyncStatus { unavailable, disabled, waiting, syncing, confirmed, error }

final continuityProvider = NotifierProvider<ContinuitySync, SyncStatus>(
  ContinuitySync.new,
);

class ContinuitySync extends Notifier<SyncStatus> {
  static const _client = 'jms-continuity-v1';
  static const _key = 'JmsContinuity';
  static const _revisions = 'JmsContinuityRevisionsV1';
  int _generation = 0;
  ContinuityStore? _store;
  @override
  SyncStatus build() {
    _store = null;
    final ticket = ++_generation;
    final scope = ref.watch(continuityAccount);
    if (scope == null) return SyncStatus.unavailable;
    ref.watch(userProvider.select((u) => u?.credentials));
    final store = _store = ContinuityStore(
      ref.read(sharedPreferencesProvider),
      scope,
    );
    if (store.prefs.get(store.enabled) != true) return SyncStatus.disabled;
    void run() {
      if (ticket == _generation && ref.mounted) unawaited(sync());
    }

    final timer = Timer.periodic(const Duration(minutes: 2), (_) => run());
    ref.onDispose(() {
      timer.cancel();
      _generation++;
    });
    ref.listen(playBackModel, (previous, next) {
      if (previous != null && next == null) scheduleMicrotask(run);
    });
    ref.listen(offlineStateProvider, (was, isOffline) {
      if (!isOffline) scheduleMicrotask(run);
    });
    scheduleMicrotask(run);
    return SyncStatus.waiting;
  }

  Future<void> enable(bool value) async {
    final store = _store;
    if (store == null) return;
    _generation++;
    try {
      await store.prefs.setBool(store.enabled, value);
    } finally {
      if (ref.mounted && _store == store) ref.invalidateSelf();
    }
  }

  Future<void> sync() async {
    final store = _store;
    if (store == null ||
        state == SyncStatus.syncing ||
        store.prefs.get(store.enabled) != true) {
      return;
    }
    final owner = ref.read(userProvider);
    if (owner == null) return;
    final token = _generation;
    bool current() =>
        ref.mounted &&
        token == _generation &&
        ref.read(continuityAccount) == store.scope &&
        ref.read(userProvider)?.credentials == owner.credentials &&
        store.prefs.get(store.enabled) == true;
    bool available() =>
        current() &&
        ref.read(playBackModel) == null &&
        !ref.read(offlineStateProvider) &&
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
            AppLifecycleState.resumed;
    if (!available()) {
      if (current()) state = SyncStatus.waiting;
      return;
    }
    state = SyncStatus.syncing;
    try {
      final api = ref.read(jellyApiProvider).api;
      final local = store.read();
      final tracks = store.syncTracks;
      final base = store.checkpoint;
      void check() {
        if (!available() ||
            tracks != store.syncTracks ||
            !mapEquals(local, store.read())) {
          throw StateError('Changed');
        }
      }

      Future<DisplayPreferencesDto> fetch() async {
        check();
        final response = await api
            .displayPreferencesDisplayPreferencesIdGet(
              displayPreferencesId: 'usersettings',
              userId: owner.id,
              $client: _client,
            )
            .timeout(const Duration(seconds: 12));
        check();
        if (!response.isSuccessful || response.body == null) {
          throw StateError('Read failed');
        }
        return response.body!;
      }

      ContinuitySnapshot read(DisplayPreferencesDto dto) =>
          ContinuitySnapshot.parse(
            dto.customPrefs?[_key],
            dto.customPrefs?[_revisions],
          );
      var prefs = await fetch();
      var remote = read(prefs);
      if (mapEquals(base.data, local) &&
          mapEquals(base.data, remote.data) &&
          mapEquals(base.revisions, remote.revisions)) {
        state = SyncStatus.confirmed;
        return;
      }
      var merged = base.reconcile(local, remote, tracks: tracks);
      var writes = 0;
      bool matches() =>
          mapEquals(merged.data, remote.data) &&
          mapEquals(merged.revisions, remote.revisions);
      while (!matches()) {
        if (++writes > 2) throw StateError('Not confirmed');
        check();
        final saved = await api
            .displayPreferencesDisplayPreferencesIdPost(
              displayPreferencesId: 'usersettings',
              userId: owner.id,
              $client: _client,
              body: prefs.copyWith(
                $Client: _client,
                customPrefs: {
                  ...?prefs.customPrefs,
                  _key: jsonEncode(merged.data),
                  _revisions: merged.encodedRevisions,
                },
              ),
            )
            .timeout(const Duration(seconds: 12));
        if (!saved.isSuccessful) throw StateError('Not confirmed');
        prefs = await fetch();
        remote = read(prefs);
        if (matches()) break;
        // A peer may have posted between our write and verification.
        // Retry only against the fresh preferences, never the stale body.
        if (remote.revisions.isEmpty) {
          if (mapEquals(remote.data, merged.data)) {
            throw StateError('Missing sync revisions');
          }
          merged = base.reconcile(local, remote, tracks: tracks);
        } else {
          merged = merged.reconcile(merged.data, remote, tracks: tracks);
        }
      }
      check();
      final next = merged.data;
      final changed = {
        ...local.keys,
        ...next.keys,
      }.where((k) => local[k] != next[k]);
      await store.apply(local, next, revisions: merged.revisions);
      if (!current()) return;
      if (changed.any((k) => k.startsWith('r:'))) {
        ref.invalidate(rewatchProvider);
      }
      if (changed.any((k) => k.startsWith('f:'))) {
        ref.invalidate(seriesTrackerProvider);
      }
      if (tracks && changed.any((k) => k.startsWith('t:'))) {
        ref.invalidate(seriesTrackMemoryProvider);
      }
      state = SyncStatus.confirmed;
    } catch (_) {
      if (current()) {
        state = available() ? SyncStatus.error : SyncStatus.waiting;
      }
    }
  }
}
