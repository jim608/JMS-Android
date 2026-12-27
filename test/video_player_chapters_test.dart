import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/screens/video_player/components/video_player_chapters.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';

void main() {
  for (final (size, seconds) in const [(Size(780, 360), 55), (Size(568, 260), 55), (Size(640, 300), 50)]) {
    testWidgets('chapter previews stay in the panel while scrolling at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final screen = GlobalKey();
      final chapters = List.generate(
        20,
        (i) => Chapter(
          name: 'Chapter $i',
          imageUrl: '',
          startPosition: Duration(seconds: i * 10),
        ),
      );
      final selected = <Chapter>[];
      await tester.pumpWidget(
        ProviderScope(
          child: RepaintBoundary(
            key: screen,
            child: MaterialApp(
              localizationsDelegates: JmsLocalizations.localizationsDelegates,
              locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (_, child) => AdaptiveLayout(
                data: const AdaptiveLayoutModel(
                  viewSize: ViewSize.phone,
                  layoutMode: LayoutMode.single,
                  inputDevice: InputDevice.touch,
                  platform: TargetPlatform.android,
                  isDesktop: false,
                  posterDefaults: PosterDefaults(size: 280, ratio: 0.55),
                  controller: {},
                  sideBarWidth: 0,
                  topBarHeight: 0,
                  statusBarHeight: 0,
                ),
                child: child!,
              ),
              home: const Scaffold(backgroundColor: Colors.red),
            ),
          ),
        ),
      );
      showPlayerChapterDialogue(
        tester.element(find.byType(Scaffold)),
        chapters: chapters,
        currentPosition: Duration(seconds: seconds),
        onChapterTapped: selected.add,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final rail = find.byType(ListView);
      expect(tester.getRect(rail).contains(tester.getCenter(find.text('Chapter 5'))), isTrue);
      expect(find.text('Chapter 19'), findsNothing);
      final highlighted = find.ancestor(of: find.text('Chapter 5'), matching: find.byType(Card)).first;
      expect(tester.widget<Card>(highlighted).color, Theme.of(tester.element(highlighted)).colorScheme.onPrimary);
      await tester.drag(rail, const Offset(-130, 0));
      await tester.pumpAndSettle();
      final rect = tester.getRect(rail);
      final y = tester.getCenter(rail).dy.round();
      // Partially visible cards must never paint over the dimmed red backdrop.
      final colors = await tester.runAsync(() async {
        final boundary = screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          return [
            for (final x in [rect.left.floor() - 10, rect.right.ceil() + 10]) bytes.getUint8(4 * (image.width * y + x)),
          ];
        } finally {
          image.dispose();
        }
      });
      expect(colors, everyElement(greaterThan(40)));
      await tester.tap(find.byTooltip('Scroll to current'));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.text('Chapter 5')));
      await tester.pumpAndSettle();
      expect(selected, [chapters[5]]);
      expect(rail, findsNothing);
    });
  }
}
