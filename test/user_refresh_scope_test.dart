import 'dart:async';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';

AccountModel _account(String id, {String token = 'one'}) => AccountModel(
  id: id,
  name: 'Local $id',
  avatar: '',
  lastUsed: DateTime.utc(2026),
  userSettings: UserSettings(),
  credentials: CredentialsModel(serverId: 'home', url: 'https://example.invalid', token: token),
  userConfiguration: const UserConfiguration(subtitleLanguagePreference: 'eng'),
);

Response<T> _ok<T>(T body) => Response(http.Response('', 200), body);

class _Api extends JellyApi {
  _Api(this.client);
  final JellyService client;
  @override
  JellyService build() => client;
}

class _Client implements JellyService {
  final calls = <Symbol>[];
  late final me = Completer<Response<UserDto>>();
  late final quick = Completer<Response<bool>>();
  late final finished = Completer<Response<void>>();
  late final audio = Completer<UserConfiguration?>();
  late final custom = Completer<Response<UserSettings>>();
  bool dropConfig = false;
  @override
  dynamic noSuchMethod(Invocation call) {
    calls.add(call.memberName);
    switch (call.memberName) {
      case #usersMeGet:
        return me.future;
      case #quickConnectEnabled:
        return quick.future;
      case #systemConfigurationGet:
        if (dropConfig) return Future<Response<ServerConfiguration>>.error(StateError('offline'));
        return Future.value(_ok(const ServerConfiguration()));
      case #getCustomConfig:
        return custom.future;
      case #setCustomConfig:
        return Future.value(_ok('saved'));
      case #sessionsLogoutPost:
        return finished.future;
      case #updateRememberAudioSelections:
        return audio.future;
      default:
        return super.noSuchMethod(call);
    }
  }

  void finish({String id = 'a'}) {
    if (!me.isCompleted) {
      me.complete(
        _ok(UserDto(id: id, name: 'Remote $id', configuration: const UserConfiguration(rememberAudioSelections: true))),
      );
    }
    if (!quick.isCompleted) quick.complete(_ok(true));
    if (!custom.isCompleted) custom.complete(_ok(UserSettings(skipForwardDuration: const Duration(seconds: 42))));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Client client;
  late ProviderContainer container;
  late User user;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    client = _Client();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        jellyApiProvider.overrideWith(() => _Api(client)),
      ],
    );
    user = container.read(userProvider.notifier);
    user.loginUser(_account('a'));
  });
  tearDown(() => container.dispose());
  test('12 overlapping profile refreshes verify identity once before independent preferences', () async {
    final jobs = List.generate(12, (_) => user.updateInformation());
    expect(client.calls.every((op) => op == #usersMeGet), isTrue);
    client.me.complete(_ok(const UserDto(id: 'a', name: 'Remote a')));
    await Future<void>.delayed(Duration.zero);
    final calls = client.calls.toList();
    client.finish();
    final replies = await Future.wait(jobs);
    expect(calls, unorderedEquals([#usersMeGet, #quickConnectEnabled, #systemConfigurationGet, #getCustomConfig]));
    expect(replies.every((reply) => reply?.body?.name == 'Remote a'), isTrue);
    expect(container.read(userProvider)?.quickConnectState, isTrue);
    expect(container.read(userProvider)?.userSettings?.skipForwardDuration, const Duration(seconds: 42));
    await user.updateInformation();
    expect(client.calls, hasLength(8));
  });
  for (final scenario in ['different user', 'same user new token', 'switch away and back', 'wrong response id']) {
    test('late profile does not alter settings after $scenario', () async {
      final before = container.read(userProvider)!;
      final previous = user.updateInformation();
      switch (scenario) {
        case 'different user':
          user.loginUser(_account('b'));
        case 'same user new token':
          user.loginUser(_account('a', token: 'other'));
        case 'switch away and back':
          user.loginUser(_account('b'));
          user.loginUser(before);
      }
      final current = container.read(userProvider);
      client.finish(id: scenario == 'wrong response id' ? 'foreign' : 'a');
      expect(await previous, isNull);
      expect(container.read(userProvider), same(current));
      expect(client.calls, [#usersMeGet]);
    });
  }

  test('a missing preference namespace retains the defaults supplied by the migration service', () async {
    user.loginUser(_account('a').copyWith(userSettings: null));
    final defaults = UserSettings();
    client.custom.complete(Response(http.Response('', 404), defaults));
    client.finish();
    await user.updateInformation();
    expect(container.read(userProvider)?.userSettings, same(defaults));
  });

  testWidgets('reordering dashboard rows twice publishes both edits and saves only the last one', (tester) async {
    var writes = 0;
    container.listen(userProvider, (_, _) => writes++);
    final rows = container.read(userProvider)!.userSettings!.dashboardSorting.keys.toList();
    user.setDashboardSorting(rows.reversed.toList());
    expect(container.read(userProvider)?.userSettings?.dashboardSorting.keys, rows.reversed);
    user.setDashboardSorting(rows);
    expect(container.read(userProvider)?.userSettings?.dashboardSorting.keys, rows);
    expect(writes, 2);
    await tester.pump(const Duration(seconds: 2));
    expect(client.calls, [#setCustomConfig]);
  });

  test('a missing optional endpoint cannot suppress the signed-in profile', () async {
    client.dropConfig = true;
    client.finish();
    final result = await user.updateInformation();
    expect(result?.body?.name, 'Remote a');
    expect(container.read(userProvider)?.quickConnectState, isTrue);
  });

  test('old configuration and logout replies cannot edit a replacement login', () async {
    final old = container.read(userProvider)!;
    user.setRememberAudioSelections();
    final loggedOut = user.forceLogoutUser(old);
    final fresh = _account('b');
    user.loginUser(fresh);
    client.audio.complete(const UserConfiguration(rememberAudioSelections: true));
    await Future<void>.delayed(Duration.zero);
    expect(container.read(userProvider), same(fresh));
    client.finished.complete(Response<void>(http.Response('', 200), null));
    await loggedOut;
    expect(container.read(userProvider), same(fresh));
  });

  testWidgets('a foreground edit beats settings loaded by an older refresh', (tester) async {
    final update = user.updateInformation();
    client.me.complete(_ok(const UserDto(id: 'a', name: 'Remote a')));
    await tester.pump();
    user.setForwardSpeed(17);
    client.finish();
    var done = false;
    unawaited(update.then((_) => done = true));
    await tester.pump(const Duration(seconds: 2));
    expect(done, isTrue);
    expect(client.calls.where((c) => c == #setCustomConfig), hasLength(1));
    expect(container.read(userProvider)?.userSettings?.skipForwardDuration, const Duration(seconds: 17));
    expect(container.read(userProvider)?.name, 'Remote a');
  });

  testWidgets('a delayed preference write never starts on a replacement login or after disposal', (tester) async {
    user.setForwardSpeed(27);
    user.loginUser(_account('a', token: 'replacement'));
    await tester.pump(const Duration(seconds: 2));
    expect(client.calls, isEmpty);
    user.setForwardSpeed(40);
    container.invalidate(userProvider);
    await tester.pump(const Duration(seconds: 2));
    expect(client.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
