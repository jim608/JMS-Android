import 'package:auto_route/auto_route.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/seerr/seerr_dashboard_model.dart';
import 'package:jms/providers/seerr_user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/seerr/widgets/download_status_label.dart';
import 'package:jms/screens/seerr/widgets/seerr_poster_card.dart';
import 'package:jms/screens/seerr/widgets/seerr_request_banner_card.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';

SeerrDashboardPosterModel _poster({String id = 'request-1', bool tv = false, bool pending = false, String? local}) =>
    SeerrDashboardPosterModel(
      id: id,
      tmdbId: 52,
      type: tv ? SeerrMediaType.tvshow : SeerrMediaType.movie,
      title: 'Sample',
      overview: '',
      releaseYear: '2026',
      images: ImagesData(),
      mediaStatus: SeerrMediaStatus.unknown,
      requestStatus: pending ? SeerrRequestStatus.pending : null,
      jellyfinItemId: local,
      requestedSeasons: tv ? const [2, 4] : null,
    );

Future<RootStackRouter> _mount(
  WidgetTester tester,
  Widget card, {
  SeerrPermission? permission,
  InputDevice device = InputDevice.touch,
  Locale locale = const Locale('en'),
}) async {
  final router = RootStackRouter.build(
    routes: [
      NamedRouteDef(
        name: 'Cards',
        path: '/',
        builder: (_, _) => Scaffold(
          body: Center(child: SizedBox(width: 350, height: 360, child: card)),
        ),
      ),
      for (final name in [DetailsRoute.name, SeerrDetailsRoute.name])
        NamedRouteDef(
          name: name,
          path: '/$name',
          builder: (_, _) => Scaffold(body: Text(name)),
        ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        seerrUserProvider.overrideWithValue(permission == null ? null : SeerrUserModel(permissions: permission.bit)),
      ],
      child: MaterialApp.router(
        locale: locale,
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router.config(
          navigatorObservers: () => [ControllerFocusObserver(enabled: () => device == InputDevice.dPad)],
        ),
        builder: (context, child) => AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: ViewSize.tablet,
            layoutMode: LayoutMode.single,
            platform: TargetPlatform.linux,
            inputDevice: device,
            controllerMode: device == InputDevice.dPad,
            isDesktop: device == InputDevice.pointer,
            controller: const {},
            posterDefaults: const PosterDefaults(size: 240, ratio: .55),
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  for (final banner in [false, true]) {
    Widget card(SeerrDashboardPosterModel item) =>
        banner ? SeerrRequestBannerCard(poster: item) : SeerrPosterCard(poster: item);

    group(banner ? 'request banner' : 'poster', () {
      testWidgets('touch menu respects an existing TV request and translated labels', (tester) async {
        final item = _poster(tv: true, pending: true, local: 'series-1');
        final router = await _mount(
          tester,
          card(item),
          permission: SeerrPermission.requestTv,
          locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        );
        expect(find.text('2026'), findsOneWidget);
        expect(find.byType(DownloadStatusLabel), banner ? findsOneWidget : findsNothing);
        await tester.longPress(find.byType(FocusButton));
        await tester.pumpAndSettle();
        expect(find.text('管理請求'), findsOneWidget);
        expect(find.text('請求'), banner ? findsOneWidget : findsNothing);
        await tester.tap(find.text('顯示詳細資訊'));
        await tester.pumpAndSettle();
        expect(router.current.name, DetailsRoute.name);
        expect(router.current.argsAs<DetailsRouteArgs>().id, 'series-1');
      });

      testWidgets('mouse menu keeps management but excludes movie requests for TV-only users', (tester) async {
        final item = _poster();
        final router = await _mount(
          tester,
          card(item),
          permission: SeerrPermission.requestTv,
          device: InputDevice.pointer,
        );
        final mouse = await tester.startGesture(
          tester.getCenter(find.byType(FocusButton)),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pump(const Duration(milliseconds: 200));
        await mouse.up();
        await tester.pumpAndSettle();
        expect(find.text('Request'), findsNothing);
        await tester.tap(find.text('Manage request'));
        await tester.pumpAndSettle();
        final details = router.current.argsAs<SeerrDetailsRouteArgs>();
        expect((details.mediaType, details.tmdbId), ('movie', 52));
        expect(details.poster, same(item));
      });

      testWidgets('no actions cannot open a blank menu or disable normal details', (tester) async {
        final router = await _mount(tester, card(_poster(id: '', tv: true)), permission: SeerrPermission.requestMovie);
        final button = tester.widget<FocusButton>(find.byType(FocusButton));
        expect(button.onLongPress, isNull);
        expect(button.onSecondaryTapDown, isNull);
        await tester.tap(find.byType(FocusButton));
        await tester.pumpAndSettle();
        expect(router.current.argsAs<SeerrDetailsRouteArgs>().mediaType, 'tvshow');
      });

      testWidgets('Jellyfin details take priority on tap', (tester) async {
        final router = await _mount(tester, card(_poster(local: 'film-1')));
        await tester.tap(find.byType(FocusButton));
        await tester.pumpAndSettle();
        expect(router.current.argsAs<DetailsRouteArgs>().id, 'film-1');
      });
    });
  }

  testWidgets('the poster forwards focus and exposes the pointer shortcut while permission loads', (tester) async {
    final changes = <bool>[];
    await _mount(
      tester,
      SeerrPosterCard(poster: _poster(), onFocusChanged: changes.add),
      device: InputDevice.pointer,
    );
    final focus = tester.state<FocusButtonState>(find.byType(FocusButton)).focusNode;
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(changes.last, isTrue);
    expect(find.widgetWithText(FilledButton, 'Request'), findsOneWidget);
  });

  testWidgets('held select opens only the sheet and focus returns to the original banner', (tester) async {
    final item = _poster(local: 'movie-2');
    final taps = <SeerrDashboardPosterModel>[];
    await _mount(
      tester,
      SeerrRequestBannerCard(poster: item, onTap: taps.add),
      permission: SeerrPermission.requestMovie,
      device: InputDevice.dPad,
    );
    final focus = tester.state<FocusButtonState>(find.byType(FocusButton)).focusNode;
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 550));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Request'), findsOneWidget);
    expect(taps, isEmpty);
    Navigator.pop(tester.element(find.text('Request')));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(taps, [item]);
  });
}
