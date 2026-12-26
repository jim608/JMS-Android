import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/about_settings_page.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/brand.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

const _source = 'https://github.com/jim608/JMS-Android';
const _origin = 'https://github.com/DonutWare/Fladder';

Future<void> _mount(
  WidgetTester tester,
  Future<bool> Function(Uri) launch, {
  bool tv = false,
  bool chinese = false,
}) async {
  final locale = chinese ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant') : const Locale('en');
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = tv ? const Size(960, 540) : const Size(320, 640);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        locale: locale,
        supportedLocales: [locale],
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        home: AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: tv ? ViewSize.television : ViewSize.phone,
            layoutMode: LayoutMode.single,
            inputDevice: tv ? InputDevice.dPad : InputDevice.touch,
            platform: TargetPlatform.android,
            isDesktop: false,
            posterDefaults: const PosterDefaults(size: 240, ratio: 0.55),
            controller: const {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: Scaffold(
            body: SingleChildScrollView(child: JmsProjectLinks(openExternalLink: launch)),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _projectAction(String label) => find
    .descendant(of: find.widgetWithText(SettingsListTile, label), matching: find.byType(InkWell))
    .hitTestable();

void main() {
  test('all locales show JMS login links and keep original authorship in the license entry', () async {
    for (final locale in AppLocalizations.supportedLocales) {
      final labels = await AppLocalizations.delegate.load(locale);
      expect(labels.pasteFladderAuthLink, contains('jms:///login?authLink='), reason: locale.toString());
      expect(labels.exitFladderTitle, contains(Brand.name), reason: locale.toString());
      expect(labels.jmsSourceAttribution, contains('DonutWare'), reason: locale.toString());
    }
  });

  testWidgets('the public project and issue tracker are separate from Fladder attribution', (tester) async {
    final opened = <Uri>[];
    await _mount(tester, (uri) async {
      opened.add(uri);
      return true;
    });
    expect(Brand.applicationId, 'com.jim608.jms');
    expect(opened, isEmpty);
    expect(find.textContaining('Fladder'), findsNothing);
    await tester.tap(_projectAction('Report a JMS issue'));
    await tester.tap(_projectAction('JMS source code'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('$_source/issues'), Uri.parse(_source)]);
    final labels = tester.element(find.byType(JmsProjectLinks)).localized;
    await tester.tap(find.text(labels.aboutLicenses));
    await tester.pumpAndSettle();
    final credit = find.textContaining('DonutWare');
    expect(credit, findsOneWidget);
    expect(find.textContaining('GPLv3'), findsOneWidget);
    await tester.ensureVisible(credit);
    await tester.tap(credit);
    await tester.pumpAndSettle();
    expect(opened.last, Uri.parse(_origin));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV can scan the JMS issue tracker and dismiss with the remote without a browser', (tester) async {
    var launches = 0;
    await _mount(
      tester,
      (_) async {
        launches++;
        return true;
      },
      tv: true,
      chinese: true,
    );
    await tester.tap(_projectAction('回報 JMS 問題'));
    await tester.pumpAndSettle();
    expect(launches, 0);
    expect(find.byType(PrettyQrView), findsOneWidget);
    expect(find.text('$_source/issues'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing browser leaves a scannable, selectable project URL on a small screen', (tester) async {
    await _mount(tester, (_) async => false);
    await tester.tap(_projectAction('JMS source code'));
    await tester.pumpAndSettle();
    expect(find.byType(PrettyQrView), findsOneWidget);
    expect(find.text(_source), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
