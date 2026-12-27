import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/subtitle_settings_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/pip_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/video_player_controls.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/input_handler.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/subtitle_position_calculator.dart';
import 'package:jms/widgets/dual_subtitle_text.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';

class _NoHttp extends HttpOverrides {
  int requests = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    requests++;
    throw StateError('HTTP is forbidden in the mobile player layout test');
  }
}

class _IdlePlayer extends MediaControlsWrapper {
  _IdlePlayer(Ref ref) : super(ref: ref);

  GlobalKey? subtitleControlsKey;
  int playPauseTaps = 0;
  int seeks = 0;

  @override
  Future<void> playOrPause() async {
    playPauseTaps++;
  }

  @override
  Future<void> seek(Duration position) async {
    seeks++;
  }

  @override
  Widget? subtitleWidget(bool showOverlay, {GlobalKey? controlsKey}) {
    subtitleControlsKey = controlsKey;
    return null;
  }

  @override
  bool get hasPlayer => true;

  @override
  Future<void> dispose() async {}

  @override
  Future<void> stop({bool preserveSleepTimer = false}) async {}
}

class _IdleNotifier extends VideoPlayerNotifier {
  _IdleNotifier(super.ref) {
    state = _IdlePlayer(ref);
  }
}

class _Loads extends Fake implements PlaybackModelHelper {
  final ids = <String>[];

  @override
  Future<PlaybackModel?> loadNewVideo(ItemBaseModel newItem) async {
    ids.add(newItem.id);
    return null;
  }
}

Future<void> _pumpTouchControls(WidgetTester tester, {bool largeChinese = false, _Loads? loads}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final item = MovieModel.fromBaseDto(
    BaseItemDto(
      id: 'mobile-layout-fixture',
      name: largeChinese ? '這是一段在手機播放器中需要保留章節與播放按鈕的長片名' : 'Synthetic video',
    ),
    null,
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: preferences)),
      videoPlayerProvider.overrideWith((ref) => _IdleNotifier(ref)),
      if (loads != null) playbackModelHelper.overrideWithValue(loads),
      playBackModel.overrideWith((ref) => PlaybackModel(
            item: item,
            media: null,
            playbackInfo: null,
            mediaStreams: item.mediaStreams,
            chapters: largeChinese
                ? [
                    Chapter(name: '開場', imageUrl: '', startPosition: Duration.zero),
                    Chapter(name: '第二幕', imageUrl: '', startPosition: const Duration(minutes: 5)),
                  ]
                : null,
          )),
      mediaPlaybackProvider.overrideWith((ref) => MediaPlaybackModel(
            state: VideoPlayerState.fullScreen,
            playing: true,
            duration: const Duration(minutes: 24),
            position: const Duration(minutes: 2),
          )),
      pipStateProvider.overrideWith((ref) => Stream.value(false)),
    ],
    child: MaterialApp(
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: JmsLocalizations.localizationsDelegates,
      locale: largeChinese ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant') : const Locale('en'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(largeChinese ? 2 : 1)),
        child: child!,
      ),
      home: Builder(builder: (context) {
        final size = MediaQuery.sizeOf(context);
        return AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: size.width < 600 ? ViewSize.phone : ViewSize.tablet,
            layoutMode: LayoutMode.single,
            inputDevice: InputDevice.touch,
            controllerMode: false,
            platform: TargetPlatform.iOS,
            isDesktop: false,
            posterDefaults: const PosterDefaults(size: 280, ratio: 0.55),
            controller: const {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: MediaQuery.paddingOf(context).top,
          ),
          child: const Scaffold(body: DesktopControls()),
        );
      }),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void _expectControlsInViewport(WidgetTester tester, Size size) {
  expect(tester.takeException(), isNull);
  for (final icon in [IconsaxPlusLinear.more, IconsaxPlusBold.pause]) {
    final control = find.byIcon(icon);
    expect(control, findsOneWidget);
    final rect = tester.getRect(control);
    expect(rect.left, greaterThanOrEqualTo(0), reason: '$icon must remain inside the touch viewport');
    expect(rect.right, lessThanOrEqualTo(size.width), reason: '$icon must remain inside the touch viewport');
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(size.height));
    expect(control.hitTestable(), findsOneWidget);
  }
}

void main() {
  test('missing video metadata has no display label', () {
    expect(MediaStreamsModel(versionStreams: []).mediaInfoTag, isNull);
  });

  testWidgets('episode buttons stay usable while buffering and shortcuts resume after it', (tester) async {
    final loads = _Loads();
    await _pumpTouchControls(tester, loads: loads);
    final scope = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
    final current = scope.read(playBackModel)!.item;
    MovieModel movie(String id) => MovieModel.fromBaseDto(BaseItemDto(id: id, name: id), null);
    scope.read(playBackModel.notifier).state = PlaybackModel(
      item: current,
      queue: [movie('before'), current, movie('after')],
      media: null,
      playbackInfo: null,
    );
    await tester.pump();
    Finder button(IconData icon) => find.widgetWithIcon(IconButton, icon);
    final back = button(IconsaxPlusLinear.backward);
    final next = button(IconsaxPlusLinear.forward);
    final handler = find.ancestor(of: back, matching: find.byType(InputHandler<VideoHotKeys>));
    final shortcuts = tester.widget<InputHandler<VideoHotKeys>>(handler).keyMapResult!;
    for (final buffering in [false, true, false]) {
      loads.ids.clear();
      scope.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(buffering: buffering));
      await tester.pump();
      await tester.tap(back);
      await tester.tap(next);
      expect(shortcuts(VideoHotKeys.prevVideo), isTrue);
      expect(shortcuts(VideoHotKeys.nextVideo), isTrue);
      expect(loads.ids, buffering ? ['before', 'after'] : ['before', 'after', 'before', 'after']);
    }
    expect(shortcuts(VideoHotKeys.subtitleOffsetForward), isFalse);
    expect(shortcuts(VideoHotKeys.seekForwardInstant), isTrue);
    expect(shortcuts(VideoHotKeys.seekBackInstant), isTrue);
    expect((scope.read(videoPlayerProvider) as _IdlePlayer).seeks, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final cutoutOnLeft in [true, false]) {
    testWidgets('landscape transport stays centered with a side cutout (left: $cutoutOnLeft)', (tester) async {
      const viewport = Size(888, 410);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = viewport;
      final safe = FakeViewPadding(left: cutoutOnLeft ? 36 : 0, right: cutoutOnLeft ? 0 : 36, top: 34, bottom: 14);
      tester.view.viewPadding = safe;
      tester.view.padding = safe;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      await _pumpTouchControls(tester);
      _expectControlsInViewport(tester, viewport);
      final center = tester.getCenter(find.byIcon(IconsaxPlusBold.pause));
      expect(center.dx, closeTo(viewport.width / 2, 0.5));
      expect(center.dy, closeTo(viewport.height / 2, 0.5));
      final back = tester.getCenter(find.byIcon(IconsaxPlusLinear.arrow_down_1));
      final more = tester.getCenter(find.byIcon(IconsaxPlusLinear.more));
      expect(back.dx, closeTo(viewport.width - more.dx, 1));
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }

  testWidgets('landscape shades the toolbar but leaves embedded captions below it readable', (tester) async {
    const viewport = Size(891, 411);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    tester.view.padding = tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPadding);
    await _pumpTouchControls(tester);
    _expectControlsInViewport(tester, viewport);

    final scrim = find.byElementPredicate((element) {
      final widget = element.widget;
      if (widget is! DecoratedBox || widget.decoration is! BoxDecoration) return false;
      if (element.size != viewport) return false;
      final gradient = (widget.decoration as BoxDecoration).gradient;
      return gradient is LinearGradient &&
          gradient.begin == Alignment.topCenter &&
          gradient.end == Alignment.bottomCenter;
    });
    final decoration = tester.widget<DecoratedBox>(scrim).decoration as BoxDecoration;
    final gradient = decoration.gradient! as LinearGradient;
    final stops = gradient.stops!;
    double darknessAt(double y) {
      final offset = y / viewport.height;
      final i = stops.indexWhere((s) => s >= offset);
      final ratio = (offset - stops[i - 1]) / (stops[i] - stops[i - 1]);
      return Color.lerp(gradient.colors[i - 1], gradient.colors[i], ratio)!.a;
    }

    final subtitles = find.byIcon(IconsaxPlusLinear.subtitle);
    final toolbar = tester.getCenter(subtitles);
    expect(subtitles.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(subtitles).dy, lessThan(viewport.height - 24));
    expect(darknessAt(toolbar.dy), greaterThanOrEqualTo(.55));
    expect(darknessAt(viewport.height * .94), lessThan(.15));
    expect(darknessAt(viewport.height * .50), lessThan(.15));
    // The toolbar shade must not end in a bright horizontal strip above
    // the gesture area. Check the entire transition, not just its endpoints.
    for (var y = toolbar.dy; y + 1 <= viewport.height; y++) {
      expect((darknessAt(y) - darknessAt(y + 1)).abs(), lessThan(.025), reason: 'y=$y');
    }
    expect(darknessAt(viewport.height), inExclusiveRange(.06, .15));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('small portrait keeps enlarged text and track controls within the safe area', (tester) async {
    const viewport = Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    tester.view.padding = tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPadding);

    await _pumpTouchControls(tester, largeChinese: true);
    _expectControlsInViewport(tester, viewport);
    for (final icon in [IconsaxPlusLinear.audio_square, IconsaxPlusLinear.subtitle, Icons.speed_rounded]) {
      expect(find.byIcon(icon).hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(find.byIcon(icon)).dy, lessThan(viewport.height - 24));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (viewport, safe) in [
    (const Size(667, 260), const FakeViewPadding(left: 44, right: 44, bottom: 18)),
    (const Size(568, 220), const FakeViewPadding(top: 24, bottom: 34)),
    (const Size(360, 280), const FakeViewPadding(left: 48)),
    (const Size(320, 240), const FakeViewPadding(left: 32)),
  ]) {
    testWidgets('a short $viewport keeps pause tappable above the progress bar', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = viewport;
      tester.view.padding = tester.view.viewPadding = safe;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      await _pumpTouchControls(tester, largeChinese: viewport.width <= 360);
      final player =
          ProviderScope.containerOf(tester.element(find.byType(DesktopControls))).read(videoPlayerProvider)
              as _IdlePlayer;
      final play = tester.getRect(
        find.ancestor(of: find.byIcon(IconsaxPlusBold.pause), matching: find.byType(IconButton)),
      );
      final bottom = tester.getRect(find.byKey(player.subtitleControlsKey!));
      await tester.tap(find.byIcon(IconsaxPlusBold.pause), warnIfMissed: false);
      await tester.pump();
      expect(player.playPauseTaps, 1, reason: 'play $play, footer $bottom');
      expect(player.seeks, 0);
      expect(play.bottom, lessThanOrEqualTo(bottom.top));
      expect(find.byIcon(IconsaxPlusBold.pause).hitTestable(), findsOneWidget);
      final subtitle = find.byIcon(IconsaxPlusLinear.subtitle);
      await tester.ensureVisible(subtitle);
      await tester.pumpAndSettle();
      expect(subtitle.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('landscape keeps chapter and playback controls reachable with large Traditional Chinese text', (tester) async {
    const size = Size(740, 360);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _pumpTouchControls(tester, largeChinese: true);
    _expectControlsInViewport(tester, size);
    expect(find.byKey(const ValueKey('next-chapter')).hitTestable(), findsOneWidget);
    expect(find.textContaining('null'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  for (final largeText in [false, true]) {
    testWidgets('subtitles clear the visible player controls and return to the lower screen (large text $largeText)',
        (tester) async {
      const viewport = Size(740, 360);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = viewport;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await _pumpTouchControls(tester, largeChinese: largeText);
      final playerContext = tester.element(find.byType(DesktopControls));
      final player = ProviderScope.containerOf(playerContext).read(videoPlayerProvider) as _IdlePlayer;
      final controls = tester.getRect(find.byKey(player.subtitleControlsKey!));
      expect(controls.bottom, closeTo(viewport.height, 0.01));
      expect(controls.height, lessThan(viewport.height));
      const cue = '字幕';
      const settings = SubtitleSettingsModel();
      for (final dual in [false, true]) {
        for (final visible in [true, false]) {
          final inset = visible ? controls.height : 0.0;
          final offset = SubtitlePositionCalculator.calculateOffset(
            settings: settings, showOverlay: visible, screenHeight: viewport.height, menuHeight: controls.height,
          );
          final entry = OverlayEntry(
            builder: (_) => Positioned.fill(
              child: dual
                  ? DualSubtitleText(primaryText: cue, secondaryText: 'Second', settings: settings,
                      bottomOffset: offset, minimumBottomInset: inset)
                  : SubtitleText(subModel: settings, padding: EdgeInsets.zero, text: cue,
                      offset: offset, minimumBottomInset: inset),
            ),
          );
          Overlay.of(playerContext).insert(entry);
          await tester.pump();
          final bottom = tester.getRect(dual ? find.byKey(const Key('secondary-subtitle')) : find.text(cue).last).bottom;
          if (visible) {
            expect(bottom, lessThanOrEqualTo(controls.top + 0.01));
          } else {
            expect(bottom, greaterThan(controls.top));
          }
          entry.remove();
          entry.dispose();
          await tester.pump();
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }

  testWidgets('portrait keeps transport, languages and chapters below the picture', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _pumpTouchControls(tester, largeChinese: true);
    final pause = find.byIcon(IconsaxPlusBold.pause);
    final subtitles = find.byIcon(IconsaxPlusLinear.subtitle);
    final audio = find.byIcon(IconsaxPlusLinear.audio_square);
    for (final button in [
      pause,
      audio,
      subtitles,
      find.byIcon(Icons.format_list_bulleted_rounded),
      find.byIcon(Icons.speed_rounded),
    ]) {
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.getCenter(button).dy, greaterThan(852 * .5));
    }
    expect(tester.getCenter(pause).dx, closeTo(393 / 2, 1));
    expect(tester.getCenter(audio).dy, greaterThan(tester.getCenter(pause).dy));
    expect(tester.getCenter(audio).dy, closeTo(tester.getCenter(subtitles).dy, .1));
    await tester.tap(find.byIcon(Icons.speed_rounded));
    await tester.pumpAndSettle();
    expect(find.text('1.5×').hitTestable(), findsOneWidget);
    final speedPanel = tester.widget<SimpleDialog>(find.byType(SimpleDialog));
    expect(speedPanel.alignment, Alignment.bottomCenter);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsNothing);
    await tester.tap(find.byIcon(Icons.fullscreen_rounded));
    await tester.pumpAndSettle();
    expect(pause.hitTestable(), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('short landscape keeps chapter navigation and playback available without scrolling',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(568, 320);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _pumpTouchControls(tester, largeChinese: true);
    final context = tester.element(find.byType(DesktopControls));
    final player = ProviderScope.containerOf(context).read(videoPlayerProvider) as _IdlePlayer;
    final viewport = find.byKey(player.subtitleControlsKey!);
    final bar = tester.getRect(viewport);
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: viewport, matching: find.byType(Scrollable)).first,
    );
    expect(scroll.position.maxScrollExtent, 0);
    expect(bar.height, closeTo(scroll.position.viewportDimension, 0.01));
    expect(find.byIcon(IconsaxPlusBold.pause).hitTestable(), findsOneWidget);
    final next = find.byKey(const ValueKey('next-chapter'));
    expect(next.hitTestable(), findsOneWidget);
    expect(tester.getRect(viewport), bar);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  for (final size in [const Size(390, 844), const Size(844, 390), const Size(1280, 720)]) {
    testWidgets('touch player controls fit $size without controller mode', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final previousHttp = HttpOverrides.current;
      final noHttp = _NoHttp();
      HttpOverrides.global = noHttp;
      addTearDown(() => HttpOverrides.global = previousHttp);

      await _pumpTouchControls(tester);
      _expectControlsInViewport(tester, size);
      expect(noHttp.requests, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }

  testWidgets('visible touch controls remain reachable through portrait/landscape resizing', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previousHttp = HttpOverrides.current;
    final noHttp = _NoHttp();
    HttpOverrides.global = noHttp;
    addTearDown(() => HttpOverrides.global = previousHttp);

    await _pumpTouchControls(tester);
    for (final size in [const Size(390, 844), const Size(844, 390), const Size(390, 844)]) {
      tester.view.physicalSize = size;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      _expectControlsInViewport(tester, size);
    }
    expect(noHttp.requests, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
}
