import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/settings/home_settings_model.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/dashboard/home_banner_widget.dart';
import 'package:jms/screens/shared/media/banner_play_button.dart';
import 'package:jms/screens/shared/media/carousel_banner.dart';
import 'package:jms/screens/shared/media/components/media_play_button.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:square_progress_indicator/square_progress_indicator.dart';
import 'package:transparent_image/transparent_image.dart';

import 'helpers/interface_typography_environment_stub.dart'
    if (dart.library.js_interop) 'helpers/interface_typography_environment_web.dart';

const _title = '在海岸的盡頭等待最後一班穿越山谷的夜行列車';
const _animeTitle = '凶乱令嬢ニア・リストン〜病弱令嬢に転生した神殺しの武人の華麗なる無双録〜';
const _nextTitle = '在黎明前穿過落雪的群峰與沉睡的城市';
const _locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');

class _Artwork extends ImageData {
  _Artwork(String key, {bool missing = false})
    : imageProvider = missing ? const AssetImage('missing-logo.png') : MemoryImage(kTransparentImage),
      super(key: key);

  @override
  final ImageProvider imageProvider;
}

Future<void> _precacheLogo(WidgetTester tester, _Artwork logo) async {
  // Start decoding outside the test clock. On Web, awaiting an image that
  // was already queued by the first frame can block the next frame.
  await tester.pumpWidget(const SizedBox.shrink());
  final context = tester.element(find.byType(SizedBox));
  await tester.runAsync(() => precacheImage(logo.imageProvider, context));
}

Future<void> _mount(
  WidgetTester tester,
  Size size, {
  int count = 1,
  double scale = 1,
  bool rtl = false,
  bool denyPlayback = false,
  bool controller = false,
  bool reduceMotion = false,
  double sideBarWidth = 0,
  String title = _title,
  EpisodeModel? episode,
  ImagesData? images,
  double? primaryRatio,
  SharedPreferences? preferences,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final desktop = size.width > 600;
  final theme = JmsTheme.theme(
    JmsTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    locale: _locale,
  );
  final movies = List<ItemBaseModel>.generate(
    count,
    (i) => MovieModel.fromBaseDto(
      dto.BaseItemDto(
        id: '$i',
        name: switch (i) {
          0 => title,
          1 => _nextTitle,
          _ => '電影 $i',
        },
        productionYear: 2026,
        primaryImageAspectRatio: primaryRatio,
        userData: dto.UserItemDataDto(playedPercentage: i == 0 ? 38 : 0),
      ),
      null,
    ).copyWith(images: images),
  );
  if (episode != null) movies.first = episode;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (denyPlayback)
          userProvider.overrideWithBuild(
            (ref, _) => AccountModel(
              id: 'preview',
              name: 'Preview',
              avatar: '',
              lastUsed: DateTime.utc(2026),
              credentials: CredentialsModel(),
              policy: const dto.UserPolicy(
                authenticationProviderId: 'fixture',
                passwordResetProviderId: 'fixture',
                enableMediaPlayback: false,
              ),
            ),
          ),
        if (preferences != null)
          sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: preferences)),
      ],
      child: MaterialApp(
        locale: _locale,
        supportedLocales: const [_locale],
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        theme: theme,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: reduceMotion),
            child: Directionality(
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
              child: ThemesData(
                light: theme,
                dark: theme,
                child: AdaptiveLayout(
                  data: AdaptiveLayoutModel(
                    viewSize: controller
                        ? ViewSize.tablet
                        : desktop
                        ? ViewSize.desktop
                        : ViewSize.phone,
                    layoutMode: LayoutMode.single,
                    inputDevice: controller
                        ? InputDevice.dPad
                        : desktop
                        ? InputDevice.pointer
                        : InputDevice.touch,
                    controllerMode: controller,
                    platform: controller
                        ? TargetPlatform.linux
                        : desktop
                        ? TargetPlatform.windows
                        : TargetPlatform.android,
                    isDesktop: desktop,
                    posterDefaults: const PosterDefaults(size: 240, ratio: 0.55),
                    controller: const {},
                    sideBarWidth: sideBarWidth,
                    topBarHeight: 0,
                    statusBarHeight: 0,
                  ),
                  child: ControllerNavigation(
                    onBack: () {},
                    child: Scaffold(
                      body: HomeBannerWidget(posters: movies, onSelect: (_) {}),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _play => find.descendant(of: find.byType(BannerPlayButton), matching: find.byType(IconButton));

Finder _featureAction(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byElementPredicate(
        (e) => e.widget is FocusButton && e.findAncestorWidgetOfExactType<MediaPlayButton>() != null,
      ),
    )
    .hitTestable();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final restoreEnvironment = useBundledTypographyFonts();
  tearDownAll(restoreEnvironment);
  setUpAll(() async {
    if (kIsWeb) return;
    final loader = FontLoader('NotoSansTC');
    for (final weight in ['Regular', 'SemiBold', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/notosanstc/NotoSansTC-$weight.ttf'));
    }
    await loader.load();
  });

  testWidgets('the modern dashboard feature fills its width and exposes both actions without initial focus', (
    tester,
  ) async {
    await _mount(tester, const Size(1280, 800));
    final feature = tester.getRect(find.byType(PageView));
    final artwork = tester.getRect(find.byType(JmsImage));
    expect(artwork, feature);
    expect(feature.height, closeTo(800 * 0.665, 1));
    expect(find.textContaining('2026  ·  '), findsOneWidget);
    final title = find.text(_title);
    expect(tester.widget<Text>(title).style?.fontWeight, FontWeight.w800);
    expect(tester.getTopLeft(title).dx, closeTo(1280 * 0.051, 1));
    final context = tester.element(find.byType(HomeBannerWidget));
    expect(find.byTooltip(context.localized.showDetails).hitTestable(), findsOneWidget);
    expect(_featureAction(context.localized.resumeVideo), findsOneWidget);
    expect(tester.widgetList<FocusButton>(find.byType(FocusButton)).every((button) => !button.autoFocus), isTrue);
  });

  for (final (size, scale, name, missingLogo) in [
    (const Size(2560, 1392), 1.0, '星の降る街で君を待つ夜に', true),
    (const Size(1920, 1080), 1.0, _animeTitle, true),
    (const Size(1280, 720), 1.5, _title, false),
    (const Size(960, 540), 1.4, _title, true),
  ]) {
    testWidgets('desktop spotlight fits the whole title above metadata at $size, scale $scale', (tester) async {
      await _mount(
        tester,
        size,
        count: 2,
        scale: scale,
        title: name,
        images: missingLogo ? ImagesData(logo: _Artwork('logo', missing: true)) : null,
      );
      final heading = find.text(name);
      final paragraph = tester.renderObject<RenderParagraph>(heading);
      final bounds = tester.getRect(heading);
      final meta = tester.getRect(find.textContaining('2026  ·  ').first);
      final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: name.length));
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(boxes, isNotEmpty);
      expect(bounds.bottom, lessThan(meta.top));
      for (final glyphs in boxes) {
        expect(glyphs.bottom, lessThanOrEqualTo(bounds.height + 1));
        expect(glyphs.right, lessThanOrEqualTo(bounds.width + 1));
      }
      if (size.width == 2560) {
        expect(boxes.map((box) => box.top).toSet(), hasLength(1));
        expect(bounds.width, greaterThan(480));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('wide desktop shows more of the backdrop and keeps a decoded logo within its own bounds', (tester) async {
    const size = Size(2560, 1392);
    final logo = _Artwork('logo');
    await _precacheLogo(tester, logo);
    await _mount(tester, size, images: ImagesData(backDrop: [_Artwork('background')], logo: logo));
    await tester.pumpAndSettle();
    final banner = tester.getRect(find.byType(PageView));
    final art = tester.getRect(find.byType(JmsImage).first);
    expect(banner.height, inInclusiveRange(size.height * .45, size.height * .52));
    expect(art.right, banner.right);
    expect(art.width / art.height, lessThan(2.8));
    expect(art.width, greaterThanOrEqualTo(size.width * .7));
    expect(tester.getSize(find.byType(JmsImage).last), const Size(385, 118));
    expect(find.text(_title), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a portrait phone prefers the centered portrait artwork to a wide backdrop', (tester) async {
    final poster = _Artwork('poster');
    await _mount(
      tester,
      const Size(390, 844),
      images: ImagesData(primary: poster, backDrop: [_Artwork('backdrop')]),
      primaryRatio: 2 / 3,
    );
    final art = tester.widget<JmsImage>(find.byType(JmsImage));
    expect(art.image, same(poster));
    expect(art.alignment, Alignment.center);
    expect(tester.getRect(find.byType(JmsImage)), tester.getRect(find.byType(PageView)));
  });

  testWidgets('a phone without portrait art keeps the center and most of the landscape frame', (tester) async {
    final backdrop = _Artwork('backdrop');
    final logo = _Artwork('logo');
    await _precacheLogo(tester, logo);
    await _mount(
      tester,
      const Size(390, 844),
      title: 'Bad Day',
      images: ImagesData(backDrop: [backdrop], logo: logo),
    );
    await tester.pumpAndSettle();
    final art = tester.widget<JmsImage>(find.byType(JmsImage).first);
    final frame = tester.getRect(find.byType(JmsImage).first);
    expect(art.image, same(backdrop));
    expect(art.alignment, Alignment.center);
    expect(frame.center.dx, closeTo(195, 1));
    expect(frame.width, 390);
    expect(frame.height, lessThanOrEqualTo(frame.width));
    expect(find.text('Bad Day'), findsNothing);
    final logoBox = find.byType(JmsImage).last;
    expect(tester.getCenter(logoBox).dx, closeTo(195, 1));
    expect(tester.getSize(logoBox), const Size(228, 76));
    expect(tester.widget<JmsImage>(logoBox).fit, BoxFit.contain);
  });

  testWidgets('phone uses a centered episode still with unknown ratio and enlarged series text', (tester) async {
    final still = _Artwork('episode');
    final episode =
        EpisodeModel.fromBaseDto(
          const dto.BaseItemDto(
            id: 'episode-2',
            seriesName: _animeTitle,
            parentIndexNumber: 1,
            indexNumber: 2,
            locationType: dto.LocationType.filesystem,
            userData: dto.UserItemDataDto(playedPercentage: 38),
          ),
          null,
        ).copyWith(
          images: ImagesData(primary: still),
          parentImages: ImagesData(logo: _Artwork('logo', missing: true)),
        );
    await _mount(tester, const Size(390, 844), episode: episode, scale: 1.4, count: 2);
    final frame = tester.getRect(find.byType(JmsImage).first);
    expect(frame.height, lessThanOrEqualTo(frame.width));
    final heading = find.text(_animeTitle);
    expect(tester.renderObject<RenderParagraph>(heading).didExceedMaxLines, isFalse);
    final context = tester.element(find.byType(HomeBannerWidget));
    final play = _featureAction(episode.playButtonLabel(context.localized));
    expect(play, findsOneWidget);
    expect(tester.getBottomLeft(heading).dy, lessThan(tester.getTopLeft(play).dy));
  });

  for (final size in [const Size(390, 844), const Size(591, 1280), const Size(568, 280)]) {
    testWidgets('long phone title uses available space when the logo fails at $size', (tester) async {
      await _mount(
        tester,
        size,
        count: 2,
        title: _animeTitle,
        images: ImagesData(logo: _Artwork('logo', missing: true)),
      );
      final heading = find.text(_animeTitle);
      final paragraph = tester.renderObject<RenderParagraph>(heading);
      expect(paragraph.didExceedMaxLines, isFalse);
      final bounds = tester.getRect(heading);
      expect(bounds.width, greaterThan(size.width * .75));
      expect(bounds.center.dx, closeTo(size.width / 2, 1));
      final context = tester.element(find.byType(HomeBannerWidget));
      final play = _featureAction(context.localized.resumeVideo);
      expect(play, findsOneWidget);
      expect(find.byTooltip(context.localized.showDetails).hitTestable(), findsOneWidget);
      expect(bounds.bottom, lessThan(tester.getTopLeft(play).dy));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('handheld starts on resume and keeps the same action when paging with Steam Input', (tester) async {
    await _mount(tester, const Size(1280, 800), count: 3, controller: true, sideBarWidth: 68);
    final strings = tester.element(find.byType(HomeBannerWidget)).localized;
    bool focused(String text) => text == strings.showDetails
        ? Focus.of(tester.element(find.byIcon(Icons.info_outline_rounded).hitTestable())).hasPrimaryFocus
        : tester.state<FocusButtonState>(_featureAction(text)).focusNode.hasPrimaryFocus;
    expect(focused(strings.resumeVideo), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.byIcon(Icons.add_rounded).hitTestable())).hasPrimaryFocus,isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(focused(strings.showDetails), isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(PageView)).contains(tester.getCenter(find.text(_nextTitle))), isTrue);
    expect(focused(strings.showDetails), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(focused(strings.playLabel), isTrue);
    await tester.sendKeyEvent(kIsWeb ? LogicalKeyboardKey.pageUp : LogicalKeyboardKey.gameButtonLeft1);
    await tester.pumpAndSettle();
    expect(focused(strings.resumeVideo), isTrue);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    final pager = FocusManager.instance.primaryFocus!;
    expect(pager.context!.findAncestorWidgetOfExactType<IconButton>(), isNotNull);
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }
    expect(tester.getRect(find.byType(PageView)).contains(tester.getCenter(find.text('電影 2'))), isTrue);
    expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
  });

  testWidgets('handheld focuses details when playback is restricted, even with reduced motion', (tester) async {
    await _mount(tester, const Size(853, 533), controller: true, denyPlayback: true, count: 2, reduceMotion: true);
    expect(Focus.of(tester.element(find.byIcon(Icons.info_outline_rounded).hitTestable())).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(kIsWeb ? LogicalKeyboardKey.pageDown : LogicalKeyboardKey.gameButtonRight1);
    await tester.pumpAndSettle();
    expect(find.text(_nextTitle), findsOneWidget);
    expect(Focus.of(tester.element(find.byIcon(Icons.info_outline_rounded).hitTestable())).hasPrimaryFocus, isTrue);
  });

  testWidgets('a wide hero extends under the sidebar and keeps its caption in the content area', (tester) async {
    await _mount(tester, const Size(1366, 768), sideBarWidth: 210, count: 18);
    final viewport = tester.getRect(find.byType(PageView));
    expect(viewport.left, 0);
    expect(viewport.width, 1366);
    expect(tester.getRect(find.text(_title)).left, closeTo(210 + (1366 - 210) * .051, 1));
    final context = tester.element(find.byType(HomeBannerWidget));
    final strings = MaterialLocalizations.of(context);
    expect(find.bySemanticsLabel(strings.tabLabel(tabIndex: 1, tabCount: 18)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a restricted account sees the details action and pages without motion', (tester) async {
    await _mount(tester, const Size(390, 844), count: 2, denyPlayback: true, reduceMotion: true);
    expect(find.byType(MediaPlayButton), findsNothing);
    final context = tester.element(find.byType(HomeBannerWidget));
    expect(find.byTooltip(context.localized.showDetails).hitTestable(), findsOneWidget);
    final image = tester.widgetList<JmsImage>(find.byType(JmsImage)).first;
    expect(image.frameBuilder, isNotNull);
    await tester.tap(find.byTooltip(MaterialLocalizations.of(context).nextPageTooltip));
    await tester.pump();
    expect(find.bySemanticsLabel(MaterialLocalizations.of(context).tabLabel(tabIndex: 2, tabCount: 2)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale, rtl) in [(const Size(390, 844), 1.0, false), (const Size(320, 568), 2.0, true)]) {
    testWidgets('Chinese title and resume action stay separate at ${size.width}px, text scale $scale', (tester) async {
      await _mount(tester, size, scale: scale, rtl: rtl);
      final title = find.text(_title);
      expect(title, findsOneWidget);
      final context = tester.element(find.byType(HomeBannerWidget));
      final play = _featureAction(context.localized.resumeVideo);
      if (scale == 1) expect(find.textContaining('2026'), findsOneWidget);
      final text = tester.renderObject<RenderParagraph>(title);
      final boxes = text.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: _title.length));
      expect(text.didExceedMaxLines, isFalse);
      expect(boxes.map((box) => box.top).toSet().length, inInclusiveRange(2, 3));
      final card = tester.getRect(find.byType(HomeBannerWidget));
      final button = tester.getRect(play);
      expect(card.contains(button.center), isTrue);
      expect(button.height, greaterThanOrEqualTo(48));
      for (final box in boxes) {
        final line = box.toRect().shift(text.localToGlobal(Offset.zero));
        expect(card.intersect(line), line);
        expect(line.overlaps(button), isFalse);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final (size, rtl) in [
    (const Size(390, 844), false),
    (const Size(390, 844), true),
    (const Size(1280, 800), false),
  ]) {
    testWidgets('the feature pages by one complete film at ${size.width}px, rtl=$rtl', (tester) async {
      await _mount(tester, size, rtl: rtl);
      final context = tester.element(find.byType(HomeBannerWidget));
      final l10n = MaterialLocalizations.of(context);
      final next = find.byTooltip(l10n.nextPageTooltip);
      final previous = find.byTooltip(l10n.previousPageTooltip);
      expect(next, findsNothing);
      expect(previous, findsNothing);
      expect(_featureAction(context.localized.resumeVideo), findsOneWidget);

      await _mount(tester, size, count: 3, rtl: rtl);
      IconButton previousButton() => tester.widget(find.ancestor(of: previous, matching: find.byType(IconButton)));
      IconButton nextButton() => tester.widget(find.ancestor(of: next, matching: find.byType(IconButton)));
      void expectPage(int number) {
        expect(find.text('${l10n.formatDecimal(number)} / ${l10n.formatDecimal(3)}'), findsNothing);
        expect(find.bySemanticsLabel(l10n.tabLabel(tabIndex: number, tabCount: 3)), findsOneWidget);
      }

      expectPage(1);
      expect(previousButton().onPressed, isNull);
      final scroll = find.descendant(of: find.byType(HomeBannerWidget), matching: find.byType(Scrollable));
      final position = tester.state<ScrollableState>(scroll).position;
      expect(tester.getRect(scroll).contains(tester.getCenter(next)), isTrue);
      expect(find.descendant(of: next, matching: find.text(_nextTitle)), findsNothing);
      expect(_featureAction(context.localized.playLabel), findsNothing);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(position.viewportDimension, 1));
      expect(tester.getRect(scroll).contains(tester.getCenter(find.text(_nextTitle))), isTrue);
      expectPage(2);
      expect(_featureAction(context.localized.playLabel), findsOneWidget);

      await tester.tap(previous);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(0, 1));
      expectPage(1);
      final viewport = tester.getRect(scroll);
      await tester.dragFrom(viewport.center, Offset(viewport.width * (rtl ? 0.8 : -0.8), 0));
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(position.viewportDimension, 1));
      expectPage(2);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expectPage(3);
      expect(nextButton().onPressed, isNull);

      await _mount(tester, size, rtl: rtl);
      expect(next, findsNothing);
      expect(_featureAction(context.localized.resumeVideo), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the compact pager remains inside the artwork and below actions with large RTL text', (tester) async {
    await _mount(tester, const Size(320, 568), count: 3, rtl: true, scale: 2);
    final context = tester.element(find.byType(HomeBannerWidget));
    final strings = MaterialLocalizations.of(context);
    final next = find.byTooltip(strings.nextPageTooltip);
    final previous = find.byTooltip(strings.previousPageTooltip);
    final card = tester.getRect(find.byType(PageView));
    expect(tester.getRect(next).bottom, lessThanOrEqualTo(card.bottom));
    expect(
      tester.getRect(next).top,
      greaterThanOrEqualTo(tester.getRect(find.byTooltip(context.localized.showDetails)).bottom),
    );
    expect(tester.getRect(next).right, lessThan(tester.getRect(previous).left));
    expect(find.bySemanticsLabel(strings.tabLabel(tabIndex: 1, tabCount: 3)), findsOneWidget);
    expect(tester.getRect(next).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard traversal reaches the active resume button separately from film details', (tester) async {
    await _mount(tester, const Size(1280, 800), count: 3);
    final context = tester.element(find.byType(HomeBannerWidget));
    final action = tester.widget<FocusButton>(_featureAction(context.localized.resumeVideo));

    FocusButton? focusedButton() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType();
    for (var tab = 0; tab < 6 && focusedButton() != action; tab++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(focusedButton(), same(action));
    final playFocus = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNot(same(playFocus)));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(playFocus));
    final buttons = tester.semantics.simulatedAccessibilityTraversal().where(
      (node) => node.getSemanticsData().hasAction(SemanticsAction.tap),
    );
    expect(buttons.where((node) => node.label == _title), hasLength(1));
    expect(buttons.where((node) => node.label.contains(context.localized.resume(_title))), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing banner style reaches the visible carousel and slideshow without restarting', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await _mount(tester, const Size(390, 844), preferences: preferences);
    final container = ProviderScope.containerOf(tester.element(find.byType(HomeBannerWidget)), listen: false);
    final settings = container.read(homeSettingsProvider.notifier);
    final squareProgress = find.descendant(
      of: find.byType(BannerPlayButton),
      matching: find.byType(SquareProgressIndicator),
    );

    expect(squareProgress, findsNothing);
    settings.update((state) => state.copyWith(useClassicBannerStyle: true));
    await tester.pumpAndSettle();
    expect(tester.widget<CarouselBanner>(find.byType(CarouselBanner)).useClassicStyle, isTrue);
    expect(squareProgress, findsOneWidget);
    expect(_play.hitTestable(), findsOneWidget);

    settings.update((state) => state.copyWith(homeBanner: HomeBanner.banner));
    await tester.pumpAndSettle();
    expect(find.byType(CarouselBanner), findsNothing);
    expect(squareProgress, findsOneWidget);
    settings.update((state) => state.copyWith(useClassicBannerStyle: false));
    await tester.pumpAndSettle();
    expect(squareProgress, findsNothing);
    expect(_play.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
