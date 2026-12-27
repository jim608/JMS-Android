import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reorderable_grid/reorderable_grid.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/providers/auth_provider.dart';
import 'package:jms/screens/login/login_screen.dart';
import 'package:jms/screens/login/login_user_grid.dart';
import 'package:jms/screens/shared/user_icon.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/poster_defaults.dart';

AccountModel _user(int i, {String? id, bool long = false}) => AccountModel(
  id: id ?? 'user-$i',
  name: long ? '午後的放映室家庭成員第 $i 位' : '小宇$i',
  avatar: '',
  lastUsed: DateTime.utc(2026, 1, i + 1),
  credentials: CredentialsModel(serverId: 'server-$i', serverName: long ? '家庭共同影音伺服器的第 $i 個圖書館' : '影音室$i'),
);

class _SavedUsers extends AuthNotifier {
  _SavedUsers(super.ref, List<AccountModel> users) {
    state = state.copyWith(accounts: users);
  }

  @override
  Future<void> initModel() async {}
}

Future<void> _show(
  WidgetTester tester,
  List<AccountModel> users, {
  Size size = const Size(844, 390),
  double scale = 1,
  double maxWidth = double.infinity,
  InputDevice device = InputDevice.touch,
  bool loginScreen = false,
  ReorderCallback? reorder,
  ValueChanged<AccountModel>? select,
  ValueChanged<AccountModel>? edit,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [if (loginScreen) authProvider.overrideWith((ref) => _SavedUsers(ref, users))],
      child: MaterialApp(
        locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: ViewSize.phone,
            layoutMode: LayoutMode.single,
            inputDevice: device,
            controllerMode: device == InputDevice.dPad,
            platform: TargetPlatform.android,
            isDesktop: false,
            posterDefaults: const PosterDefaults(size: 280, ratio: .55),
            controller: const {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
        ),
        home: loginScreen
            ? const LoginScreen()
            : Scaffold(
                body: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(16),
                      children: [
                        LoginUserGrid(users: users, onPressed: select ?? (_) {}, onLongPress: edit, onReorder: reorder),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(320, 640), const Size(844, 390)]) {
    testWidgets('200% Chinese labels and avatars fit a 320-wide pane in $size', (tester) async {
      final users = List.generate(3, (i) => _user(i, long: true));
      final taps = <AccountModel>[];
      await _show(tester, users, size: size, maxWidth: 320, scale: 2, select: taps.add);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(UserIcon).first).shortestSide, greaterThanOrEqualTo(48));
      expect(tester.getSize(find.byType(FocusButton).first).width, greaterThanOrEqualTo(175));
      await tester.ensureVisible(find.text(users.last.credentials.serverName));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.text(users.last.name)));
      expect(taps, [users.last]);
    });
  }

  testWidgets('same user ID on two servers has independent targets and avatar transitions', (tester) async {
    final users = [_user(0, id: 'shared'), _user(1, id: 'shared')];
    final taps = <AccountModel>[];
    await _show(tester, users, select: taps.add, edit: (_) {}, reorder: (_, _) {});
    expect(tester.takeException(), isNull);
    expect(tester.widgetList<Hero>(find.byType(Hero)).map((hero) => hero.tag).toSet(), hasLength(2));
    for (final user in users) {
      await tester.tapAt(tester.getCenter(find.text(user.credentials.serverName)));
    }
    expect(taps, users);
  });

  testWidgets('server suggestions cannot reorder saved users or claim an edit action', (tester) async {
    final users = [_user(0), _user(1)];
    await _show(tester, users, device: InputDevice.pointer);
    expect(find.byType(ReorderableGridView), findsNothing);
    final semantics = tester.getSemantics(find.byType(FocusButton).first);
    expect(semantics.getSemanticsData().hasAction(SemanticsAction.longPress), isFalse);
    expect(semantics.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(semantics.label, '${users.first.name}\n${users.first.credentials.serverName}');
  });

  testWidgets('login actions identify their function and stay clear of the last account', (tester) async {
    final users = List.generate(3, (i) => _user(i, long: true));
    await _show(tester, users, size: const Size(320, 640), scale: 2, loginScreen: true);
    expect(tester.takeException(), isNull);
    expect(find.text('選擇帳號'), findsOneWidget);
    expect(find.text('JMS'), findsNothing);
    expect(tester.widget<IconButton>(find.byKey(const Key('new_user_button'))).tooltip, '新增帳號');
    expect(find.byType(ReorderableGridView), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -1000));
    await tester.pumpAndSettle();
    final last = tester.getRect(find.byType(FocusButton).last);
    for (final key in ['new_user_button', 'edit_user_button']) {
      final action = find.byKey(Key(key));
      expect(tester.getRect(action).overlaps(last), isFalse);
      expect(tester.widget<IconButton>(action).tooltip, isNotEmpty);
    }
    await tester.tap(find.byKey(const Key('edit_user_button')));
    await tester.pumpAndSettle();
    expect(tester.widget<LoginUserGrid>(find.byType(LoginUserGrid)).editMode, isTrue);
    expect(tester.getSemantics(find.byType(FocusButton).last).getSemanticsData().hint, '編輯使用者');
  });

  testWidgets('saved users expose reordering through assistive technology', (tester) async {
    final users = List.generate(3, _user);
    final moves = <(int, int)>[];
    await _show(tester, users, reorder: (from, to) => moves.add((from, to)));
    final node = tester.getSemantics(find.byType(FocusButton).first);
    final localizations = WidgetsLocalizations.of(tester.element(find.byType(LoginUserGrid)));
    final move = CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: localizations.reorderItemToEnd));
    expect(node.getSemanticsData().customSemanticsActionIds, contains(move));
    node.owner!.performAction(node.id, SemanticsAction.customAction, move);
    expect(moves, [(0, users.length)]);
  });

  testWidgets('server user supports keyboard tab and space', (tester) async {
    final users = List.generate(2, _user);
    final taps = <AccountModel>[];
    await _show(tester, users, device: InputDevice.pointer, select: taps.add);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(taps, [users.first]);
  });

  testWidgets('D-pad last user, arrows, select and long press survive portrait rotation', (tester) async {
    final users = List.generate(3, _user);
    final taps = <AccountModel>[];
    final edits = <AccountModel>[];
    await _show(tester, users, device: InputDevice.dPad, select: taps.add, edit: edits.add, reorder: (_, _) {});
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 550));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    expect(taps, [users.last, users[1]]);
    expect(edits, [users.first]);
  });
}
