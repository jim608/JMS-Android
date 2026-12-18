import 'dart:convert';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart'
    show DisplayPreferencesDto, JellyfinOpenApi;
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart'
    show offlineStateProvider;
import 'package:jms/providers/continuity_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/services/continuity_store.dart';

class _PreferencesApi extends Fake implements JellyfinOpenApi {
  final calls = <String>[];
  final values = <String, DisplayPreferencesDto>{};
  final status = <String, int>{};
  void Function(String)? onRead;
  void Function()? afterWrite;
  bool rejectWrite = false;

  @override
  Future<Response<DisplayPreferencesDto>>
  displayPreferencesDisplayPreferencesIdGet({
    required String? displayPreferencesId,
    String? userId,
    required String? $client,
  }) async {
    expect(displayPreferencesId, 'usersettings');
    expect(userId, 'alice');
    calls.add('get:${$client}');
    final body = values[$client];
    onRead?.call($client!);
    return Response<DisplayPreferencesDto>(
      http.Response('', status[$client] ?? 200),
      body,
    );
  }

  @override
  Future<Response<dynamic>> displayPreferencesDisplayPreferencesIdPost({
    required String? displayPreferencesId,
    String? userId,
    required String? $client,
    required DisplayPreferencesDto? body,
  }) async {
    expect(displayPreferencesId, 'usersettings');
    expect(userId, 'alice');
    expect($client, 'jms-continuity-v1');
    expect(body?.$Client, 'jms-continuity-v1');
    calls.add('post:${$client}');
    if (rejectWrite) throw http.ClientException('offline');
    values[$client!] = body!;
    afterWrite?.call();
    return Response<dynamic>(http.Response('', 204), null);
  }
}

class _Service extends Fake implements JellyService {
  _Service(this.api);
  @override
  final JellyfinOpenApi api;
}

class _Api extends JellyApi {
  _Api(this.api);
  final JellyfinOpenApi api;
  @override
  JellyService build() => _Service(api);
}

class _User extends User {
  @override
  AccountModel? build() => AccountModel(
    name: 'Fixture',
    id: 'alice',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    incognitoMode: false,
    credentials: CredentialsModel(
      url: 'https://jms.example.invalid',
      serverId: 'srv',
      deviceId: 'test',
      token: 'fixture',
    ),
  );
  void leave() => state = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const client = 'jms-continuity-v1';
  late _PreferencesApi api;
  late SharedPreferences prefs;
  late ContinuityStore store;
  late ProviderContainer container;
  void setup() {
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        jellyApiProvider.overrideWith(() => _Api(api)),
        offlineStateProvider.overrideWithValue(false),
        userProvider.overrideWith(_User.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(continuityProvider, (_, _) {}, fireImmediately: true);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = ContinuityStore(prefs, jsonEncode(['srv', 'alice']));
    api = _PreferencesApi();
    api.values[client] = const DisplayPreferencesDto(
      id: 'usersettings',
      customPrefs: {'other': 'keep', 'JmsContinuity': '{"f:remote":"1"}'},
    );
  });
  Future<void> settle() async {
    await container.pump();
    await Future<void>.delayed(Duration.zero);
    await container.pump();
  }

  test(
    'opt in, merge, read back, then stay idle without redundant posts',
    () async {
      await prefs.setStringList(store.follows, ['local']);
      setup();
      expect(container.read(continuityProvider), SyncStatus.disabled);
      expect(api.calls, isEmpty);
      await container.read(continuityProvider.notifier).enable(true);
      await settle();
      expect(api.calls, ['get:$client', 'post:$client', 'get:$client']);
      expect(api.values[client]!.customPrefs!['other'], 'keep');
      expect(store.read(), {'f:local': '1', 'f:remote': '1'});
      expect(container.read(continuityProvider), SyncStatus.confirmed);
      await container.read(continuityProvider.notifier).sync();
      expect(api.calls.last, 'get:$client');
      expect(api.calls.length, 4);
      await container.read(continuityProvider.notifier).enable(false);
      await settle();
      expect(container.read(continuityProvider), SyncStatus.disabled);
    },
  );
  test('failed upload keeps local state, retries on demand', () async {
    await prefs.setBool(store.enabled, true);
    await prefs.setStringList(store.follows, ['local']);
    api.rejectWrite = true;
    setup();
    await settle();
    expect(store.read(), {'f:local': '1'});
    expect(prefs.containsKey(store.base), isFalse);
    expect(container.read(continuityProvider), SyncStatus.error);
    api.rejectWrite = false;
    await container.read(continuityProvider.notifier).sync();
    expect(store.read(), {'f:local': '1', 'f:remote': '1'});
  });
  test(
    'two confirmed writes from the same snapshot converge on both devices',
    () async {
      final original = api.values[client]!;
      await prefs.setBool(store.enabled, true);
      await prefs.setStringList(store.follows, ['first']);
      setup();
      await settle();
      final first = container;
      final firstStore = store;
      expect(first.read(continuityProvider), SyncStatus.confirmed);

      // The second device had already read the original snapshot when the
      // first device posted and verified its change.
      api.values[client] = original;
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      store = ContinuityStore(prefs, firstStore.scope);
      await prefs.setBool(store.enabled, true);
      await prefs.setStringList(store.follows, ['second']);
      setup();
      await settle();
      expect(container.read(continuityProvider), SyncStatus.confirmed);
      await first.read(continuityProvider.notifier).sync();
      await container.read(continuityProvider.notifier).sync();
      const both = {'f:first': '1', 'f:second': '1', 'f:remote': '1'};
      expect(firstStore.read(), both);
      expect(store.read(), both);
      expect(api.values[client]!.customPrefs!['other'], 'keep');

      // A deliberate unfollow must still propagate after convergence.
      await prefs.setStringList(store.follows, ['second', 'remote']);
      await container.read(continuityProvider.notifier).sync();
      await first.read(continuityProvider.notifier).sync();
      expect(firstStore.read(), {'f:second': '1', 'f:remote': '1'});
    },
  );
  test('a concurrent post during read-back retains both peer edits', () async {
    const empty = ContinuitySnapshot({}, {});
    DisplayPreferencesDto peer(String id) {
      final snapshot = empty.reconcile({'f:$id': '1'}, empty, tracks: false);
      return DisplayPreferencesDto(
        id: 'usersettings',
        customPrefs: {
          'other': id,
          'JmsContinuity': jsonEncode(snapshot.data),
          'JmsContinuityRevisionsV1': snapshot.encodedRevisions,
        },
      );
    }

    await prefs.setBool(store.enabled, true);
    await prefs.setStringList(store.follows, ['local']);
    api.values[client] = peer('first');
    api.afterWrite = () {
      api.afterWrite = null;
      api.values[client] = peer('second');
    };
    setup();
    await settle();
    expect(container.read(continuityProvider), SyncStatus.confirmed);
    expect(api.calls.where((c) => c.startsWith('post:')), hasLength(2));
    expect(store.read(), {'f:local': '1', 'f:first': '1', 'f:second': '1'});
    expect(api.values[client]!.customPrefs!['other'], 'second');
  });

  test('repeated conflicting read-backs stop after one retry', () async {
    final before = api.values[client]!;
    api.afterWrite = () => api.values[client] = before;
    await prefs.setBool(store.enabled, true);
    await prefs.setStringList(store.follows, ['local']);
    setup();
    await settle();
    expect(container.read(continuityProvider), SyncStatus.error);
    expect(api.calls.where((c) => c.startsWith('post:')), hasLength(2));
    expect(store.read(), {'f:local': '1'});
    expect(prefs.containsKey(store.base), isFalse);
  });
  test(
    'sign out while reading prevents any upload or late account mutation',
    () async {
      await prefs.setBool(store.enabled, true);
      await prefs.setStringList(store.follows, ['local']);
      api.onRead = (_) =>
          (container.read(userProvider.notifier) as _User).leave();
      setup();
      await settle();
      expect(api.calls, ['get:$client']);
      expect(container.read(continuityProvider), SyncStatus.unavailable);
      expect(store.read(), {'f:local': '1'});
    },
  );
}
