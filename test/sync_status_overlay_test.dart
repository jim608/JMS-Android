import 'package:fladder/localization_delegates.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/models/syncing/sync_settings_model.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/screens/syncing/widgets/sync_status_overlay.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/interface_typography_environment_stub.dart'
    if (dart.library.js_interop) 'helpers/interface_typography_environment_web.dart';

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads(SyncedItem item) : super(SyncSettingsModel(items: [item]));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final restoreFonts = useBundledTypographyFonts();
  tearDownAll(restoreFonts);
  setUpAll(() async {
    if (kIsWeb) return;
    for (final (name, asset) in [
      ('OpenSans', 'opensans/OpenSans.ttf'),
      ('NotoSansTC', 'notosanstc/NotoSansTC-Regular.ttf'),
    ]) {
      final loader = FontLoader(name)..addFont(rootBundle.load('assets/fonts/$asset'));
      await loader.load();
    }
  });

  for (final locale in [const Locale('en'), const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')]) {
    testWidgets('The offline deletion message fits a narrow phone at large text sizes in $locale', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final item = SyncedItem(id: 'episode', userId: 'viewer');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [syncProvider.overrideWith((ref) => _Downloads(item.copyWith(markedForDelete: true)))],
          child: MaterialApp(
            locale: locale,
            supportedLocales: [locale],
            localizationsDelegates: FladderLocalizations.localizationsDelegates,
            theme: FladderTheme.theme(
              FladderTheme.defaultScheme(Brightness.dark),
              DynamicSchemeVariant.tonalSpot,
              locale: locale,
            ),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(12),
                child: SyncStatusOverlay(syncedItem: item, child: const SizedBox.expand()),
              ),
            ),
          ),
        ),
      );

      final overlay = find.byType(SyncStatusOverlay);
      final message = find.text(tester.element(overlay).localized.syncOverlayDeleting);
      expect(tester.takeException(), isNull);
      expect(tester.renderObject<RenderParagraph>(message).didExceedMaxLines, isFalse);
      final bounds = tester.getRect(overlay);
      for (final element in [find.byType(CircularProgressIndicator), message, find.byType(Icon)]) {
        final rect = tester.getRect(element);
        expect(bounds.intersect(rect), rect);
      }
    });
  }
}
