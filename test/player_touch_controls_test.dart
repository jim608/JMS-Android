import 'dart:async';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/media_segments_model.dart' as media;
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/providers/pip_provider.dart';
import 'package:jms/providers/playback_orientation_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/video_player_options_sheet.dart';
import 'package:jms/screens/video_player/video_player_controls.dart';
import 'package:jms/services/syncplay/syncplay_player_commands.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/input_detector.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/wrappers/players/player_states.dart';
import 'package:jms/widgets/shared/jms_slider.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Player extends MediaControlsWrapper {
  _Player(Ref ref) : super(ref: ref);
  int toggles = 0;
  int plays = 0;
  final seeks = <Duration>[];
  final pendingSeeks = <Completer<void>>[];
  Completer<void>? pauseReport;
  bool syncActive = false;
  @override
  bool get syncPlayActive => syncActive || super.syncPlayActive;
  @override
  bool get hasPlayer => true;
  @override
  Future<void> playOrPause() async {
    toggles++;
    ref.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(playing: !s.playing));
  }

  @override
  Future<void> play({bool userInitiated = true}) async {
    plays++;
    ref.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(playing: true));
  }

  @override
  Future<void> pause() async {
    ref.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(playing: false));
    await pauseReport?.future;
  }

  @override
  PlayerState get lastState => PlayerState(playing: ref.read(mediaPlaybackProvider).playing);

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    if (pendingSeeks.isNotEmpty) await pendingSeeks.removeAt(0).future;
  }

  @override
  Future<void> dispose() async {}
}

class _RoomCommands implements SyncPlayPlayerCommands {
  @override
  bool get active => true;

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> stop() async {}
}

class _Room extends SyncPlayNotifier {
  _Room(super.ref);
  void setBusy(bool busy) => state = SyncPlayViewState(busy: busy);
}

class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref) {
    state = _Player(ref);
  }
}

Finder get _overlay => find
    .ancestor(
      of: find.byIcon(IconsaxPlusLinear.more),
      matching: find.byType(AnimatedOpacity),
    )
    .first;

double _opacity(WidgetTester tester) => tester.widget<AnimatedOpacity>(_overlay).opacity;

Future<ProviderContainer> _mount(
  WidgetTester tester, {
  bool initialPointer = false,
  TargetPlatform platform = TargetPlatform.iOS,
  bool desktop = false,
  bool controllerMode = false,
  Size? viewport,
  bool withOpening = false,
  media.MediaSegmentsModel? segments,
  String chapterName = 'Part A',
  GestureScaleUpdateCallback? onScaleUpdate,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport ?? (desktop ? const Size(1280, 720) : const Size(844, 390));
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final item = MovieModel.fromBaseDto(const BaseItemDto(id: 'touch-fixture', name: 'Synthetic touch fixture'), null);
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      if (platform == TargetPlatform.android)
        playbackOrientationProvider.overrideWith((ref) {
          final orientation = PlaybackOrientation(androidHandheld: true)..launch(tester.view);
          ref.onDispose(orientation.dispose);
          return orientation;
        }),
      sharedPreferencesProvider.overrideWithValue(preferences),
      sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: preferences)),
      videoPlayerProvider.overrideWith((ref) => _Notifier(ref)),
      if (controllerMode) syncPlayProvider.overrideWith(_Room.new),
      playBackModel.overrideWith((ref) => PlaybackModel(
            item: item,
            media: null,
            playbackInfo: null,
            mediaSegments: segments,
            chapters: withOpening
                ? [
                    Chapter(name: 'OP', imageUrl: '', startPosition: Duration.zero),
                    Chapter(name: chapterName, imageUrl: '', startPosition: const Duration(seconds: 31)),
                  ]
                : null,
          )),
      mediaPlaybackProvider.overrideWith((ref) => MediaPlaybackModel(
            state: VideoPlayerState.fullScreen,
            playing: true,
            duration: const Duration(minutes: 10),
          )),
      pipStateProvider.overrideWith((ref) => Stream.value(false)),
    ],
    child: MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [if (controllerMode) ControllerFocusObserver(enabled: () => true)],
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => InputDetector(
        isDesktop: initialPointer,
        htpcMode: false,
        controllerMode: controllerMode,
        child: (device) => AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: controllerMode
                ? ViewSize.tablet
                : desktop
                    ? ViewSize.desktop
                    : ViewSize.phone,
            layoutMode: LayoutMode.single,
            inputDevice: device,
            platform: platform,
            isDesktop: desktop,
            controllerMode: controllerMode && InputDetector.activeControllerMode == true,
            posterDefaults: const PosterDefaults(size: 280, ratio: 0.55),
            controller: const {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: controllerMode
              ? MediaQuery(
                  data: MediaQuery.of(context).copyWith(navigationMode: NavigationMode.directional),
                  child: ControllerNavigation(onBack: () => navigator.currentState!.maybePop(), child: child!),
                )
              : child!,
        ),
      ),
      home: Scaffold(body: GestureDetector(onScaleUpdate: onScaleUpdate, child: const DesktopControls())),
    ),
  ));
  await tester.pump();
  return ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
}

Future<TestGesture> _startProgressDrag(WidgetTester tester, double delta) async {
  final slider = tester.getRect(find.byType(JmsSlider).first);
  final drag = await tester.startGesture(slider.center);
  await drag.moveTo(slider.center + Offset(delta, 0));
  await tester.pump();
  return drag;
}

Future<void> _dragProgress(WidgetTester tester, double delta) async {
  final drag = await _startProgressDrag(tester, delta);
  await drag.up();
  await tester.pump();
}

class _PhoneLevels {
  final brightness = <double>[];
  final volume = <double>[];
  Completer<double>? pendingVolume;

  _PhoneLevels(WidgetTester tester) {
    tester.view.display.size = const Size(844, 390);
    addTearDown(tester.view.display.resetSize);
    final messenger = tester.binding.defaultBinaryMessenger;
    const light = MethodChannel('github.com/aaassseee/screen_brightness');
    const audio = MethodChannel('com.kurenai7968.volume_controller.method');
    messenger.setMockMethodCallHandler(light, (call) async {
      if (call.method == 'getApplicationScreenBrightness') return 0.35;
      if (call.method == 'setApplicationScreenBrightness') brightness.add(call.arguments['brightness'] as double);
      return null;
    });
    messenger.setMockMethodCallHandler(audio, (call) async {
      if (call.method == 'getVolume') return pendingVolume?.future ?? 0.5;
      if (call.method == 'setVolume') volume.add(call.arguments['volume'] as double);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(light, null);
      messenger.setMockMethodCallHandler(audio, null);
    });
  }
}

void main() {
  group('Steam Deck segment prompts', () {
    const linux = TargetPlatformVariant({TargetPlatform.linux});
    final skip = find.byKey(const ValueKey('skip-segment'));
    FocusNode skipFocus(WidgetTester tester) =>
        Focus.of(tester.element(find.descendant(of: skip, matching: find.byType(Text)).first));

    media.MediaSegment segment(media.MediaSegmentType type, {int start = 10, int end = 70}) => media.MediaSegment(
          type: type,
          start: Duration(seconds: start),
          end: Duration(seconds: end),
          explicitBounds: true,
        );

    Future<ProviderContainer> mountDeck(
      WidgetTester tester, {
      bool chapter = false,
      List<media.MediaSegment>? segments,
    }) async {
      final container = await _mount(
        tester,
        platform: TargetPlatform.linux,
        desktop: true,
        controllerMode: true,
        viewport: const Size(1280, 800),
        withOpening: chapter,
        segments: chapter ? null : media.MediaSegmentsModel(segments: segments ?? [segment(media.MediaSegmentType.intro)]),
      );
      await tester.pumpAndSettle();
      return container;
    }

    void moveTo(ProviderContainer container, int seconds) {
      container.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(position: Duration(seconds: seconds)));
    }

    for (final hidden in [false, true]) {
      testWidgets('A skips once on release without pausing, controls hidden=$hidden', (tester) async {
        final container = await mountDeck(tester);
        final player = container.read(videoPlayerProvider) as _Player;
        final play = FocusManager.instance.primaryFocus;
        if (hidden) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(_opacity(tester), 0);
        }
        moveTo(container, 10);
        await tester.pumpAndSettle();
        expect(skipFocus(tester).hasPrimaryFocus, isTrue);
        final button = tester.widget<Material>(find.descendant(of: skip, matching: find.byType(Material)).first);
        final outline = (button.shape! as OutlinedBorder).side;
        expect(outline.width, greaterThan(0));
        expect(outline.color, isNot(button.color));
        // Only use Android's scancode table for A, missing in Flutter's Linux
        // keyboard simulator. The player and Steam Input keys use Linux.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.gameButtonA, platform: 'android');
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.gameButtonA, platform: 'android');
        expect(player.seeks, isEmpty);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.gameButtonA, platform: 'android');
        await tester.pumpAndSettle();
        expect(player.toggles, 0);
        expect(player.seeks, [const Duration(seconds: 70)]);
        expect(skip, findsNothing);
        expect(_opacity(tester), hidden ? 0 : 1);
        if (!hidden) expect(FocusManager.instance.primaryFocus, same(play));
      }, variant: linux);
    }

    for (final type in [
      media.MediaSegmentType.recap,
      media.MediaSegmentType.outro,
      media.MediaSegmentType.commercial,
      media.MediaSegmentType.preview,
    ]) {
      testWidgets('Enter skips ${type.name} without pausing', (tester) async {
        final container = await mountDeck(tester, segments: [segment(type)]);
        final player = container.read(videoPlayerProvider) as _Player;
        moveTo(container, 10);
        await tester.pumpAndSettle();
        expect(skipFocus(tester).hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(player.seeks, [const Duration(seconds: 70)]);
        expect(player.toggles, 0);
      }, variant: linux);
    }

    testWidgets('a held dismissal cannot discard the next prompt', (tester) async {
      final container = await mountDeck(tester, segments: [
        segment(media.MediaSegmentType.recap),
        segment(media.MediaSegmentType.intro, start: 70, end: 130),
      ]);
      moveTo(container, 69);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final dismiss = find.byKey(const ValueKey('dismiss-segment'));
      final label = tester.element(find.descendant(of: dismiss, matching: find.byType(Text)).first);
      expect(Focus.of(label).hasPrimaryFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      moveTo(container, 70);
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(skip, findsOneWidget);
      expect((container.read(videoPlayerProvider) as _Player).toggles, 0);
    }, variant: linux);

    testWidgets('a held confirmation cannot skip the adjacent segment', (tester) async {
      final container = await mountDeck(tester, segments: [
        segment(media.MediaSegmentType.intro),
        segment(media.MediaSegmentType.intro, start: 70, end: 130),
      ]);
      final player = container.read(videoPlayerProvider) as _Player;
      moveTo(container, 69);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      moveTo(container, 70);
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      expect(player.seeks, isEmpty);
      expect(player.toggles, 0);
      expect(skipFocus(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(player.seeks, [const Duration(seconds: 130)]);
    }, variant: linux);

    testWidgets('a busy room cannot take focus or inherit a held confirmation when ready', (tester) async {
      final container = await mountDeck(tester);
      final player = container.read(videoPlayerProvider) as _Player;
      final room = container.read(syncPlayProvider.notifier) as _Room;
      final play = FocusManager.instance.primaryFocus;
      room.setBusy(true);
      moveTo(container, 10);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(skip).onPressed, isNull);
      expect(FocusManager.instance.primaryFocus, same(play));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      room.setBusy(false);
      await tester.pumpAndSettle();
      expect(skipFocus(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      expect(player.toggles, 0);
      expect(player.seeks, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(player.seeks, [const Duration(seconds: 70)]);
    }, variant: linux);

    testWidgets('a prompt appearing under the options menu preserves the opener on return', (tester) async {
      final container = await mountDeck(tester);
      final opener = Focus.of(tester.element(find.byIcon(IconsaxPlusLinear.more)))..requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(VideoOptions), findsOneWidget);
      moveTo(container, 10);
      await tester.pumpAndSettle();
      expect(skip, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(VideoOptions), findsNothing);
      expect(skip, findsOneWidget);
      expect(opener.hasPrimaryFocus, isTrue);
    }, variant: linux);

    testWidgets('Steam Input Enter skips an opening chapter already visible at startup', (tester) async {
      final container = await mountDeck(tester, chapter: true);
      final player = container.read(videoPlayerProvider) as _Player;
      expect(skipFocus(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(player.seeks, [const Duration(seconds: 31)]);
      expect(player.toggles, 0);
    }, variant: linux);

    testWidgets('an opening does not steal focus from a control selected with the D-pad', (tester) async {
      final container = await mountDeck(tester);
      final play = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final selected = FocusManager.instance.primaryFocus;
      expect(selected, isNot(same(play)));
      moveTo(container, 10);
      await tester.pumpAndSettle();
      expect(skip, findsOneWidget);
      expect(FocusManager.instance.primaryFocus, same(selected));
    }, variant: linux);

    for (final replay in [false, true]) {
      testWidgets('an expiring prompt cancels a held Enter press, replay=$replay', (tester) async {
        final container = await mountDeck(tester);
        final player = container.read(videoPlayerProvider) as _Player;
        final play = FocusManager.instance.primaryFocus;
        moveTo(container, 10);
        await tester.pumpAndSettle();
        expect(skipFocus(tester).hasPrimaryFocus, isTrue);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        moveTo(container, 70);
        await tester.pumpAndSettle();
        expect(skip, findsNothing);
        expect(FocusManager.instance.primaryFocus, same(play));
        if (replay) {
          moveTo(container, 10);
          await tester.pumpAndSettle();
          expect(skipFocus(tester).hasPrimaryFocus, isTrue);
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        expect(player.seeks, isEmpty);
        expect(player.toggles, 0);
      }, variant: linux);
    }

    testWidgets('hiding the controls leaves the opening selected and the next press wakes after skip', (tester) async {
      final container = await mountDeck(tester, chapter: true);
      final player = container.read(videoPlayerProvider) as _Player;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_opacity(tester), 0);
      expect(skipFocus(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(skip, findsNothing);
      expect(_opacity(tester), 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_opacity(tester), 1);
      expect(player.seeks, [const Duration(seconds: 31)]);
      expect(player.toggles, 0);
    }, variant: linux);

    testWidgets('Steam Input returns from a trackpad hover to a visible skip instead of pausing', (tester) async {
      final container = await mountDeck(tester);
      final player = container.read(videoPlayerProvider) as _Player;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(110, 260));
      await mouse.moveTo(const Offset(111, 260));
      await tester.pumpAndSettle();
      expect(InputDetector.activeControllerMode, isFalse);
      moveTo(container, 10);
      await tester.pumpAndSettle();
      expect(skipFocus(tester).hasPrimaryFocus, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(skipFocus(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(player.toggles, 0);
      expect(player.seeks, [const Duration(seconds: 70)]);
    }, variant: linux);

    testWidgets('a Linux pointer user retains focus when an opening is offered', (tester) async {
      await _mount(tester, platform: TargetPlatform.linux, desktop: true, initialPointer: true, withOpening: true);
      await tester.pumpAndSettle();
      expect(skipFocus(tester).hasPrimaryFocus, isFalse);
    }, variant: linux);
  });

  for (final (size, scale, opening) in const [
    (Size(320, 640), 1.0, false),
    (Size(320, 560), 1.75, false),
    (Size(390, 844), 1.0, false),
    (Size(844, 390), 1.0, false),
    (Size(320, 640), 1.0, true),
    (Size(320, 560), 1.75, true),
  ]) {
    testWidgets('chapter preview leaves the title and timeline clear at $size × $scale, opening=$opening', (
      tester,
    ) async {
      const chapter = '在月台上等待的陌生人';
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final scope = await _mount(tester, viewport: size, withOpening: true, chapterName: chapter);
      if (!opening) {
        scope.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(position: const Duration(seconds: 251)));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final slider = find.byType(JmsSlider).first;
      final track = tester.getRect(slider);
      final title = find.text('Synthetic touch fixture');
      final original = tester.getRect(title);
      final skip = find.byKey(const ValueKey('skip-segment'));
      final initialSkip = opening ? tester.getRect(skip) : null;
      final drag = await tester.startGesture(track.centerLeft + Offset(track.width * .15, 0));
      await drag.moveTo(track.centerLeft + Offset(track.width * .5505, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text(chapter), findsOneWidget);
      expect(find.text('05:30'), findsOneWidget);
      expect(tester.getRect(find.text('05:30')).height, greaterThanOrEqualTo(12));
      final card = tester.getRect(
        find.ancestor(
          of: find.text(chapter),
          matching: find.byWidgetPredicate((widget) => widget is Container && widget.child is Wrap),
        ),
      );
      expect(card.left, greaterThanOrEqualTo(0));
      expect(card.right, lessThanOrEqualTo(size.width));
      expect(card.top, greaterThan(tester.getBottomRight(find.byIcon(Icons.stop_rounded)).dy));
      expect(card.bottom, lessThan(track.top));
      if (usesPortraitPlayer(size)) {
        expect(card.bottom, lessThan(original.top));
        expect(find.byIcon(Icons.fullscreen_rounded).hitTestable(), findsOneWidget);
        expect(tester.getRect(title), original);
      }
      if (opening) {
        expect(skip.hitTestable(), findsOneWidget);
        expect(tester.getRect(skip), initialSkip);
        expect(find.byKey(const ValueKey('dismiss-segment')).hitTestable(), findsOneWidget);
        expect(card.bottom, lessThan(tester.getTopLeft(skip).dy));
      }
      expect(tester.getRect(slider), track);
      await drag.cancel();
      await tester.pump();
      expect(tester.getRect(slider), track);
      expect(find.text(chapter), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('opening keeps both actions and transport reachable across rotation and a cutout', (tester) async {
    const portrait = Size(390, 844);
    const landscape = Size(844, 390);
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final container = await _mount(tester, platform: TargetPlatform.android, viewport: portrait, withOpening: true);
    final skip = find.byKey(const ValueKey('skip-segment'));
    final keep = find.byKey(const ValueKey('dismiss-segment'));
    for (final viewport in [portrait, landscape, portrait]) {
      final upright = viewport == portrait;
      tester.view.physicalSize = viewport;
      tester.view.padding = upright
          ? const FakeViewPadding(top: 47, bottom: 34)
          : const FakeViewPadding(left: 47, right: 47, bottom: 21);
      tester.view.viewPadding = tester.view.padding;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(skip.hitTestable(), findsOneWidget);
      expect(keep.hitTestable(), findsOneWidget);
      expect(find.byIcon(IconsaxPlusBold.pause).hitTestable(), findsOneWidget);
      if (upright) expect(find.byIcon(Icons.fullscreen_rounded).hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(skip).dy, greaterThan(tester.view.padding.top));
      expect(tester.getBottomRight(keep).dx, lessThan(viewport.width - tester.view.padding.right));
      expect(tester.takeException(), isNull);
    }
    expect((container.read(videoPlayerProvider) as _Player).seeks, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('larger text leaves the skip prompt and title controls separate', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.75;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _mount(tester, platform: TargetPlatform.android, viewport: const Size(320, 560), withOpening: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final keep = find.byKey(const ValueKey('dismiss-segment'));
    final full = find.byIcon(Icons.fullscreen_rounded);
    expect(find.byKey(const ValueKey('skip-segment')).hitTestable(), findsOneWidget);
    expect(keep.hitTestable(), findsOneWidget);
    expect(full.hitTestable(), findsOneWidget);
    expect(tester.getBottomRight(keep).dy, lessThan(tester.getTopLeft(full).dy));
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  for (final size in const [Size(411, 891), Size(320, 560), Size(360, 800)]) {
    testWidgets('portrait opening leaves full screen and transport tappable at $size', (tester) async {
      final container = await _mount(tester, platform: TargetPlatform.android, viewport: size, withOpening: true);
      final player = container.read(videoPlayerProvider) as _Player;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final skip = find.byKey(const ValueKey('skip-segment'));
      final keep = find.byKey(const ValueKey('dismiss-segment'));
      final full = find.byIcon(Icons.fullscreen_rounded);
      expect(skip.hitTestable(), findsOneWidget);
      expect(keep.hitTestable(), findsOneWidget);
      expect(full.hitTestable(), findsOneWidget);
      expect(find.byIcon(IconsaxPlusBold.pause).hitTestable(), findsOneWidget);
      expect(tester.getBottomRight(keep).dy, lessThan(tester.getTopLeft(full).dy));
      await tester.tap(full);
      await tester.pumpAndSettle();
      expect(_opacity(tester), 0);
      expect(keep.hitTestable(), findsOneWidget);
      expect(skip.hitTestable(), findsOneWidget);
      await tester.tap(keep);
      await tester.pumpAndSettle();
      expect(skip, findsNothing);
      expect(player.seeks, isEmpty);
      expect(player.toggles, 0);
      expect(tester.takeException(), isNull);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }

  testWidgets('Android phone keeps short swipes while reading native levels', (tester) async {
    final levels = _PhoneLevels(tester);
    final container = await _mount(tester, platform: TargetPlatform.android, onScaleUpdate: (_) {});
    final player = container.read(videoPlayerProvider) as _Player;
    final sideways = await tester.startGesture(const Offset(640, 170));
    await sideways.moveBy(const Offset(42, -16));
    await sideways.up();
    await tester.pump(kDoubleTapTimeout);
    expect(levels.volume, isEmpty);
    final left = await tester.startGesture(const Offset(125, 180));
    await left.moveBy(const Offset(5, -16));
    await left.up();
    await tester.pump();
    expect(levels.brightness.single, inExclusiveRange(0.4, 0.45));
    levels.pendingVolume = Completer<double>();
    final right = await tester.startGesture(const Offset(740, 170));
    await right.moveBy(const Offset(0, -25));
    await right.moveBy(const Offset(0, -15));
    await right.up();
    expect(levels.volume, isEmpty);
    levels.pendingVolume!.complete(0.5);
    await tester.pump(kDoubleTapTimeout);
    expect(levels.volume.single, inExclusiveRange(0.65, 0.75));
    expect(player.seeks, isEmpty);
    expect(player.toggles, 0);
    expect(_opacity(tester), 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android phone honors reversed and disabled swipes near the top', (tester) async {
    final levels = _PhoneLevels(tester);
    final container = await _mount(tester, platform: TargetPlatform.android, onScaleUpdate: (_) {});
    final settings = container.read(videoPlayerSettingsProvider.notifier);
    settings.setReverseEdgeGestures(true);
    await tester.pump(const Duration(seconds: 10));
    final drag = await tester.startGesture(const Offset(145, 25));
    await drag.moveBy(const Offset(0, 40));
    await drag.up();
    await tester.pump();
    expect(levels.volume.single, lessThan(0.5));
    expect(levels.brightness, isEmpty);
    settings.setEnableEdgeGestures(false);
    await tester.pump();
    await tester.dragFrom(const Offset(660, 220), const Offset(0, -90));
    await tester.pump(kDoubleTapTimeout);
    expect(levels.brightness, isEmpty);
    expect(levels.volume, hasLength(1));
    expect(_opacity(tester), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android phone leaves vertical pinches, playback buttons and the timeline alone', (tester) async {
    final levels = _PhoneLevels(tester);
    final scales = <double>[];
    final container = await _mount(
      tester,
      platform: TargetPlatform.android,
      onScaleUpdate: (details) => scales.add(details.scale),
    );
    final player = container.read(videoPlayerProvider) as _Player;
    final first = await tester.startGesture(const Offset(140, 130));
    final second = await tester.startGesture(const Offset(140, 220));
    await first.moveBy(const Offset(0, -45));
    await second.moveBy(const Offset(0, 45));
    await first.up();
    await second.up();
    await tester.pump(kDoubleTapTimeout);
    expect(scales, contains(greaterThan(1)));
    await tester.tapAt(const Offset(422, 195));
    await tester.pump();
    expect(player.toggles, 1);
    await _dragProgress(tester, 80);
    expect(player.seeks, isNotEmpty);
    expect(levels.brightness, isEmpty);
    expect(levels.volume, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android phone ignores cancelled and superseded level reads', (tester) async {
    final levels = _PhoneLevels(tester)..pendingVolume = Completer<double>();
    await _mount(tester, platform: TargetPlatform.android, onScaleUpdate: (_) {});
    final right = await tester.startGesture(const Offset(680, 175));
    await right.moveBy(const Offset(0, -35));
    await right.cancel();
    levels.pendingVolume!.complete(0.3);
    await tester.pump();
    expect(levels.volume, isEmpty);
    levels.pendingVolume = Completer<double>();
    final old = await tester.startGesture(const Offset(680, 175));
    await old.moveBy(const Offset(0, -30));
    await old.up();
    final newer = await tester.startGesture(const Offset(150, 180));
    await newer.moveBy(const Offset(0, -15));
    await newer.up();
    levels.pendingVolume!.complete(0.4);
    await tester.pump(kDoubleTapTimeout);
    expect(levels.volume, isEmpty);
    expect(levels.brightness.single, inExclusiveRange(0.4, 0.45));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android tablet does not adopt phone swipe thresholds in a short window', (tester) async {
    final levels = _PhoneLevels(tester);
    tester.view.display.size = const Size(1280, 800);
    await _mount(tester, platform: TargetPlatform.android, onScaleUpdate: (_) {});
    final left = await tester.startGesture(const Offset(150, 180));
    await left.moveBy(const Offset(0, 15));
    await left.up();
    await tester.pump(kDoubleTapTimeout);
    expect(levels.brightness, isEmpty);
    expect(levels.volume, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('$platform touch blank area toggles without sending playback commands', (tester) async {
      final container = await _mount(tester, platform: platform);
      final player = container.read(videoPlayerProvider) as _Player;
      player.syncActive = true;
      for (final visible in [false, true, false, true]) {
        await tester.tapAt(const Offset(422, 99));
        // Two distinct single taps must clear the existing double-tap window.
        await tester.pump(kDoubleTapTimeout);
        expect(_opacity(tester), visible ? 1 : 0);
      }
      expect(player.toggles, 0);
      expect(player.seeks, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('controls hide at exactly ten seconds of inactivity', (tester) async {
    await _mount(tester);
    await tester.pump(const Duration(milliseconds: 9999));
    expect(_opacity(tester), 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(_opacity(tester), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('first Web-style pointer to touch transition reveals controls without pausing', (tester) async {
    final container = await _mount(tester, initialPointer: true);
    await tester.pump(const Duration(seconds: 10));
    expect(_opacity(tester), 0);
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(const Offset(422, 99));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_opacity(tester), 1);
      expect((container.read(videoPlayerProvider) as _Player).toggles, 0);
      await tester.pump(const Duration(seconds: 10));
      expect(_opacity(tester), 0);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('touch enter and exit do not act as mouse hover', (tester) async {
    await _mount(tester);
    final region = tester
        .widgetList<MouseRegion>(find.descendant(
          of: find.byType(DesktopControls),
          matching: find.byType(MouseRegion),
        ))
        .firstWhere((r) => r.onExit != null && r.onEnter != null);
    region.onExit!(const PointerExitEvent(kind: PointerDeviceKind.touch));
    await tester.pump();
    expect(_opacity(tester), 1);
    await tester.pump(const Duration(seconds: 10));
    region.onEnter!(const PointerEnterEvent(kind: PointerDeviceKind.touch));
    await tester.pump();
    expect(_opacity(tester), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pause button refreshes inactivity and paused controls still hide after ten seconds', (tester) async {
    final container = await _mount(tester);
    await tester.pump(const Duration(seconds: 9));
    await tester.tap(find.byIcon(IconsaxPlusBold.pause));
    await tester.pump(const Duration(milliseconds: 9999));
    expect(container.read(mediaPlaybackProvider).playing, isFalse);
    expect(_opacity(tester), 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(_opacity(tester), 0);
    await tester.tapAt(const Offset(422, 99));
    await tester.pump(kDoubleTapTimeout);
    await tester.tap(find.byIcon(IconsaxPlusBold.play));
    await tester.pump(const Duration(seconds: 9));
    expect(_opacity(tester), 1);
    expect(container.read(mediaPlaybackProvider).playing, isTrue);
    expect((container.read(videoPlayerProvider) as _Player).toggles, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('menu keeps controls visible and returning starts a full ten seconds', (tester) async {
    await _mount(tester);
    await tester.pump(const Duration(seconds: 9));
    await tester.tap(find.byIcon(IconsaxPlusLinear.more));
    await tester.pumpAndSettle();
    expect(find.byType(VideoOptions), findsOneWidget);
    await tester.pump(const Duration(seconds: 21));
    expect(_opacity(tester), 1);
    Navigator.of(tester.element(find.byType(VideoOptions))).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 9));
    expect(_opacity(tester), 1);
    await tester.pump(const Duration(seconds: 1));
    expect(_opacity(tester), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('mouse hover refreshes the full inactivity window', (tester) async {
    await _mount(tester, initialPointer: true);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 150));
    await tester.pump(const Duration(seconds: 9));
    await mouse.moveTo(const Offset(410, 150));
    await tester.pump(const Duration(seconds: 2));
    expect(_opacity(tester), 1);
    await tester.pump(const Duration(seconds: 8));
    expect(_opacity(tester), 0);
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('progress drag stays visible while held and resets inactivity on release', (tester) async {
    final container = await _mount(tester);
    final slider = tester.getRect(find.byType(JmsSlider).first);
    final drag = await tester.startGesture(slider.center);
    await drag.moveTo(slider.center + const Offset(40, 0));
    await tester.pump(const Duration(seconds: 12));
    expect(_opacity(tester), 1);
    await drag.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect((container.read(videoPlayerProvider) as _Player).seeks, hasLength(1));
    await tester.pump(const Duration(seconds: 9));
    expect(_opacity(tester), 1);
    await tester.pump(const Duration(seconds: 2));
    expect(_opacity(tester), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('progress drag resumes only after its seek finishes', (tester) async {
    final container = await _mount(tester);
    final player = container.read(videoPlayerProvider) as _Player;
    final seek = Completer<void>();
    player.pendingSeeks.add(seek);

    await _dragProgress(tester, 40);
    await tester.pump(const Duration(milliseconds: 300));
    expect(player.seeks, hasLength(1));
    expect(player.plays, 0);

    seek.complete();
    await tester.pump();
    expect(player.plays, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('progress seek does not wait for the pause report', (tester) async {
    final container = await _mount(tester);
    final player = container.read(videoPlayerProvider) as _Player;
    final report = Completer<void>();
    player.pauseReport = report;

    await _dragProgress(tester, 40);
    final seeksBeforeReport = player.seeks.length;
    report.complete();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(seeksBeforeReport, 1);
  });

  testWidgets('exiting during a progress seek discards pending playback and UI updates', (tester) async {
    final container = await _mount(tester);
    final player = container.read(videoPlayerProvider) as _Player;
    final seek = Completer<void>();
    player.pendingSeeks.add(seek);

    await _dragProgress(tester, 40);
    expect(player.seeks, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    seek.complete();
    await tester.pump(const Duration(milliseconds: 300));
    expect(player.plays, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second progress drag wins and keeps the original playing intent', (tester) async {
    final container = await _mount(tester);
    final player = container.read(videoPlayerProvider) as _Player;
    final first = Completer<void>();
    final second = Completer<void>();
    player.pendingSeeks.addAll([first, second]);

    await _dragProgress(tester, 40);
    await _dragProgress(tester, 80);
    expect(player.seeks, hasLength(1));

    first.complete();
    await tester.pump();
    expect(player.seeks, hasLength(2));
    expect(player.seeks.last, greaterThan(player.seeks.first));
    expect(player.plays, 0);

    second.complete();
    await tester.pump();
    expect(player.plays, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cancelling a progress drag resumes without performing the seek', (tester) async {
    final container = await _mount(tester);
    final player = container.read(videoPlayerProvider) as _Player;
    final drag = await _startProgressDrag(tester, 40);

    await drag.cancel();
    await tester.pump();
    expect(player.seeks, isEmpty);
    expect(player.plays, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('leaving a room during a progress seek never resumes solo playback', (tester) async {
    final container = await _mount(tester);
    final player = container.read(videoPlayerProvider) as _Player;
    final seek = Completer<void>();
    player.syncPlayCommands = _RoomCommands();
    player.pendingSeeks.add(seek);

    await _dragProgress(tester, 40);
    expect(player.seeks, hasLength(1));
    player.syncPlayCommands = null;
    seek.complete();
    await tester.pump();

    expect(player.plays, 0);
    expect(container.read(mediaPlaybackProvider).playing, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cancelled touch releases the held-pointer timer guard', (tester) async {
    await _mount(tester);
    final touch = await tester.startGesture(const Offset(422, 99));
    await tester.pump(const Duration(seconds: 12));
    expect(_opacity(tester), 1);
    await touch.cancel();
    await tester.pump(const Duration(seconds: 9));
    expect(_opacity(tester), 1);
    await tester.pump(const Duration(seconds: 1));
    expect(_opacity(tester), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('double tap keeps its playback action without toggling the overlay', (tester) async {
    final container = await _mount(tester);
    await tester.tapAt(const Offset(422, 99));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(const Offset(422, 99));
    await tester.pump(kDoubleTapTimeout);
    expect((container.read(videoPlayerProvider) as _Player).toggles, 1);
    expect(_opacity(tester), 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('mouse click and keyboard shortcut keep playback behavior', (tester) async {
    final container = await _mount(tester, initialPointer: true);
    await tester.tapAt(const Offset(422, 99), kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapTimeout);
    expect((container.read(videoPlayerProvider) as _Player).toggles, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect((container.read(videoPlayerProvider) as _Player).toggles, 2);
    expect(_opacity(tester), 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> verifyDesktopShade(WidgetTester tester, {required bool native, required Size viewport}) async {
    await _mount(tester, desktop: native, platform: TargetPlatform.windows, initialPointer: true, viewport: viewport);
    await tester.pump(const Duration(milliseconds: 500));
    final shade = find.byElementPredicate((element) {
      final widget = element.widget;
      if (widget is! DecoratedBox || widget.decoration is! BoxDecoration || element.size != viewport) return false;
      final gradient = (widget.decoration as BoxDecoration).gradient;
      return gradient is LinearGradient &&
          gradient.begin == Alignment.topCenter &&
          gradient.end == Alignment.bottomCenter;
    });
    final decoration = tester.widget<DecoratedBox>(shade).decoration as BoxDecoration;
    final gradient = decoration.gradient! as LinearGradient;
    final stops = gradient.stops!;
    for (final y in [.90, .95, .99, 1.0]) {
      final i = stops.indexWhere((stop) => stop >= y);
      final ratio = (y - stops[i - 1]) / (stops[i] - stops[i - 1]);
      final alpha = Color.lerp(gradient.colors[i - 1], gradient.colors[i], ratio)!.a;
      expect(alpha, greaterThan(.55), reason: 'y=$y');
    }
    final fade = find.ancestor(of: shade, matching: find.byType(AnimatedOpacity)).first;
    expect(tester.widget<AnimatedOpacity>(fade).opacity, 1);
    await tester.pump(const Duration(seconds: 10));
    expect(tester.widget<AnimatedOpacity>(fade).opacity, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  }

  testWidgets('desktop toolbar shade stays dark through the bottom of the window', (tester) async {
    await verifyDesktopShade(tester, native: true, viewport: const Size(1280, 720));
  });

  testWidgets('desktop browser toolbar shade stays dark through the bottom of the window', (tester) async {
    await verifyDesktopShade(tester, native: false, viewport: const Size(1920, 1080));
  });

  testWidgets('paused desktop center control follows overlay visibility', (tester) async {
    final container = await _mount(tester, desktop: true);
    container.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(playing: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 9750));
    expect(_opacity(tester), 0);
    expect(find.byIcon(IconsaxPlusBold.play).hitTestable(), findsNothing);
    // The scale animation is just starting: a hidden control must already
    // pass this touch through to the background instead of resuming playback.
    await tester.tapAt(const Offset(640, 360));
    await tester.pump(kDoubleTapTimeout);
    expect(_opacity(tester), 1);
    expect((container.read(videoPlayerProvider) as _Player).plays, 0);
    expect(container.read(mediaPlaybackProvider).playing, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('route opened at inactivity deadline keeps controls visible', (tester) async {
    await _mount(tester);
    await tester.pump(const Duration(milliseconds: 9999));
    final context = tester.element(find.byType(DesktopControls));
    final navigator = Navigator.of(context);
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Menu'))));
    await tester.pump(const Duration(milliseconds: 1));
    expect(_opacity(tester), 1);
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 9));
    expect(_opacity(tester), 1);
    await tester.pump(const Duration(seconds: 1));
    expect(_opacity(tester), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('leaving the route cancels inactivity without later callbacks', (tester) async {
    await _mount(tester);
    final context = tester.element(find.byType(DesktopControls));
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Left'))));
    await tester.pumpAndSettle();
    expect(find.byType(DesktopControls), findsNothing);
    await tester.pump(const Duration(seconds: 20));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
