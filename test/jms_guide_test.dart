import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/localization_delegates.dart';
import 'package:fladder/widgets/shared/jms_guide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final device in GuideInput.values) {
    testWidgets('JMS guide opens, explains ${device.name} and dismisses without leaving the app', (tester) async {
      final compact = device == GuideInput.touch;
      final zh = compact || device == GuideInput.television;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = compact ? const Size(320, 620) : const Size(1024, 620);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          locale: zh ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant') : const Locale('en'),
          localizationsDelegates: FladderLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              MediaQuery.withClampedTextScaling(minScaleFactor: compact ? 1.5 : 1, child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => JmsGuide(input: device),
                ),
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      expect(find.text(zh ? '使用教學' : 'How to use JMS'), findsOneWidget);
      expect(
        find.textContaining(switch (device) {
          GuideInput.handheld => 'L1',
          GuideInput.touch => '滑動',
          GuideInput.mouse => 'Tab',
          GuideInput.television => '遙控器',
        }),
        findsOneWidget,
      );
      final target = find.text(zh ? '重看影集' : 'Rewatch a series');
      await tester.scrollUntilVisible(target, 180, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(find.textContaining(zh ? '第 2 集' : 'episode 2'), findsOneWidget);
      final requests = find.text(zh ? '用 Seerr 點片' : 'Request titles with Seerr');
      await tester.scrollUntilVisible(requests, 180, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(requests);
      await tester.pumpAndSettle();
      expect(find.textContaining(zh ? '自動連線' : 'your linked Seerr account'), findsOneWidget);
      expect(find.textContaining(zh ? '核對伺服器' : 'check the server details'), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byType(JmsGuide), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
