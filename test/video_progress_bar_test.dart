import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/video_progress_bar.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/gapped_container_shape.dart';
import 'package:jms/widgets/shared/jms_slider.dart';

Chapter _chapter(int second, {String? label}) => Chapter(
  name: label ?? 'Chapter $second',
  imageUrl: '',
  startPosition: Duration(seconds: second),
);

PlaybackModel _item(List<Chapter> chapters, {MediaSegment? segment}) => PlaybackModel(
  media: null,
  playbackInfo: null,
  chapters: chapters,
  item: MovieModel.fromBaseDto(const BaseItemDto(id: 'chapter-fixture', name: 'Sample'), null),
  mediaSegments: segment == null ? null : MediaSegmentsModel(segments: [segment]),
);

const _surface = ValueKey('bar');

Future<ProviderContainer> _mount(
  WidgetTester tester,
  PlaybackModel model, {
  double width = 400,
  double scale = 1,
  bool dpad = false,
  bool readOnly = false,
  ValueChanged<Duration>? onSeek,
}) async {
  final container = ProviderContainer.test(
    overrides: [playBackModel.overrideWith((_) => model), videoPlayerProvider.overrideWith(VideoPlayerNotifier.new)],
  );
  final theme = ThemeData.light();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme.copyWith(
          sliderTheme: const SliderThemeData(trackHeight: 10),
          colorScheme: theme.colorScheme.copyWith(onPrimary: Colors.red, onSurface: Colors.green),
        ),
        builder: (context, child) => AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.single,
            inputDevice: dpad ? InputDevice.dPad : InputDevice.pointer,
            controllerMode: dpad,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: const PosterDefaults(size: 280, ratio: .55),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: width,
              height: 36,
              child: RepaintBoundary(
                key: _surface,
                child: ColoredBox(
                  color: Colors.black,
                  child: Consumer(
                    builder: (context, ref, _) {
                      final state = ref.watch(mediaPlaybackProvider);
                      return VideoProgressBar(
                        timerReset: () {},
                        duration: state.duration,
                        position: state.position,
                        buffer: state.buffer,
                        buffering: state.buffering,
                        onPositionChanged: readOnly ? null : (time) async => onSeek?.call(time),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return container;
}

Future<void> _tick(
  WidgetTester tester,
  ProviderContainer container,
  int milliseconds, {
  int seconds = 120,
  bool buffering = false,
}) async {
  final playback = container.read(mediaPlaybackProvider.notifier);
  playback.state = playback.state.copyWith(
    position: Duration(milliseconds: milliseconds),
    duration: Duration(seconds: seconds),
    buffer: Duration(seconds: seconds),
    buffering: buffering,
  );
  await tester.pump(const Duration(milliseconds: 16));
}

Future<int> _pixel(WidgetTester tester, int x, int y) async {
  final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(_surface));
  return (await tester.runAsync(() async {
    final image = await render.toImage();
    try {
      final bytes = await image.toByteData();
      return bytes!.getUint32((y * image.width + x) * 4);
    } finally {
      image.dispose();
    }
  }))!;
}

void main() {
  testWidgets('holding a direction key preserves the user target across incoming playback ticks', (tester) async {
    final seeks = <Duration>[];
    final scope = await _mount(tester, _item([]), dpad: true, onSeek: seeks.add);
    await _tick(tester, scope, 10000);
    await tester.pumpAndSettle();
    final button = tester.state<FocusButtonState>(find.byType(FocusButton).first);
    button.focusNode.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await _tick(tester, scope, 11000);
    final preview = find.text('00:16').evaluate().length;
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final thumb = tester.widget<JmsSlider>(find.byType(JmsSlider)).value;
    expect(seeks, isEmpty);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(seeks, [const Duration(seconds: 22)]);
    expect(preview, 1);
    expect(thumb, 22000);
  });

  testWidgets('a display-only timeline cannot trap direction keys or fake a seek', (tester) async {
    final scope = await _mount(tester, _item([]), dpad: true, readOnly: true);
    await _tick(tester, scope, 20000);
    await tester.pumpAndSettle();
    final focusables = find.descendant(of: find.byKey(_surface), matching: find.byType(FocusButton));
    for (final e in focusables.evaluate()) {
      final state = (e as StatefulElement).state as FocusButtonState;
      expect(state.focusNode.canRequestFocus, isFalse);
    }
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(_surface)));
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    final actual = tester.widget<JmsSlider>(find.byType(JmsSlider)).value;
    await gesture.up();
    await tester.pumpAndSettle();
    expect(actual, 20000);
  });

  testWidgets('buffering temporarily hides markers and restores the most recent timeline', (tester) async {
    final scope = await _mount(tester, _item([_chapter(30)]));
    await _tick(tester, scope, 98000, buffering: true);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(await _pixel(tester, 103, 18), isNot(0xf44336ff));
    scope.read(playBackModel.notifier).state = _item([_chapter(60)]);
    await _tick(tester, scope, 98000);
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(await _pixel(tester, 203, 18), 0xf44336ff);
    expect(await _pixel(tester, 103, 18), isNot(0xf44336ff));
  });

  testWidgets('buffer drawing tracks position and palette changes at constant dimensions', (tester) async {
    Future<void> draw(double thumb, Color accent) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 400,
            height: 16,
            child: RepaintBoundary(
              key: _surface,
              child: ColoredBox(
                color: Colors.black,
                child: GappedContainerShape(activeColor: accent, inActiveColor: Colors.green, thumbPosition: thumb),
              ),
            ),
          ),
        ),
      ),
    );
    await draw(0.25, Colors.red);
    expect(await _pixel(tester, 200, 8), 0x4caf50ff);
    await draw(0.75, Colors.red);
    expect(await _pixel(tester, 200, 8), 0xf44336ff);
    await draw(0.75, Colors.blue);
    expect(await _pixel(tester, 200, 8), 0x2196f3ff);
    await draw(0.0, Colors.blue);
    expect(await _pixel(tester, 3, 8), 0x000000ff);
    expect(await _pixel(tester, 20, 8), 0x4caf50ff);
    await draw(1.0, Colors.blue);
    expect(await _pixel(tester, 396, 8), 0x000000ff);
    expect(await _pixel(tester, 380, 8), 0x2196f3ff);
  });

  testWidgets('during a compact layout transition an empty timeline has no invalid geometry', (tester) async {
    final scope = await _mount(tester, _item([_chapter(1)]), width: 0.5);
    expect(tester.takeException(), isNull);
    await _tick(tester, scope, -1, seconds: 0);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('progress update cost stays bounded with 240 chapters', (tester) async {
    final chapters = List.generate(240, (i) => _chapter(i + 1));
    final scope = await _mount(tester, _item(chapters));
    await _tick(tester, scope, 10400, seconds: 360);
    await tester.pump();
    final count = find
        .descendant(of: find.byKey(_surface), matching: find.byWidgetPredicate((_) => true))
        .evaluate()
        .length;
    var builds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) => builds++;
    try {
      for (var i = 1; i <= 12; i++) {
        await _tick(tester, scope, 10400 + 40 * i, seconds: 360);
      }
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    debugPrint('TIMELINE descendants=$count builds=$builds ticks=12 chapters=240');
    expect(count, lessThan(100));
    expect(builds, lessThan(1200));
  });

  testWidgets('a paused timeline replaces chapter dots without requiring a playback tick', (tester) async {
    final scope = await _mount(tester, _item([_chapter(30)]));
    await _tick(tester, scope, 90000);
    await tester.pumpAndSettle();
    const red = 0xf44336ff;
    expect(await _pixel(tester, 103, 18), red);
    scope.read(playBackModel.notifier).state = _item([_chapter(60)]);
    await tester.pumpAndSettle();
    expect(await _pixel(tester, 103, 18), isNot(red));
    expect(await _pixel(tester, 203, 18), red);
    await _tick(tester, scope, 10000);
    await tester.pumpAndSettle();
    expect(await _pixel(tester, 203, 18), isNot(red));
    await _tick(tester, scope, 81000);
    await tester.pumpAndSettle();
    expect(await _pixel(tester, 203, 18), red);
    await _tick(tester, scope, 81000, seconds: 240);
    await tester.pumpAndSettle();
    expect(await _pixel(tester, 103, 18), red);
    expect(await _pixel(tester, 203, 18), isNot(red));
  });

  testWidgets('short skip segments have millisecond-accurate edges in a paused timeline', (tester) async {
    final scope = await _mount(
      tester,
      _item(
        [],
        segment: MediaSegment(
          type: MediaSegmentType.intro,
          start: const Duration(milliseconds: 10250),
          end: const Duration(milliseconds: 10750),
        ),
      ),
    );
    await _tick(tester, scope, 4000, seconds: 20);
    await tester.pumpAndSettle();
    expect(await _pixel(tester, 210, 33), 0x69f0aeff);
    expect(await _pixel(tester, 202, 33), 0x000000ff);
    expect(await _pixel(tester, 218, 33), 0x000000ff);
    scope.read(playBackModel.notifier).state = _item([]);
    await tester.pumpAndSettle();
    expect(await _pixel(tester, 210, 33), 0x000000ff);
  });

  testWidgets('preview at a chapter cut chooses the new chapter from unsorted duplicate starts', (tester) async {
    final scope = await _mount(
      tester,
      _item([_chapter(30, label: 'Part A'), _chapter(0, label: 'Intro'), _chapter(30, label: 'Copy')]),
    );
    await _tick(tester, scope, 10000);
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
    final rect = tester.getRect(find.byKey(_surface));
    await pointer.moveTo(rect.centerLeft + const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(find.text('00:30'), findsOneWidget);
    expect(find.text('Part A'), findsOneWidget);
    await pointer.moveTo(rect.centerLeft + const Offset(50, 0));
    await tester.pumpAndSettle();
    expect(find.text('Intro'), findsOneWidget);
  });

  testWidgets('narrow timeline text preview stays inside the screen at high text scale', (tester) async {
    final scope = await _mount(tester, _item([_chapter(0, label: 'Long title ' * 48)]), width: 85, scale: 2);
    await _tick(tester, scope, 10000, seconds: 7200);
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
    await pointer.moveTo(tester.getCenter(find.byKey(_surface)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('01:00:00'), findsOneWidget);
  });
}
