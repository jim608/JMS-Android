import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/providers/image_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/wrappers/players/player_states.dart';

import 'support/playback_test_ref.dart';

class _Room extends StateNotifier<SyncPlayViewState> implements SyncPlayNotifier {
  _Room() : super(const SyncPlayViewState());

  void show(SyncPlayViewState view) => state = view;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Video extends StateNotifier<MediaControlsWrapper> implements VideoPlayerNotifier {
  _Video(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ProviderContainer _chapterContainer(_Player player, _Playback playback, {_Room? room}) {
  return ProviderContainer.test(overrides: [
    videoPlayerProvider.overrideWith((ref) => _Video(player)),
    syncPlayProvider.overrideWith((ref) => room ?? _Room()),
    playBackModel.overrideWith((ref) => playback),
    mediaPlaybackProvider.overrideWith((ref) => MediaPlaybackModel(duration: const Duration(seconds: 60))),
  ]);
}

class _Images extends Fake implements ImageNotifier {
  @override
  String getChapterUrl(String itemId, int chapterIndex,
          {dto.ImageType type = dto.ImageType.primary,
          int maxHeight = 576,
          int maxWidth = 384,
          int quality = 90}) =>
      '$itemId/$chapterIndex';
}

class _Playback extends Fake implements PlaybackModel {
  _Playback(this.chapters);
  @override
  final List<Chapter> chapters;
}

class _Player extends Fake implements MediaControlsWrapper {
  bool roomActive = false;
  @override
  bool get syncPlayActive => roomActive;
  @override
  final PlayerState lastState = PlayerState();
  final seeks = <Duration>[];
  Completer<void>? pending;
  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    await pending?.future;
    lastState.position = position;
  }
}

Chapter chapter(int seconds, {String? name}) => Chapter(
      name: name ?? '$seconds',
      imageUrl: '',
      startPosition: Duration(seconds: seconds),
    );

void main() {
  test('no chapters has no available directions', () {
    final navigation = <Chapter>[].navigationAt(const Duration(seconds: 10));
    expect(navigation.chapters, isEmpty);
    expect(navigation.previous, isNull);
    expect(navigation.next, isNull);
  });

  test(
      'unsorted duplicate and invalid starts are normalized without changing source',
      () {
    final first = chapter(10, name: 'first');
    final source = [
      chapter(30),
      first,
      chapter(-1),
      chapter(0),
      chapter(10, name: 'duplicate'),
      chapter(60),
      chapter(80)
    ];
    final navigation = source.navigationAt(const Duration(seconds: 10),
        duration: const Duration(seconds: 60));
    expect(
        navigation.chapters.map((chapter) => chapter.startPosition.inSeconds),
        [0, 10, 30]);
    expect(navigation.chapters[1], same(first));
    expect(source.first.startPosition.inSeconds, 30);
    expect(() => navigation.chapters.clear(), throwsUnsupportedError);
  });

  test('a playback index snapshots timestamps and handles forward and reverse seeking', () {
    final first = chapter(0), middle = chapter(10), last = chapter(20);
    final chapters = [last, middle, first, chapter(10), chapter(30)];
    final timeline = ChapterTimeline(chapters, duration: const Duration(seconds: 30));
    chapters.clear();
    expect(timeline.at(Duration.zero).chapters, [first, middle, last]);
    final atCut = timeline.at(const Duration(seconds: 10));
    expect(atCut.previous, same(first));
    expect(atCut.next, same(last));
    expect(timeline.at(const Duration(microseconds: 10000001)).previous, same(middle));
    expect(timeline.at(const Duration(microseconds: 9999999)).next, same(middle));
    expect(timeline.at(const Duration(seconds: 9)), timeline.at(const Duration(seconds: 1)));
    expect(timeline.at(Duration.zero).chapters, same(atCut.chapters));
  });

  test('unknown media duration does not discard server timestamps', () {
    final chapters = [chapter(0), chapter(100)];
    expect(chapters.navigationAt(Duration.zero).next?.startPosition,
        const Duration(seconds: 100));
    expect(
        chapters
            .navigationAt(Duration.zero, duration: Duration.zero)
            .next
            ?.startPosition,
        const Duration(seconds: 100));
  });

  test(
      'strict directions before first, on boundaries and after final do not wrap',
      () {
    final chapters = [chapter(10), chapter(20), chapter(30)];
    for (final entry in <(int, int?, int?)>[
      (0, null, 10),
      (10, null, 20),
      (15, 10, 20),
      (20, 10, 30),
      (30, 20, null),
      (40, 30, null),
    ]) {
      final navigation = chapters.navigationAt(Duration(seconds: entry.$1));
      expect(navigation.previous?.startPosition.inSeconds, entry.$2,
          reason: 'previous at ${entry.$1}');
      expect(navigation.next?.startPosition.inSeconds, entry.$3,
          reason: 'next at ${entry.$1}');
    }
  });

  test(
      'server timestamps must exist and be nonnegative; original thumbnail index is retained',
      () {
    final container = ProviderContainer.test(overrides: [
      imageUtilityProvider.overrideWithValue(_Images()),
    ]);
    final ref = playbackTestRef(container);
    final chapters = Chapter.chaptersFromInfo(
        'item',
        [
          const dto.ChapterInfo(name: 'missing'),
          const dto.ChapterInfo(name: 'negative', startPositionTicks: -1),
          const dto.ChapterInfo(name: 'zero', startPositionTicks: 0),
          const dto.ChapterInfo(name: 'valid', startPositionTicks: 100000010),
        ],
        ref);
    expect(chapters.map((chapter) => chapter.name), ['zero', 'valid']);
    expect(chapters.map((chapter) => chapter.imageUrl), ['item/2', 'item/3']);
    expect(chapters.last.startPosition, const Duration(microseconds: 10000001));
  });

  test(
      'provider seeks through wrapper once while pending and can navigate after completion',
      () async {
    final player = _Player()..pending = Completer<void>();
    final container = _chapterContainer(player, _Playback([
        chapter(30),
        chapter(0),
        chapter(10),
        chapter(10),
        chapter(-1),
        chapter(60)
      ]));
    final settings = VideoPlayerSettingsProviderNotifier(playbackTestRef(container));
    addTearDown(settings.dispose);
    final first = settings.nextChapter();
    await settings.nextChapter();
    await settings.prevChapter();
    expect(player.seeks, [const Duration(seconds: 10)]);
    player.pending!.complete();
    await first;
    player.pending = null;
    await settings.nextChapter();
    expect(player.seeks,
        [const Duration(seconds: 10), const Duration(seconds: 30)]);
    await settings.nextChapter();
    expect(player.seeks, hasLength(2));
    await settings.prevChapter();
    expect(player.seeks.last, const Duration(seconds: 10));
  });

  test('provider no-ops with no valid chapter or unavailable direction',
      () async {
    final player = _Player();
    final container = _chapterContainer(player, _Playback([]));
    final settings = VideoPlayerSettingsProviderNotifier(playbackTestRef(container));
    addTearDown(settings.dispose);
    await settings.nextChapter();
    await settings.prevChapter();
    container.read(playBackModel.notifier).state =
        _Playback([chapter(0), chapter(-1), chapter(60)]);
    await settings.nextChapter();
    await settings.prevChapter();
    expect(player.seeks, isEmpty);
  });

  test('failed seek releases the repeated-input guard', () async {
    final player = _Player()..pending = Completer<void>();
    final container = _chapterContainer(player, _Playback([chapter(0), chapter(10)]));
    final settings = VideoPlayerSettingsProviderNotifier(playbackTestRef(container));
    addTearDown(settings.dispose);
    final failed = expectLater(settings.nextChapter(), throwsStateError);
    player.pending!.completeError(StateError('synthetic seek failure'));
    await failed;
    player.pending = null;
    await settings.nextChapter();
    expect(player.seeks,
        [const Duration(seconds: 10), const Duration(seconds: 10)]);
  });

  test('room transitions cannot fall back to a local chapter seek', () async {
    final player = _Player();
    final room = _Room();
    final container = _chapterContainer(player, _Playback([chapter(0), chapter(10)]), room: room);
    final settings = VideoPlayerSettingsProviderNotifier(playbackTestRef(container));
    addTearDown(settings.dispose);
    for (final view in [
      const SyncPlayViewState(busy: true),
      const SyncPlayViewState(preparingPlayback: true),
      const SyncPlayViewState(recoveryActive: true),
      const SyncPlayViewState(leavePending: true),
      const SyncPlayViewState(
          room: SyncPlayControllerState(status: SyncPlayStatus.joining)),
      const SyncPlayViewState(
          room: SyncPlayControllerState(status: SyncPlayStatus.joined)),
      const SyncPlayViewState(
          room: SyncPlayControllerState(status: SyncPlayStatus.disconnected)),
    ]) {
      room.show(view);
      for (final active in [false, true]) {
        player.roomActive = active;
        await settings.nextChapter();
        await settings.prevChapter();
      }
    }
    expect(player.seeks, isEmpty);
    player.roomActive = true;
    room.show(SyncPlayViewState(
        room: SyncPlayControllerState(
      status: SyncPlayStatus.joined,
      clockSynchronized: true,
      group: SyncPlayGroup(
          groupId: 'group',
          groupName: 'room',
          lastUpdatedAt: DateTime.utc(2026)),
    )));
    await settings.nextChapter();
    expect(player.seeks, [const Duration(seconds: 10)]);
  });
}
