import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/syncplay_room_list_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/video_player/components/syncplay_dialog.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';

const _roomId = '11111111111111111111111111111111';
const _video = '22222222222222222222222222222222';
const _item = (code: '012345', groupId: _roomId, people: 2, state: 'Playing');

final _account = AccountModel(
  name: 'Fixture user',
  id: '44444444444444444444444444444444',
  avatar: '',
  lastUsed: DateTime.utc(2026),
  credentials: CredentialsModel(
    url: 'https://list.example.invalid/jellyfin',
    token: 'synthetic-access',
    serverId: 'fixture',
    deviceId: 'fixture-device',
  ),
  policy: const dto.UserPolicy(
    authenticationProviderId: 'fixture',
    passwordResetProviderId: 'fixture',
    syncPlayAccess: dto.SyncPlayUserAccessType.createandjoingroups,
  ),
);

class _User extends User {
  _User(this.account);
  final AccountModel account;
  @override
  AccountModel? build() => account;
  void replace(AccountModel? next) => state = next;
}

class _Rooms extends SyncPlayNotifier {
  _Rooms(super.ref);

  final calls = <(String, String?)>[];
  final selections = <String>[];
  int? ticket;

  @override
  Future<void> refreshPermission() async {}

  @override
  int? beginListedHomeJoin(String code, String expectedGroupId) {
    calls.add((code, expectedGroupId));
    return _pending();
  }

  @override
  int? beginHomeJoin(String code) {
    calls.add((code, null));
    return _pending();
  }

  @override
  int? beginHomeCreate(String itemId) {
    selections.add(itemId);
    return _pending();
  }

  int _pending() {
    state = const SyncPlayViewState(busy: true, preparingPlayback: true);
    return ticket = (ticket ?? 0) + 1;
  }

  @override
  Future<void> cancelHomeJoin(int ticket) async {
    if (mounted) state = const SyncPlayViewState();
  }

  void missing() => state = const SyncPlayViewState(
    failure: SyncPlayFailure(SyncPlayFailureCode.noGroup),
  );
}

Future<ProviderContainer> _mount(
  WidgetTester tester, {
  AccountModel? account,
  FutureOr<List<SyncPlayRoomChoice>> Function()? list,
  Size size = const Size(1024, 760),
  double scale = 1,
  bool zh = false,
  String? selected,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(
    overrides: [
      userProvider.overrideWith(() => _User(account ?? _account)),
      syncPlayProvider.overrideWith(_Rooms.new),
      syncPlayRoomListProvider.overrideWith(
        (ref) => list == null ? [_item] : list(),
      ),
    ],
  );
  addTearDown(container.dispose);
  final locale = zh
      ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')
      : const Locale('en');
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        supportedLocales: [locale],
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (_) =>
                    SyncPlayDialog(joinFromHome: true, createItemId: selected),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'list uses the captured API and discards arbitrary names and ambiguous codes',
    () async {
      final requests = <http.Request>[];
      final container = ProviderContainer(
        overrides: [
          userProvider.overrideWith(() => _User(_account)),
          jellyfinPrivateClientFactoryProvider.overrideWithValue(
            () => MockClient((request) async {
              requests.add(request);
              final groups = [
                'private-name',
                'JMS-012345',
                'JMS-111111',
                'JMS-111111',
                'JMS-22222',
              ];
              return http.Response(
                jsonEncode([
                  for (final code in groups)
                    {
                      'GroupId': _roomId,
                      'GroupName': code,
                      'State': 'Playing',
                      'Participants': ['private-name', 'someone'],
                      'LastUpdatedAt': '2025-01-01T00:00:00Z',
                    },
                ]),
                200,
                headers: {'content-type': 'application/json'},
              );
            }),
          ),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        syncPlayRoomListProvider,
        (_, _) {},
      );
      addTearDown(subscription.close);
      final groups = await container.read(syncPlayRoomListProvider.future);
      expect(groups, [_item]);
      expect(groups.toString(), isNot(contains('private-name')));
      expect(requests.single.method, 'GET');
      expect(requests.single.url.path, '/jellyfin/SyncPlay/List');
      expect(
        requests.single.headers['authorization'],
        contains(_account.credentials.token),
      );
    },
  );

  test('revoking playback invalidates the room list even if sync permission is unchanged', () async {
    var requests = 0;
    final container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(() => _User(_account)),
        jellyfinPrivateClientFactoryProvider.overrideWithValue(
          () => MockClient((_) async {
            requests++;
            return http.Response('[]', 200, headers: {'content-type': 'application/json'});
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(syncPlayRoomListProvider, (_, _) {});
    addTearDown(subscription.close);
    expect(await container.read(syncPlayRoomListProvider.future), isEmpty);
    final user = container.read(userProvider.notifier) as _User;
    user.replace(_account.copyWith(policy: _account.policy!.copyWith(enableMediaPlayback: false)));
    await expectLater(
      container.read(syncPlayRoomListProvider.future),
      throwsA(isA<SyncPlayFailure>().having((error) => error.code, 'code', SyncPlayFailureCode.denied)),
    );
    expect(requests, 1);
    user.replace(_account);
    expect(await container.read(syncPlayRoomListProvider.future), isEmpty);
    expect(requests, 2);
  });

  testWidgets(
    'one tap pins the selected group and a retry never falls back to only the code',
    (tester) async {
      final c = await _mount(tester);
      final notifier = c.read(syncPlayProvider.notifier) as _Rooms;
      expect(find.text('Playing · 2 participants'), findsOneWidget);
      await tester.tap(find.text('Join 012345'));
      await tester.pump();
      expect(notifier.calls, [('012345', _roomId)]);
      notifier.missing();
      await tester.pumpAndSettle();
      expect(find.textContaining('Room not found.'), findsOneWidget);
      await tester.ensureVisible(find.text('Rejoin and reload'));
      await tester.tap(find.text('Rejoin and reload'));
      await tester.pump();
      expect(notifier.calls, [('012345', _roomId), ('012345', _roomId)]);
    },
  );

  testWidgets(
    'double activation in one frame cannot revoke or reopen a pending join',
    (tester) async {
      final c = await _mount(tester);
      final activate = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Join 012345'),
          )
          .onPressed!;
      activate();
      activate();
      await tester.pump();
      expect((c.read(syncPlayProvider.notifier) as _Rooms).calls, [
        ('012345', _roomId),
      ]);
    },
  );

  testWidgets(
    'manual refresh hides old rooms while waiting and preserves typed digits',
    (tester) async {
      var reads = 0;
      final pending = Completer<List<SyncPlayRoomChoice>>();
      final c = await _mount(
        tester,
        list: () => reads++ == 0 ? [_item] : pending.future,
      );
      final old = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Join 012345'),
          )
          .onPressed!;
      await tester.enterText(find.byType(TextField), '007700');
      await tester.pump();
      await tester.tap(find.byTooltip('Refresh rooms'));
      await tester.pump();
      expect(find.text('Join 012345'), findsNothing);
      old();
      final notifier = c.read(syncPlayProvider.notifier) as _Rooms;
      expect(notifier.calls, isEmpty);
      pending.complete([]);
      await tester.pumpAndSettle();
      expect(find.text('No rooms available yet.'), findsOneWidget);
      await tester.tap(find.text('Join room'));
      await tester.pump();
      expect(notifier.calls, [('007700', null)]);
      expect(reads, 2);
    },
  );

  testWidgets('revoked permission gives no list or create action', (
    tester,
  ) async {
    final account = _account.copyWith(
      policy: _account.policy!.copyWith(
        syncPlayAccess: dto.SyncPlayUserAccessType.none,
      ),
    );
    var reads = 0;
    await _mount(
      tester,
      account: account,
      list: () {
        reads++;
        return [_item];
      },
    );
    expect(reads, 0);
    expect(find.byKey(const Key('syncplay-home-create')), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
  });

  testWidgets(
    'an old login cannot surface a delayed list under another account',
    (tester) async {
      final pending = Completer<List<SyncPlayRoomChoice>>();
      final c = await _mount(tester, list: () => pending.future);
      final user = c.read(userProvider.notifier) as _User;
      user.replace(
        _account.copyWith(
          credentials: _account.credentials.copyWith(token: 'other'),
        ),
      );
      pending.complete([_item]);
      await tester.pumpAndSettle();
      expect(find.byType(SyncPlayDialog), findsNothing);
      expect(find.text('Join 012345'), findsNothing);
    },
  );

  testWidgets(
    'narrow Traditional Chinese layout recovers after a redacted failure',
    (tester) async {
      var reads = 0;
      await _mount(
        tester,
        zh: true,
        size: const Size(320, 560),
        scale: 1.8,
        list: () {
          if (reads++ == 0) throw StateError('private request');
          return [_item];
        },
      );
      expect(find.textContaining('private request'), findsNothing);
      expect(find.textContaining('暫時無法載入房間'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('重新整理房間'));
      await tester.tap(find.byTooltip('重新整理房間'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('加入 012345'));
      expect(find.text('播放中 · 2 人'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a controller can join from the list without activating the keyboard',
    (tester) async {
      final c = await _mount(tester, size: const Size(1280, 720));
      expect(tester.testTextInput.isVisible, isFalse);
      final button = find.text('Join 012345');
      for (
        var i = 0;
        i < 6 && !Focus.of(tester.element(button)).hasFocus;
        i++
      ) {
        // A browser moves keyboard focus with Tab. Native controllers use D-pad.
        await tester.sendKeyEvent(
          kIsWeb ? LogicalKeyboardKey.tab : LogicalKeyboardKey.arrowDown,
        );
        await tester.pumpAndSettle();
      }
      expect(Focus.of(tester.element(button)).hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect((c.read(syncPlayProvider.notifier) as _Rooms).calls, [
        ('012345', _roomId),
      ]);
    },
  );

  testWidgets(
    'selected video requires confirmation, skips listing and focuses create',
    (tester) async {
      var reads = 0;
      final c = await _mount(
        tester,
        selected: _video,
        list: () {
          reads++;
          return [];
        },
      );
      final notifier = c.read(syncPlayProvider.notifier) as _Rooms;
      expect(reads, 0);
      expect(find.byType(TextField), findsNothing);
      expect(notifier.selections, isEmpty);
      expect(
        Focus.of(
          tester.element(find.text('Create room with this video')),
        ).hasFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(notifier.selections, [_video]);
      expect(notifier.calls, isEmpty);
    },
  );
}
