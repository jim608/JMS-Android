import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/services/viewing_history.dart';
import 'package:jms/widgets/shared/viewing_recap.dart';

class _Picker extends FilePickerPlatform {
  int calls = 0;
  Uint8List? saved;
  String? name;
  String? type;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    calls++;
    saved = bytes;
    name = fileName;
    type = mimeType;
    return Uri.file(fileName);
  }
}

ViewingSummary _summary({int year = 2026, bool empty = false, bool unknown = false}) => ViewingSummary(
  year: year,
  movies: empty ? 0 : 2,
  episodes: empty ? 0 : 3,
  series: empty ? 0 : 1,
  completed: empty ? 0 : 4,
  activeDays: empty ? 0 : 2,
  months: List.filled(12, 0)..[1] = empty || unknown ? 0 : 8191,
  weekdays: List.filled(7, 0)..[6] = empty ? 0 : 5,
  hours: List.filled(24, 0)..[23] = empty ? 0 : 5,
  titles: empty || unknown ? {} : {'Last Train': 4531, 'The Coast': 3660},
  genres: empty || unknown ? {} : {'Drama': 8191},
  unknownDuration: unknown ? 5 : 0,
);

Widget _app(ViewingSummary data, {bool zh = false, bool Function()? current, double scale = 1}) => MaterialApp(
  localizationsDelegates: JmsLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: zh ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant') : const Locale('en'),
  home: Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: ViewingRecap(summary: data, isCurrent: current ?? () => true),
          ),
        ),
      ),
    ),
  ),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(320, 568), const Size(844, 390), const Size(1280, 720)]) {
    testWidgets('monthly values, last-play peaks and ranked titles are reachable at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(_summary(), scale: size.width == 320 ? 1.5 : 1));
      await tester.pumpAndSettle();
      expect(find.text('2026 in review'), findsOneWidget);
      expect(find.text('2 h 16 min'), findsOneWidget);
      expect(find.text('2 days with a play'), findsOneWidget);
      expect(find.text('Last Train'), findsNothing);
      expect(find.byType(Tooltip), findsNWidgets(12));
      await _tap(tester, find.byTooltip('February · 2 h 16 min'));
      expect(find.text('February · 2 h 16 min'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await _tap(tester, find.text('Show highlights'));
      expect(find.text('Peak month · February · 2 h 16 min'), findsOneWidget);
      expect(find.text('Peak day · Sunday'), findsOneWidget);
      expect(find.text('Peak hour · 23:00 – 00:00'), findsOneWidget);
      expect(find.text('Marked as played · 4'), findsOneWidget);
      expect(find.text('Last Train'), findsOneWidget);
      expect(find.text('Drama'), findsOneWidget);
      await _tap(tester, find.text('Hide highlights'));
      expect(find.text('Last Train'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Traditional Chinese labels and yearly transitions reset highlights', (tester) async {
    await tester.pumpWidget(_app(_summary(), zh: true));
    await tester.pumpAndSettle();
    expect(find.text('2026 年度回顧'), findsOneWidget);
    expect(find.text('預估觀看時間'), findsOneWidget);
    expect(find.text('2 小時 16 分'), findsOneWidget);
    await _tap(tester, find.text('展開年度回顧'));
    expect(find.textContaining('星期日'), findsOneWidget);
    expect(find.text('已標為看完 · 4 項'), findsOneWidget);
    expect(find.text('觀看時間最長的類型'), findsOneWidget);
    expect(find.text('Last Train'), findsOneWidget);
    await tester.pumpWidget(_app(_summary(year: 2025), zh: true));
    await tester.pumpAndSettle();
    expect(find.text('2025 年度回顧'), findsOneWidget);
    expect(find.text('Last Train'), findsNothing);
  });

  testWidgets('no fabricated peaks or exports for empty years', (tester) async {
    await tester.pumpWidget(_app(_summary(empty: true)));
    await tester.pumpAndSettle();
    expect(find.text('No viewing history for this year yet.'), findsOneWidget);
    expect(find.text('Save card'), findsNothing);
    expect(find.text('Show highlights'), findsNothing);
    await tester.pumpWidget(_app(_summary(unknown: true)));
    await tester.pumpAndSettle();
    expect(find.text('Time unknown'), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);
    await _tap(tester, find.text('Show highlights'));
    expect(find.textContaining('Peak month'), findsNothing);
    expect(find.text('Top genres'), findsNothing);
    expect(find.text('Most watched titles'), findsNothing);
  });

  testWidgets('PNG export isolates the visible summary and aborts on account changes', (tester) async {
    final original = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = original);
    bool current = true;
    await tester.pumpWidget(_app(_summary(), current: () => current));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Show highlights'));
    expect(picker.calls, 0);
    final boundary = find.descendant(of: find.byType(ViewingRecap), matching: find.byType(RepaintBoundary)).first;
    expect(find.descendant(of: boundary, matching: find.text('2026 in review')), findsOneWidget);
    expect(find.descendant(of: boundary, matching: find.text('Last Train')), findsNothing);
    expect(find.descendant(of: boundary, matching: find.text('Drama')), findsNothing);

    final button = tester.widget<TextButton>(
      find.ancestor(of: find.text('Save card'), matching: find.byWidgetPredicate((w) => w is TextButton)),
    );
    final export = button.onPressed! as Future<void> Function();
    await tester.runAsync(() async {
      final pending = export();
      current = false;
      await pending;
    });
    await tester.pumpAndSettle();
    expect(picker.calls, 0);
    current = true;
    await tester.runAsync(export);
    await tester.pumpAndSettle();
    expect(picker.calls, 1);
    expect(picker.type, 'image/png');
    expect(picker.name, 'JMS-2026.png');
    expect(picker.saved!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    final png = ByteData.sublistView(picker.saved!);
    expect(png.getUint32(16), closeTo(1080, 1));
    expect(png.getUint32(20), inInclusiveRange(1, 2160));
    expect(tester.takeException(), isNull);
  });
}
