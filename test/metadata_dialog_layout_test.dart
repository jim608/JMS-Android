import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/screens/metadata/identifty_screen.dart';
import 'package:jms/screens/metadata/info_screen.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';

const _movie = BaseItemDto(
  id: 'film',
  name: 'A very long movie title for small screens and large typefaces',
  productionYear: 2026,
  container: 'mp4',
);
final _item = MovieModel.fromBaseDto(_movie, null);

class _Api extends JellyApi {
  _Api(this.service);
  final _Service service;
  @override
  JellyService build() => service;
}

class _Service extends Fake implements JellyService {
  final pending = Completer<void>();
  final search = Completer<void>();
  int keysRequested = 0;

  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) async {
    await pending.future;
    return Response(http.Response('', 200), _item);
  }

  @override
  Future<Response<BaseItemDto>> usersUserIdItemsItemIdGetBaseItem({String? itemId}) async {
    await pending.future;
    return Response(http.Response('', 200), _movie);
  }

  @override
  Future<Response<List<ExternalIdInfo>>> itemsItemIdExternalIdInfosGet({required String? itemId}) async {
    keysRequested++;
    return Response(http.Response('', 200), const [ExternalIdInfo(key: 'Example')]);
  }

  @override
  Future<Response<List<RemoteSearchResult>>> itemsRemoteSearchMoviePost({
    required MovieInfoRemoteSearchQuery? body,
  }) async {
    await search.future;
    return Response(http.Response('', 200), const [
      RemoteSearchResult(name: 'The selected title', productionYear: 2026),
    ]);
  }
}

Future<_Service> _show(WidgetTester tester, String page, {Size size = const Size(800, 600), double scale = 1}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final service = _Service();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [jellyApiProvider.overrideWith(() => _Api(service))],
      child: MaterialApp(
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: AdaptiveLayout(
            data: const AdaptiveLayoutModel(
              viewSize: ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.touch,
              platform: TargetPlatform.android,
              isDesktop: false,
              posterDefaults: PosterDefaults(size: 180, ratio: .55),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: page == 'identify' ? IdentifyScreen(item: _item) : ItemInfoScreen(item: _item),
        ),
      ),
    ),
  );
  await tester.pump();
  return service;
}

void main() {
  testWidgets('web keeps initial focus on the fixed cancel action when the title scrolls away', (tester) async {
    final service = await _show(tester, 'identify', size: const Size(640, 360));
    service.pending.complete();
    await tester.pumpAndSettle();
    final cancel = find.widgetWithText(ElevatedButton, 'Cancel');
    expect(tester.widget<ElevatedButton>(cancel).autofocus, kIsWeb);
    if (kIsWeb) {
      final label = find.descendant(of: cancel, matching: find.text('Cancel'));
      expect(Focus.of(tester.element(label)).hasFocus, isTrue);
      await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -530));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 568);
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(label)).hasFocus, isTrue);
    }
    expect(tester.takeException(), isNull);
  });

  for (final page in ['identify', 'info']) {
    testWidgets('closing $page before the response drops all further work', (tester) async {
      final service = await _show(tester, page);
      await tester.pumpWidget(const SizedBox.shrink());
      service.pending.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      expect(service.keysRequested, 0);
    });
    for (final size in [const Size(320, 568), const Size(640, 360), const Size(568, 260)]) {
      testWidgets('$page stays accessible at $size with a large title and 2x text', (tester) async {
        final service = await _show(tester, page, size: size, scale: 2);
        service.pending.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(page == 'identify' ? 'Cancel' : 'Close').hitTestable(), findsOneWidget);
        if (page == 'identify') {
          expect(find.byType(EditableText), findsAtLeastNWidgets(1));
          final edit = find.byType(EditableText).first;
          await tester.ensureVisible(edit);
          await tester.pumpAndSettle();
          expect(edit.hitTestable(), findsOneWidget);
        } else {
          expect(find.text('Container'), findsOneWidget);
          await tester.ensureVisible(find.text('Container'));
          await tester.pumpAndSettle();
          expect(find.text('Container').hitTestable(), findsOneWidget);
        }
      });
    }
  }
  for (final scale in [1.0, 2.0]) {
    testWidgets('opening a landscape keyboard at ${scale}x keeps the last identifier focused and reachable', (
      tester,
    ) async {
      final service = await _show(tester, 'identify', size: const Size(640, 360), scale: scale);
      service.pending.complete();
      await tester.pumpAndSettle();
      final field = find.byType(EditableText).last;
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, '123');
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      expect(tester.widget<EditableText>(field).controller.text, '123');
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      expect(field.hitTestable(), findsOneWidget);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      expect(tester.widget<EditableText>(field).controller.text, '123');
    });
  }

  for (final size in [const Size(320, 568), const Size(568, 260)]) {
    testWidgets('a result without artwork keeps its title and actions at $size', (tester) async {
      final service = await _show(tester, 'identify', size: size, scale: 2);
      service.pending.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Search'));
      service.search.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('The selected title (2026)'), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
      await tester.ensureVisible(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.byType(Switch).hitTestable(), findsOneWidget);
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
    });
  }

  testWidgets('dismissing an in-flight identification search never reopens or updates the page', (tester) async {
    final service = await _show(tester, 'identify');
    service.pending.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Search'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    service.search.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
