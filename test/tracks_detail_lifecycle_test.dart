import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/artist_model.dart';
import 'package:jms/models/playback/playback_queue_source.dart';
import 'package:jms/screens/details_screens/tracks_detail_screen.dart';

class _DelayedQueue extends PlaybackQueueSource {
  _DelayedQueue() : super(limit: 10);

  final requests = <Completer<List<ItemBaseModel>>>[];

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) {
    final result = Completer<List<ItemBaseModel>>();
    requests.add(result);
    return result.future;
  }
}

Future<_DelayedQueue> _mount(WidgetTester tester, {bool compact = false}) async {
  if (compact) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 360);
    addTearDown(tester.view.reset);
  }
  final queue = _DelayedQueue();
  final artist = ArtistModel.fromBaseDto(
    dto.BaseItemDto(id: 'performer', name: compact ? '特別巡演現場演出者與長篇專輯的完整名稱 2026 Live' : 'Performer'),
    null,
  );
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
          child: child!,
        ),
        home: Scaffold(
          body: TracksDetailsScreen(item: artist, queueSource: queue),
        ),
      ),
    ),
  );
  await tester.pump();
  expect(queue.requests, hasLength(1));
  return queue;
}

void main() {
  for (final failed in [false, true]) {
    testWidgets('closing a track list ignores a late response (failed: $failed)', (tester) async {
      final queue = await _mount(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      if (failed) {
        queue.requests.single.completeError(StateError('offline'));
      } else {
        queue.requests.single.complete([]);
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a long track list heading leaves the loading and empty states visible in landscape', (tester) async {
    final queue = await _mount(tester, compact: true);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byType(CircularProgressIndicator)).bottom, lessThanOrEqualTo(360));
    queue.requests.single.complete([]);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('Queue is empty')).bottom, lessThanOrEqualTo(360));
  });

  testWidgets('a failed track list can retry in place without exposing the error', (tester) async {
    final queue = await _mount(tester);
    queue.requests.single.completeError(StateError('private detail'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('private detail'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(queue.requests, hasLength(2));
    queue.requests.last.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('Queue is empty'), findsOneWidget);
  });
}
