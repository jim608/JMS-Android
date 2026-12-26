import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:jms/services/playback/screen_awake.dart';

void main() {
  late List<bool> changes;
  late ScreenAwake controller;
  late ScreenAwakeRequest video;

  setUp(() {
    changes = [];
    controller = ScreenAwake((enabled) async => changes.add(enabled));
    video = controller.request();
  });

  test(
    'idle, paused, and repeated renderer updates do not toggle the display',
    () async {
      await video.setActive(false);
      await video.setActive(true);
      for (var i = 0; i < 600; i++) {
        await video.setActive(true);
      }
      await video.setActive(false);
      await video.setActive(false);
      await video.dispose();
      expect(changes, [true, false]);
    },
  );

  test('only the last viewer releases the shared screen request', () async {
    final book = controller.request();
    final photos = controller.request();
    await video.setActive(true);
    await book.setActive(true);
    await photos.setActive(true);
    await video.dispose();
    await photos.setActive(false);
    await photos.dispose();
    expect(changes, [true]);
    await book.dispose();
    expect(changes, [true, false]);
    await video.setActive(true, reassert: true);
    expect(changes, [true, false]);
  });

  test(
    'rapid play/pause/play while permission is pending needs a single grant',
    () async {
      final grant = Completer<void>();
      final lock = ScreenAwake((enabled) async {
        changes.add(enabled);
        if (enabled) await grant.future;
      }).request();
      final granted = lock.setActive(true);
      await Future<void>.delayed(Duration.zero);
      final paused = lock.setActive(false);
      final resumed = lock.setActive(true);
      expect(changes, [true]);
      grant.complete();
      await Future.wait([granted, paused, resumed]);
      expect(changes, [true]);
      await lock.dispose();
      expect(changes, [true, false]);
    },
  );

  test(
    'a late grant after exit is released once, never concurrently',
    () async {
      final grant = Completer<void>();
      var active = 0;
      var peak = 0;
      final lock = ScreenAwake((enabled) async {
        changes.add(enabled);
        active++;
        if (active > peak) peak = active;
        if (enabled) await grant.future;
        active--;
      }).request();
      final enabled = lock.setActive(true);
      await Future<void>.delayed(Duration.zero);
      final closed = lock.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(changes, [true]);
      grant.complete();
      await Future.wait([enabled, closed]);
      expect(peak, 1);
      expect(changes, [true, false]);
    },
  );

  test(
    'a new viewer during release gets the screen after the release finishes',
    () async {
      final release = Completer<void>();
      final manager = ScreenAwake((enabled) async {
        changes.add(enabled);
        if (!enabled) await release.future;
      });
      final old = manager.request();
      final next = manager.request();
      await old.setActive(true);
      final closing = old.dispose();
      await Future<void>.delayed(Duration.zero);
      final opened = next.setActive(true);
      expect(changes, [true, false]);
      release.complete();
      await Future.wait([closing, opened]);
      expect(changes, [true, false, true]);
      await next.dispose();
      expect(changes, [true, false, true, false]);
    },
  );

  test(
    'resume restores a lost Android flag only for active playback',
    () async {
      await video.setActive(false, reassert: true);
      await video.setActive(true);
      await video.setActive(true, reassert: true);
      await video.setActive(false);
      await video.setActive(false, reassert: true);
      expect(changes, [true, true, false]);
    },
  );

  test(
    'a denied request does not abort playback or retry on every tick',
    () async {
      var deny = true;
      final lock = ScreenAwake((enabled) async {
        changes.add(enabled);
        if (deny) throw StateError('denied');
      }).request();
      await lock.setActive(true);
      for (var i = 0; i < 600; i++) {
        await lock.setActive(true);
      }
      expect(changes, [true]);
      deny = false;
      await lock.setActive(true, reassert: true);
      await lock.dispose();
      expect(changes, [true, true, false]);
    },
  );
}
