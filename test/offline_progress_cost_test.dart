import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as api;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/series_model.dart';
import 'package:jms/screens/syncing/sync_widgets.dart';

import 'package:jms/models/syncing/download_stream.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/sync/sync_provider_helpers.dart';
import 'package:jms/providers/sync_provider.dart';

final class _CountFiles extends IOOverrides {
  int checks = 0;
  @override
  File createFile(String path) => _FileProbe(super.createFile(path), this);
}

class _FileProbe extends Fake implements File {
  _FileProbe(this.file, this.probe);
  final File file;
  final _CountFiles probe;
  @override
  String get path => file.path;
  @override
  bool existsSync() {
    probe.checks++;
    return file.existsSync();
  }

  @override
  int lengthSync() {
    probe.checks++;
    return file.lengthSync();
  }

  @override
  FileStat statSync() {
    probe.checks++;
    return file.statSync();
  }
}

void main() {
  late Directory dir;
  late SyncedItem root;
  late ProviderContainer scope;
  SyncedItem row(String id) =>
      SyncedItem(id: id, userId: 'viewer', path: dir.path, videoFileName: '$id.bin', fileSize: 11);
  void setTask(String id, TaskStatus status, [double progress = 0]) {
    scope.read(downloadTasksProvider(id).notifier).state = DownloadStream(id: id, status: status, progress: progress);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('jms-aggregate-');
    root = SyncedItem(id: 'season', userId: 'viewer', path: dir.path);
    scope = ProviderContainer();
  });
  tearDown(() async {
    scope.dispose();
    await dir.delete(recursive: true);
  });

  testWidgets('downloaded count changes while another episode remains active', (tester) async {
    final item = root.copyWith(itemModel: SeriesModel.fromBaseDto(const api.BaseItemDto(id: 'season'), null));
    SyncedItem episode(String id) =>
        row(id).copyWith(itemModel: EpisodeModel.fromBaseDto(api.BaseItemDto(id: id), null));
    final a = episode('a'), b = episode('b');
    setTask('a', TaskStatus.running, .25);
    setTask('b', TaskStatus.running, .60);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          home: Scaffold(
            body: SyncSubtitle(syncItem: item, children: [a, b]),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Synced: 0'), findsOneWidget);
    b.videoFile.writeAsStringSync('saved');
    setTask('b', TaskStatus.complete, 1);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Synced: 1'), findsOneWidget);
    b.videoFile.deleteSync();
    setTask('b', TaskStatus.notFound);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Synced: 0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final count in [12, 240]) {
    test('one active download checks at most one file per progress event among $count entries', () {
      final rows = List.generate(count, (i) => row('e$i'));
      for (final value in rows.skip(1)) {
        value.videoFile.writeAsStringSync('data');
      }
      final status = syncDownloadStatusProvider(root, rows);
      final size = syncSizeProvider(root, rows);
      setTask('e0', TaskStatus.running, 0.11);
      final files = _CountFiles();
      IOOverrides.runWithIOOverrides(() {
        scope.listen(status, (_, _) {});
        scope.listen(size, (_, _) {});
        expect(scope.read(status)?.status, TaskStatus.running);
        expect(scope.read(size), 11 + 4 * (count - 1));
        final startup = files.checks;
        final samples = <int>[];
        var checks = 0;
        for (var i = 0; i < 14; i++) {
          files.checks = 0;
          final clock = Stopwatch()..start();
          double completed = 0;
          int? total;
          for (var tick = 1; tick <= 10; tick++) {
            setTask('e0', TaskStatus.running, tick / 20);
            completed += scope.read(status)!.progress;
            total = scope.read(size);
          }
          clock.stop();
          expect(completed, closeTo(2.75, 0.00001));
          expect(total, 11 + 4 * (count - 1));
          if (i >= 3) samples.add(clock.elapsedMicroseconds);
          checks = files.checks;
        }
        samples.sort();
        debugPrint('OFFLINE entries=$count startup_checks=$startup checks_per_10=$checks samples_us=$samples');
        expect(checks, lessThanOrEqualTo(10));
        expect(startup, lessThanOrEqualTo(count));
        expect(startup, greaterThanOrEqualTo(count - 1));
      }, files);
    });
  }

  test('file changes, cancellation, repeated playlist tracks and active averages stay in sync', () {
    final a = row('a'), b = row('b');
    final rows = [a, b, a, root.copyWith(id: 'container')];
    final status = syncDownloadStatusProvider(root, rows);
    final size = syncSizeProvider(root, rows);
    scope.listen(status, (_, _) {});
    scope.listen(size, (_, _) {});
    expect(scope.read(size), 33);
    setTask('a', TaskStatus.enqueued, -1);
    setTask('b', TaskStatus.running, .75);
    expect(scope.read(status)?.status, TaskStatus.running);
    expect(scope.read(status)?.progress, .25);
    setTask('b', TaskStatus.canceled);
    expect(scope.read(status)?.status, TaskStatus.enqueued);
    expect(scope.read(status)?.progress, 0);
    a.videoFile.writeAsStringSync('a');
    setTask('a', TaskStatus.complete, 1);
    expect(scope.read(size), 13);
    expect(scope.read(status)?.status, TaskStatus.notFound);
    b.videoFile.writeAsStringSync('bb');
    setTask('b', TaskStatus.complete, 1);
    expect(scope.read(size), 4);
    expect(scope.read(status)?.status, TaskStatus.complete);
    expect(scope.read(status)?.progress, 1);
    a.videoFile.deleteSync();
    setTask('a', TaskStatus.notFound);
    expect(scope.read(size), 24);
    expect(scope.read(status)?.status, TaskStatus.notFound);
  });

  test('a container without downloadable files never claims a completed group', () {
    final child = root.copyWith(id: 'empty');
    final provider = syncDownloadStatusProvider(root, [child]);
    expect(scope.read(provider)?.status, TaskStatus.notFound);
    setTask(child.id, TaskStatus.running, .3);
    expect(scope.read(provider)?.status, TaskStatus.running);
  });

  test('a replaced file path and an absent file fall back to the expected size', () {
    final a = row('a');
    const empty = <SyncedItem>[];
    a.videoFile.writeAsStringSync('new');
    expect(scope.read(syncSizeProvider(a, empty)), 3);
    final other = a.copyWith(videoFileName: 'not-downloaded.bin');
    expect(scope.read(syncSizeProvider(other, empty)), 11);
    expect(scope.read(syncDownloadStatusProvider(other, empty))?.status, TaskStatus.notFound);
    Directory(other.videoFile.path).createSync();
    setTask('a', TaskStatus.notFound);
    expect(scope.read(syncSizeProvider(other, empty)), 11);
  });
}
