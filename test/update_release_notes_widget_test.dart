import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/screens/settings/widgets/settings_update_information.dart';
import 'package:jms/util/update_checker.dart';
import 'package:jms/util/update_controller.dart';

import 'jms_update_flow_test.dart' show FlowBridge, FlowChecker, flowRelease;

const _latest = UpdateNote(
  version: '0.11.1-jms.6',
  versionCode: 2006,
  body: '''# JMS 0.11.1-jms.6

## 繁體中文 / Traditional Chinese

### 修正

- 修正旋轉。

## English

### Fixed

- Fixed rotation.''',
);
const _previous = UpdateNote(version: '0.11.1-jms.5', versionCode: 2005, body: 'Legacy notes');
const _oldest = UpdateNote(version: '0.11.1-jms.4', versionCode: 2004, body: 'Older changes');

ReleaseInfo _release({List<UpdateNote> notes = const [_latest, _previous], bool more = true, String? body}) {
  final release = flowRelease();
  return ReleaseInfo(
    release.manifest,
    body ?? _latest.body,
    release.published,
    release.apkUrl,
    release.repository,
    notes: notes,
    hasOlderNotes: more,
  );
}

class _NotesController extends UpdateController {
  _NotesController(ReleaseInfo release)
    : super(checker: FlowChecker(const UpdateCheckResult(UpdateStatus.idle)), bridge: FlowBridge()) {
    status = UpdateStatus.available;
    latestRelease = release;
  }

  final requests = <Completer<List<UpdateNote>>>[];

  @override
  Future<List<UpdateNote>> loadUpdateNotes(ReleaseInfo release) {
    if (!release.hasOlderNotes) return Future.value(release.notes);
    final request = Completer<List<UpdateNote>>();
    requests.add(request);
    return request.future;
  }

  void replace(ReleaseInfo release) {
    latestRelease = release;
    notifyListeners();
  }
}

final _tile = find.byKey(const ValueKey('update-release-notes'));

Future<_NotesController> _mount(
  WidgetTester tester,
  ReleaseInfo release, {
  Locale? locale = const Locale('en'),
}) async {
  final controller = _NotesController(release);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [updateProvider.overrideWith((ref) => controller)],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: SingleChildScrollView(child: SettingsUpdateInformation())),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _toggle(WidgetTester tester) async {
  final title = find.descendant(of: _tile, matching: find.byType(ListTile)).first;
  await tester.ensureVisible(title);
  await tester.pump();
  await tester.tap(title);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('an empty current changelog still allows older changes to be loaded', (tester) async {
    final controller = await _mount(tester, _release(notes: const [], body: ''));
    expect(_tile, findsOneWidget);
    await _toggle(tester);
    controller.requests.single.complete([_previous]);
    await tester.pumpAndSettle();
    expect(find.text(_previous.version), findsOneWidget);
    expect(find.text('Legacy notes'), findsOneWidget);
    controller.replace(flowRelease(notes: ''));
    await tester.pumpAndSettle();
    expect(_tile, findsNothing);
  });

  testWidgets('legacy Markdown stays intact when the newest release has no text', (tester) async {
    const old = UpdateNote(
      version: '0.11.1-jms.5',
      versionCode: 2005,
      body: '## English\n\n- Legacy changes.',
    );
    await _mount(
      tester,
      _release(notes: const [old], body: '', more: false),
      locale: const Locale('zh'),
    );
    await _toggle(tester);
    expect(find.text(old.version), findsOneWidget);
    expect(find.text(old.body), findsOneWidget);
  });

  testWidgets('changing system locale updates open notes without repeating the request', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fr')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final controller = await _mount(tester, _release(), locale: null);
    await _toggle(tester);
    controller.requests.single.complete([_latest, _previous, _oldest]);
    await tester.pumpAndSettle();
    expect(find.textContaining('Fixed rotation.'), findsOneWidget);
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpAndSettle();
    expect(find.textContaining('修正旋轉'), findsOneWidget);
    expect(find.textContaining('Fixed rotation.'), findsNothing);
    expect(find.text('Older changes'), findsOneWidget);
    expect(controller.requests, hasLength(1));
  });

  testWidgets('shows known versions in order while fetching older notes only once on expansion', (
    tester,
  ) async {
    final controller = await _mount(tester, _release());
    expect(controller.requests, isEmpty);
    expect(find.text('Legacy notes'), findsNothing);
    await _toggle(tester);
    expect(find.text(_latest.version), findsOneWidget);
    expect(find.text(_previous.version), findsOneWidget);
    expect(find.text('Legacy notes'), findsOneWidget);
    expect(find.textContaining('Fixed rotation.'), findsOneWidget);
    expect(find.textContaining('修正旋轉'), findsNothing);
    expect(controller.requests, hasLength(1));
    await _toggle(tester);
    await _toggle(tester);
    expect(controller.requests, hasLength(1));
    controller.requests.single.complete([_latest, _previous, _oldest]);
    await tester.pumpAndSettle();
    expect(find.text('Older changes'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(_latest.version)).dy,
      lessThan(tester.getTopLeft(find.text(_previous.version)).dy),
    );
    expect(
      tester.getTopLeft(find.text(_previous.version)).dy,
      lessThan(tester.getTopLeft(find.text(_oldest.version)).dy),
    );
    await _toggle(tester);
    await _toggle(tester);
    expect(find.text('Older changes'), findsOneWidget);
    expect(controller.requests, hasLength(1));
  });

  testWidgets('one bilingual release uses the active Chinese locale without duplicating its heading', (
    tester,
  ) async {
    await _mount(
      tester,
      flowRelease(notes: _latest.body),
      locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    );
    await _toggle(tester);
    expect(find.textContaining('修正旋轉'), findsOneWidget);
    expect(find.textContaining('Fixed rotation.'), findsNothing);
    expect(find.textContaining('##'), findsNothing);
    expect(find.text(_latest.version), findsNothing);
  });

  testWidgets('a failed history request preserves known notes and offers an explicit retry', (tester) async {
    final controller = await _mount(tester, _release());
    await _toggle(tester);
    expect(controller.requests, hasLength(1));
    controller.requests.single.completeError(StateError('private transport details'));
    await tester.pumpAndSettle();
    expect(find.text('Legacy notes'), findsOneWidget);
    expect(find.textContaining('private transport details'), findsNothing);
    final retry = find.text('Retry');
    await tester.ensureVisible(retry);
    await tester.pump();
    await tester.tap(retry);
    await tester.pump();
    expect(controller.requests, hasLength(2));
    controller.requests.last.complete([_latest, _previous, _oldest]);
    await tester.pumpAndSettle();
    expect(find.text('Older changes'), findsOneWidget);
    expect(retry, findsNothing);
  });

  testWidgets('a previous request cannot replace a new release with the same version', (tester) async {
    final controller = await _mount(tester, _release());
    await _toggle(tester);
    expect(controller.requests, hasLength(1));
    controller.replace(flowRelease(notes: 'Replacement release'));
    await tester.pumpAndSettle();
    await _toggle(tester);
    controller.requests.single.complete([_latest, _previous, _oldest]);
    await tester.pumpAndSettle();
    expect(find.text('Replacement release'), findsOneWidget);
    expect(find.text('Older changes'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
