import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/screens/settings/widgets/settings_update_information.dart';
import 'package:jms/screens/settings/widgets/steam_deck_update_information.dart';
import 'package:jms/util/steam_deck_update.dart';
import 'package:jms/util/update_checker.dart';

import 'jms_update_flow_test.dart' show FlowBridge, FlowChecker, flowController;
import 'jms_update_widget_test.dart' show mountUpdateUi;

class _Deck extends ChangeNotifier implements DeckUpdateController {
  int checks = 0, installs = 0, rollbacks = 0, restarts = 0;
  @override
  String get currentVersion => '0.12.1-jms.76';
  @override
  String? availableVersion = '0.12.1-jms.78';
  @override
  bool blocked = false;
  @override
  bool cached = false;
  @override
  bool rolledBack = false;
  @override
  DeckUpdatePhase phase = DeckUpdatePhase.available;
  @override
  bool get busy => phase == DeckUpdatePhase.downloading;
  @override
  bool get canRollback => !busy && !blocked && phase != DeckUpdatePhase.pending;
  @override
  double? get progress => busy ? .42 : null;

  void show(DeckUpdatePhase value) {
    phase = value;
    notifyListeners();
  }

  @override
  void setActivity({required bool playback, required bool syncPlay}) {
    blocked = playback || syncPlay;
    notifyListeners();
  }

  @override
  Future<void> check() async {
    checks++;
    show(DeckUpdatePhase.available);
  }

  @override
  Future<void> install() async {
    installs++;
    availableVersion = null;
    show(DeckUpdatePhase.pending);
  }

  @override
  Future<void> rollback() async {
    rollbacks++;
    availableVersion = null;
    show(DeckUpdatePhase.pending);
  }

  @override
  bool get prefetching => false;
  @override
  void cancelPrefetch() {}
  @override
  Future<void> prefetch() async => fail('Only the provider may prefetch.');
}

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _mount(
  WidgetTester tester,
  _Deck? deck, {
  Locale locale = const Locale('en'),
  double scale = 1,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        updateProvider.overrideWith(
          (_) => throw StateError('Used native updater'),
        ),
        deckUpdateProvider.overrideWith((_) => deck),
        if (deck != null)
          deckRestartProvider.overrideWithValue(() async {
            deck.restarts++;
          }),
      ],
      child: MaterialApp(
        locale: locale,
        theme: ThemeData(visualDensity: VisualDensity.compact),
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: deck == null
                ? const SteamDeckUpdateInformation(controller: null)
                : const SettingsUpdateInformation(),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String name) async {
  await tester.ensureVisible(_key(name));
  await tester.tap(_key(name));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'gamepad can cancel, then explicitly install a cached update and restart',
    (tester) async {
      final deck = _Deck()..cached = true;
      await _mount(tester, deck);
      expect(find.textContaining('0.12.1-jms.76'), findsOneWidget);
      expect(find.textContaining('Download verified.'), findsOneWidget);
      expect(
        tester.getSize(_key('deck-install')).height,
        greaterThanOrEqualTo(48),
      );
      expect(deck.installs, 0);
      await _tap(tester, 'deck-install');
      expect(find.textContaining('Install 0.12.1-jms.78?'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(deck.installs, 0);
      await _tap(tester, 'deck-install');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(deck.installs, 1);
      expect(deck.restarts, 1);
      expect(_key('deck-check'), findsNothing);
      expect(_key('deck-rollback'), findsNothing);
      expect(_key('deck-install'), findsNothing);
      await _tap(tester, 'deck-restart');
      expect(deck.restarts, 2);
    },
  );

  testWidgets(
    'a new candidate or playback during confirmation cancels consent',
    (tester) async {
      final deck = _Deck();
      await _mount(tester, deck);
      await _tap(tester, 'deck-install');
      deck.availableVersion = '0.12.1-jms.79';
      deck.show(DeckUpdatePhase.available);
      await _tap(tester, 'deck-update-accept');
      expect(deck.installs, 0);
      await _tap(tester, 'deck-install');
      deck.setActivity(playback: true, syncPlay: false);
      await _tap(tester, 'deck-update-accept');
      expect(deck.installs, 0);
      expect(deck.restarts, 0);
      expect(
        tester.widget<FilledButton>(_key('deck-install')).onPressed,
        isNull,
      );
      expect(_key('deck-rollback'), findsNothing);
    },
  );

  testWidgets(
    'failed startup notice and rollback confirmation reflect local data policy',
    (tester) async {
      final deck = _Deck()..rolledBack = true;
      await _mount(
        tester,
        deck,
        locale: const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
        ),
      );
      expect(find.textContaining('自動還原'), findsOneWidget);
      await _tap(tester, 'deck-rollback');
      expect(find.textContaining('部分新設定'), findsOneWidget);
      deck.setActivity(playback: false, syncPlay: true);
      await _tap(tester, 'deck-update-accept');
      expect(deck.rollbacks, 0);
      deck.setActivity(playback: false, syncPlay: false);
      await tester.pumpAndSettle();
      await _tap(tester, 'deck-rollback');
      await _tap(tester, 'deck-update-accept');
      expect(deck.rollbacks, 1);
      expect(deck.restarts, 1);
    },
  );

  testWidgets('progress, retry and large text fit a narrow pane', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final deck = _Deck()..phase = DeckUpdatePhase.downloading;
    await _mount(tester, deck, scale: 1.5);
    expect(find.text('42%'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      .42,
    );
    expect(tester.widget<TextButton>(_key('deck-check')).onPressed, isNull);
    deck.show(DeckUpdatePhase.failed);
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    await _tap(tester, 'deck-check');
    expect(deck.checks, 1);
    await _tap(tester, 'deck-install');
    expect(tester.takeException(), isNull);
    await _tap(tester, 'deck-update-cancel');
    expect(deck.installs, 0);
  });

  testWidgets('without the launcher, show setup help only', (tester) async {
    await _mount(tester, null, locale: const Locale('zh'));
    expect(find.textContaining('Launch-JMS-SteamDeck.sh'), findsOneWidget);
    expect(find.textContaining('Python 3'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(_key('deck-check'), findsNothing);
  });

  for (final portable in [false, true]) {
    testWidgets(
      'auto-download requires opt-in and auto-check (Deck=$portable)',
      (tester) async {
        final deck = _Deck();
        if (portable) {
          await _mount(tester, deck);
        } else {
          final controller = await flowController(
            FlowChecker(const UpdateCheckResult(UpdateStatus.current)),
            FlowBridge(),
          );
          await mountUpdateUi(tester, controller);
          await tester.pumpAndSettle();
        }
        SwitchListTile download() =>
            tester.widget<SwitchListTile>(_key('update-auto-download'));
        expect(download().value, isFalse);
        await _tap(tester, 'update-auto-download');
        expect(download().value, isTrue);
        expect(
          (await SharedPreferences.getInstance()).getBool(
            AutoDownloadUpdates.key,
          ),
          isTrue,
        );
        await tester.tap(find.byType(SwitchListTile).first);
        await tester.pumpAndSettle();
        expect(download().onChanged, isNull);
        expect(download().value, isFalse);
        expect(deck.installs, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}
