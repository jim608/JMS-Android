import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/providers/audio_lyrics_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/wrappers/players/player_states.dart';

class _Item extends Fake implements ItemBaseModel {
  _Item(this.id);
  @override
  final String id;
}

class _Track extends Fake implements PlaybackModel {
  _Track(String id) : item = _Item(id);
  @override
  final ItemBaseModel item;
}

class _Lyrics extends AudioLyricsNotifier {
  _Lyrics(super.ref);
  int reads = 0;

  void load(String id, List<SyncedLyricLine> rawLines) {
    state = AudioLyricsState(itemId: id, rawLines: rawLines, trackDuration: const Duration(seconds: 40));
  }

  @override
  void updatePosition(Duration position) {
    reads++;
    super.updatePosition(position);
  }
}

class _Playback extends MediaControlsWrapper {
  _Playback(Ref ref) : super(ref: ref);
  final snapshots = StreamController<PlayerState>.broadcast(sync: true);
  @override
  Stream<PlayerState> get stateStream => snapshots.stream;
  @override
  Future<void> dispose() => snapshots.close();
}

class _Video extends VideoPlayerNotifier {
  _Video(super.ref) {
    state = _Playback(ref);
  }
}

void main() {
  const lines = [
    SyncedLyricLine(text: 'A', start: Duration(milliseconds: 950)),
    SyncedLyricLine(text: 'B', start: Duration(milliseconds: 1070)),
    SyncedLyricLine(text: 'C', start: Duration(seconds: 19)),
  ];

  test('the active line reuses the sorted timeline and gap markers across seeks', () {
    final c = ProviderContainer(overrides: [audioLyricsProvider.overrideWith(_Lyrics.new)]);
    addTearDown(c.dispose);
    final notifier = c.read(audioLyricsProvider.notifier) as _Lyrics;
    notifier.load('a', lines);
    final timeline = c.read(audioLyricsProvider).lines;
    expect(timeline.where((l) => l.isInstrumentalGap), hasLength(2));
    for (final ms in [950, 1070, 11070, 19000, 949, 0, 42999, 950, 1069, 1071]) {
      final position = Duration(milliseconds: ms);
      notifier.updatePosition(position);
      final state = c.read(audioLyricsProvider);
      expect(state.activeLineIndex, timeline.lastIndexWhere((l) => l.start <= position));
      expect(state.lines, same(timeline));
    }
    notifier.detachSync();
    expect(c.read(audioLyricsProvider).autoFollow, isFalse);
    notifier.returnToSync();
    expect(c.read(audioLyricsProvider).lines, same(timeline));
    expect(c.read(audioLyricsProvider).copyWith(trackDuration: const Duration(seconds: 20)).lines, hasLength(4));
    expect(c.read(audioLyricsProvider).copyWith(rawLines: const []).lines, isEmpty);
  });

  test('only the visible matching track receives precise positions without periodic wakeups', () {
    fakeAsync((clock) {
      final c = ProviderContainer(
        overrides: [
          audioLyricsProvider.overrideWith(_Lyrics.new),
          videoPlayerProvider.overrideWith(_Video.new),
          playBackModel.overrideWith((ref) => _Track('a')),
        ],
      );
      try {
        final lyrics = c.read(audioLyricsProvider.notifier) as _Lyrics;
        final renderer = (c.read(videoPlayerProvider) as _Playback).snapshots;
        final surface = c.listen(audioLyricsClockProvider, (_, _) {});
        expect(renderer.hasListener, isFalse);
        lyrics.load('a', lines);
        clock.elapse(Duration.zero);
        expect(renderer.hasListener, isTrue);
        renderer.add(PlayerState(position: const Duration(milliseconds: 950)));
        renderer.add(PlayerState(position: const Duration(milliseconds: 950), volume: 50));
        expect(lyrics.reads, 1);
        expect(c.read(audioLyricsProvider).activeLineIndex, 0);
        renderer.add(PlayerState(position: const Duration(milliseconds: 1070)));
        expect(c.read(audioLyricsProvider).activeLineIndex, 1);
        clock.elapse(const Duration(minutes: 30));
        expect(lyrics.reads, 2);
        expect(clock.periodicTimerCount, 0);
        c.read(playBackModel.notifier).state = _Track('b');
        clock.elapse(Duration.zero);
        expect(renderer.hasListener, isFalse);
        lyrics.load('b', lines);
        clock.elapse(Duration.zero);
        expect(renderer.hasListener, isTrue);
        renderer.add(PlayerState(position: const Duration(milliseconds: 11070)));
        expect(c.read(audioLyricsProvider).activeLineIndex, 2);
        surface.close();
        clock.elapse(Duration.zero);
        expect(renderer.hasListener, isFalse);
      } finally {
        c.dispose();
      }
    });
  });
}
