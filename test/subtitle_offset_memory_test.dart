import 'dart:async';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/playback/offline_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/util/subtitle_offset.dart';
import 'package:fladder/util/subtitle_offset_preference.dart';

class _Item extends Fake implements ItemBaseModel {
  _Item(this.streamModel);
  @override
  final MediaStreamsModel streamModel;
  @override
  String get id => 'item1';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences preferences;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  SubtitleOffsetPreference? preference({
    String server = 'server1',
    String user = 'account1',
    String item = 'item1',
    String source = 'source1',
    int track = 7,
    bool secondary = false,
  }) => SubtitleOffsetPreference.forTrack(
    preferences,
    serverId: server,
    userId: user,
    itemId: item,
    mediaSourceId: source,
    streamIndex: track,
    secondary: secondary,
  );

  SubtitleOffsetController player() =>
      SubtitleOffsetController(write: (_, _) async {})
        ..setAvailable(primary: true, secondary: true);

  test(
    'cold resume restores opted-in primary and secondary independently',
    () async {
      final first = player();
      await first.bindTrack(7, preference: preference());
      await first.bindTrack(
        9,
        preference: preference(track: 9, secondary: true),
        secondary: true,
      );
      await first.setOffset(const Duration(milliseconds: 750));
      await first.setOffset(
        const Duration(milliseconds: -250),
        secondary: true,
      );
      expect(preferences.getKeys(), isEmpty);
      expect(await first.setRemembered(true), isTrue);
      expect(await first.setRemembered(true, secondary: true), isTrue);
      first.dispose();
      final second = player();
      await second.bindTrack(7, preference: preference());
      await second.bindTrack(
        9,
        preference: preference(track: 9, secondary: true),
        secondary: true,
      );
      expect(second.primary.inMilliseconds, 750);
      expect(second.secondary.inMilliseconds, -250);
      expect(second.isRemembered(), isTrue);
      await second.setOffset(const Duration(milliseconds: 120));
      expect(preference()!.read()?.inMilliseconds, 120);
      await second.setRemembered(false);
      expect(second.primary.inMilliseconds, 120);
      expect(preference()!.read(), isNull);
      expect(second.isRemembered(secondary: true), isTrue);
      second.dispose();
    },
  );

  test(
    'account, server, item, media source, stream index and role isolate timing',
    () async {
      await preference()!.write(const Duration(milliseconds: 260));
      for (final other in [
        preference(user: 'account2'),
        preference(server: 'server2'),
        preference(item: 'item2'),
        preference(source: 'source2'),
        preference(track: 8),
        preference(secondary: true),
      ]) {
        expect(other!.read(), isNull);
      }
      expect(preference(source: ''), isNull);
      expect(preference(track: -1), isNull);
      expect(preference(server: ''), isNull);
      final controller = player();
      await controller.bindTrack(7, preference: preference());
      await controller.bindTrack(8);
      expect(controller.primary, Duration.zero);
      expect(controller.canRemember(), isFalse);
      await controller.setOffset(const Duration(seconds: 1));
      await controller.bindTrack(9);
      expect(controller.primary, Duration.zero);
      await controller.bindTrack(7, preference: preference());
      expect(controller.primary.inMilliseconds, 260);
      controller.dispose();
    },
  );

  test(
    'a track replacement cannot save a late engine edit for either track',
    () async {
      final started = Completer<void>();
      final finish = Completer<void>();
      final controller = SubtitleOffsetController(
        write: (_, value) async {
          if (value == '0.750') {
            started.complete();
            await finish.future;
          }
        },
      )..setAvailable(primary: true, secondary: false);
      await controller.bindTrack(7, preference: preference());
      await controller.setRemembered(true);
      final stale = controller.setOffset(const Duration(milliseconds: 750));
      await started.future;
      final next = controller.bindTrack(8, preference: preference(track: 8));
      finish.complete();
      expect(await stale, isFalse);
      expect(await next, isTrue);
      expect(controller.primary, Duration.zero);
      expect(preference()!.read(), Duration.zero);
      expect(preference(track: 8)!.read(), isNull);
      controller.dispose();
    },
  );

  test(
    'only confirmed engine timings are stored and invalid saved data is ignored',
    () async {
      final selected = preference()!;
      final controller = SubtitleOffsetController(
        write: (_, _) async {},
        read: (_) async => '0.000',
        supportsSecondary: false,
      )..setAvailable(primary: true, secondary: true);
      await preferences.setString(selected.key, 'obsolete');
      await controller.bindTrack(7, preference: selected);
      expect(controller.isRemembered(), isFalse);
      expect(controller.canRemember(secondary: true), isFalse);
      await controller.setRemembered(true);
      expect(await controller.setOffset(const Duration(seconds: 2)), isFalse);
      expect(selected.read(), Duration.zero);
      controller.dispose();
    },
  );

  test(
    'downloaded playback uses its own edition, including older downloads with ambiguous source',
    () async {
      final account = AccountModel(
        name: 'Fixture',
        id: 'account1',
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel(serverId: 'server1'),
      );
      MediaStreamsModel sources(List<String> ids, {int? selected}) =>
          MediaStreamsModel(
            versionStreamIndex: selected,
            versionStreams: [
              for (final id in ids)
                VersionStreamModel(
                  name: id,
                  id: id,
                  index: ids.indexOf(id),
                  defaultAudioStreamIndex: null,
                  defaultSubStreamIndex: null,
                  videoStreams: [],
                  audioStreams: [],
                  subStreams: [],
                ),
            ],
          );
      final streams = sources(['source1', 'source2'], selected: 1);
      final item = _Item(streams);
      final online = PlaybackModel(
        item: item,
        media: null,
        playbackInfo: null,
        mediaStreams: streams,
      );
      final remembered = SubtitleOffsetPreference.forPlayback(
        preferences,
        account,
        online,
        7,
        false,
      )!;
      await remembered.write(const Duration(milliseconds: 400));
      expect(preference(source: 'source2')!.read()?.inMilliseconds, 400);
      OfflinePlaybackModel offline(List<String> versions, String owner) =>
          OfflinePlaybackModel(
            item: item,
            media: null,
            mediaStreams: streams,
            syncedItem: SyncedItem(
              id: item.id,
              userId: owner,
              itemModel: _Item(sources(versions)),
            ),
          );
      final saved = SubtitleOffsetPreference.forPlayback(
        preferences,
        account,
        offline(['source2'], account.id),
        7,
        false,
      );
      expect(saved!.read()?.inMilliseconds, 400);
      for (final uncertain in [
        offline([], account.id),
        offline(['source1', 'source2'], account.id),
        offline(['source2'], 'other-account'),
      ]) {
        expect(
          SubtitleOffsetPreference.forPlayback(
            preferences,
            account,
            uncertain,
            7,
            false,
          ),
          isNull,
        );
      }
    },
  );
}
