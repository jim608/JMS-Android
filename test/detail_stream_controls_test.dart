import 'dart:ui' show PointerDeviceKind;

import 'package:fladder/localization_delegates.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/screens/details_screens/components/media_stream_information.dart';
import 'package:fladder/screens/details_screens/components/overview_header.dart';
import 'package:fladder/screens/shared/media/components/media_play_button.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/focus_provider.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/widgets/shared/controller_navigation.dart';
import 'package:fladder/widgets/shared/enum_selection.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Deck starts on play and returns to the chosen track selector after A or B', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final navigator = GlobalKey<NavigatorState>();
    var plays = 0;
    var streams = MediaStreamsModel(
      defaultAudioStreamIndex: 2,
      defaultSubStreamIndex: 23,
      versionStreams: [
        for (var i = 0; i < 2; i++)
          VersionStreamModel(
            name: 'Version $i',
            index: i,
            defaultAudioStreamIndex: 2,
            defaultSubStreamIndex: 23,
            videoStreams: [],
            audioStreams: [AudioStreamModel.no(index: 2, displayTitle: 'Stereo')],
            subStreams: [
              for (var j = 3; j <= 24; j++) SubStreamModel.no(index: j, displayTitle: 'Subtitle $j', language: 'zh-TW'),
            ],
          ),
      ],
    );
    Future<void> setInput(InputDevice input) => tester.pumpWidget(
      ProviderScope(
        overrides: [classicInterfaceProvider.overrideWithValue(false)],
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [ControllerFocusObserver(enabled: () => true)],
          theme: ThemeData.dark(),
          localizationsDelegates: FladderLocalizations.localizationsDelegates,
          builder: (context, child) => AdaptiveLayout(
            data: AdaptiveLayoutModel(
              viewSize: ViewSize.tablet,
              layoutMode: LayoutMode.single,
              inputDevice: input,
              controllerMode: input == InputDevice.dPad,
              platform: TargetPlatform.linux,
              isDesktop: true,
              posterDefaults: const PosterDefaults(size: 240, ratio: .55),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: ControllerNavigation(onBack: () => navigator.currentState!.maybePop(), child: child!),
          ),
          home: Scaffold(
            body: ListView(
              children: [
                StatefulBuilder(
                  builder: (context, setState) => OverviewHeader(
                    name: 'Dawn',
                    cinematic: true,
                    mainButton: MediaPlayButton(item: null, cinematic: true, onPressed: (_) => plays++),
                    centerButtons: IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
                    mediaStreamHelper: MediaStreamHelper(
                      mediaStream: streams,
                      onItemChanged: (value) => setState(() => streams = value),
                    ),
                  ),
                ),
                const SizedBox(height: 1000),
              ],
            ),
          ),
        ),
      ),
    );
    await setInput(InputDevice.dPad);
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key, platform: 'android');
      await tester.pumpAndSettle();
    }

    final play = find.descendant(of: find.byType(MediaPlayButton), matching: find.byType(FocusButton));
    final playNode = tester.state<FocusButtonState>(play).focusNode;
    expect(playNode.hasPrimaryFocus, isTrue);
    final scheme = Theme.of(tester.element(play)).colorScheme;
    final highlight = tester.widget<FocusButton>(play).focusBorderColor;
    expect(highlight, scheme.onPrimary);
    expect(highlight, isNot(scheme.primary));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.gameButtonA, platform: 'android');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.gameButtonA, platform: 'android');
    await tester.pumpAndSettle();
    expect(plays, 1);
    final selectors = find.descendant(of: find.byType(EnumBox), matching: find.byType(FocusButton));
    final nodes = tester.stateList<FocusButtonState>(selectors).map((state) => state.focusNode).toList();
    expect(nodes, hasLength(3));
    await press(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 3; i++) {
      if (i > 0) await press(LogicalKeyboardKey.arrowRight);
      expect(FocusManager.instance.primaryFocus, same(nodes[i]), reason: 'Selector $i');
      await press(LogicalKeyboardKey.gameButtonA);
      expect(find.byType(BottomSheet), findsOneWidget);
      if (i == 2) expect(find.text('Subtitle 23').hitTestable(), findsOneWidget);
      await press(LogicalKeyboardKey.gameButtonB);
      expect(find.byType(BottomSheet), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(nodes[i]));
      expect(play.hitTestable(), findsOneWidget, reason: 'Returning from the menu keeps playback visible');
    }
    await press(LogicalKeyboardKey.gameButtonA);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.gameButtonA);
    expect(streams.defaultSubStreamIndex, 24);
    expect(find.text('Subtitle 24'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, same(nodes.last));
    expect(plays, 1);
    await setInput(InputDevice.pointer);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(EnumBox).last, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('Subtitle 24').last.hitTestable(), findsOneWidget);
    await tester.tap(find.text('Subtitle 23').last, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(streams.defaultSubStreamIndex, 23);
  });

  for (final (classic, cinematic) in [(false, false), (true, false), (false, true)]) {
    testWidgets('detail stream choices stay usable on 320px, classic=$classic cinematic=$cinematic', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 850);
      addTearDown(tester.view.reset);
      var streams = MediaStreamsModel(
        defaultAudioStreamIndex: 2,
        versionStreams: [
          VersionStreamModel(
            name: '院線版',
            index: 0,
            defaultAudioStreamIndex: 2,
            defaultSubStreamIndex: -1,
            videoStreams: [],
            audioStreams: [AudioStreamModel.no(index: 2, displayTitle: '華語環繞聲')],
            subStreams: [SubStreamModel.no(index: 7, displayTitle: '繁體中文')],
          ),
          VersionStreamModel(
            name: '默片修復版',
            index: 1,
            defaultAudioStreamIndex: null,
            defaultSubStreamIndex: null,
            videoStreams: [],
            audioStreams: [],
            subStreams: [],
          ),
        ],
      );
      const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [classicInterfaceProvider.overrideWithValue(classic)],
          child: MaterialApp(
            theme: cinematic ? ThemeData.dark() : null,
            locale: locale,
            supportedLocales: const [locale],
            localizationsDelegates: FladderLocalizations.localizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
              child: AdaptiveLayout(
                data: const AdaptiveLayoutModel(
                  viewSize: ViewSize.phone,
                  layoutMode: LayoutMode.single,
                  inputDevice: InputDevice.touch,
                  platform: TargetPlatform.android,
                  isDesktop: false,
                  posterDefaults: PosterDefaults(size: 240, ratio: .55),
                  controller: {},
                  sideBarWidth: 0,
                  topBarHeight: 0,
                  statusBarHeight: 0,
                ),
                child: child!,
              ),
            ),
            home: Scaffold(
              body: ListView(
                children: [
                  StatefulBuilder(
                    builder: (context, setState) => OverviewHeader(
                      name: '曙光',
                      cinematic: cinematic,
                      minHeight: 0,
                      mediaStreamHelper: MediaStreamHelper(
                        mediaStream: streams,
                        onItemChanged: (value) => setState(() => streams = value),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final options = find.byWidgetPredicate((widget) => widget is EnumBox);
      final labels = tester.element(find.byType(OverviewHeader)).localized;
      expect(options, findsNWidgets(3));
      if (cinematic) {
        expect(
          find.byWidgetPredicate((widget) => widget is Tooltip && widget.message == labels.subtitles),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel(RegExp(labels.subtitles)), findsOneWidget);
      } else {
        expect(find.text(labels.subtitles), classic ? findsNothing : findsOneWidget);
      }
      final rects = [for (final option in options.evaluate()) tester.getRect(find.byWidget(option.widget))];
      expect(rects.last.top, greaterThan(rects.first.top));
      for (final rect in rects) {
        expect(rect.height, greaterThanOrEqualTo(48));
        expect(rect.width, greaterThanOrEqualTo(48));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(320));
      }
      if (!classic) expect(find.text(labels.off), findsOneWidget);
      await tester.tap(options.last);
      await tester.pumpAndSettle();
      if (cinematic) expect(find.text(labels.subtitles), findsOneWidget);
      await tester.tap(find.text('繁體中文').last);
      await tester.pumpAndSettle();
      expect(streams.defaultSubStreamIndex, 7);
      expect(streams.defaultAudioStreamIndex, 2);
      expect(find.text('繁體中文'), findsOneWidget);
      await tester.tap(options.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('默片修復版').last);
      await tester.pumpAndSettle();
      expect(streams.versionStreamIndex, 1);
      expect(options, findsNWidgets(classic ? 3 : 1));
      if (!classic) expect(find.text('默片修復版'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
