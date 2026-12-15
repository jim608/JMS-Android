import 'package:flutter_test/flutter_test.dart';

import 'package:chopper/chopper.dart' show Response;
import 'package:http/http.dart' as http;

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show DisplayPreferencesDto, JellyfinOpenApi;
import 'package:jms/models/account_model.dart' show UserSettings;
import 'package:jms/providers/service_provider.dart' show JellyfinUserPreferences;

class _PreferencesApi extends Fake implements JellyfinOpenApi {
  final calls = <String>[];
  final values = <String, DisplayPreferencesDto>{};
  final status = <String, int>{};
  void Function(String)? onRead;
  bool rejectWrite = false;

  @override
  Future<Response<DisplayPreferencesDto>> displayPreferencesDisplayPreferencesIdGet({
    required String? displayPreferencesId,
    String? userId,
    required String? $client,
  }) async {
    expect(displayPreferencesId, 'usersettings');
    expect(userId, 'alice');
    calls.add('get:${$client}');
    final body = values[$client];
    onRead?.call($client!);
    return Response<DisplayPreferencesDto>(http.Response('', status[$client] ?? 200), body);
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
    expect($client, 'jms');
    expect(body?.$Client, 'jms');
    calls.add('post:${$client}');
    if (rejectWrite) throw http.ClientException('offline');
    values[$client!] = body!;
    return Response<dynamic>(http.Response('', 204), null);
  }
}

void main() {
  const previous = DisplayPreferencesDto(
    $Client: 'fladder',
    customPrefs: {'skipForwardDuration': '65000000', 'otherClientOnly': 'private'},
  );
  const current = DisplayPreferencesDto(
    $Client: 'jms',
    id: 'existing',
    showSidebar: true,
    customPrefs: {'skipForwardDuration': '41000000', 'extraJmsSetting': 'keep'},
  );
  late _PreferencesApi api;
  late JellyfinUserPreferences prefs;

  setUp(() {
    api = _PreferencesApi();
    prefs = JellyfinUserPreferences(api, 'alice', () => true);
  });

  test('JMS settings win and normal saves preserve other preferences', () async {
    api.values.addAll({'jms': current, 'fladder': previous});
    final settings = (await prefs.read()).body!;
    expect(settings.skipForwardDuration.inSeconds, 41);
    await prefs.write(settings.copyWith(skipBackDuration: const Duration(seconds: 17)));
    expect(api.calls, ['get:jms', 'get:jms', 'post:jms']);
    expect(api.values['jms']!.customPrefs!['skipBackDuration'], '17000000');
    expect(api.values['jms']!.customPrefs!['extraJmsSetting'], 'keep');
    expect(api.values['jms']!.showSidebar, isTrue);
    expect(api.values['fladder'], same(previous));
  });

  test('migrates supported legacy keys once without editing originals', () async {
    api.values['jms'] = const DisplayPreferencesDto(id: 'existing', customPrefs: {'newField': 'keep'});
    api.values['fladder'] = previous;
    expect((await prefs.read()).body!.skipForwardDuration.inSeconds, 65);
    expect(api.values['jms']!.id, 'existing');
    expect(api.values['jms']!.customPrefs!['newField'], 'keep');
    expect(api.values['jms']!.customPrefs, isNot(contains('otherClientOnly')));
    expect(api.values['fladder'], same(previous));
    expect((await prefs.read()).body!.skipForwardDuration.inSeconds, 65);
    expect(api.calls, ['get:jms', 'get:fladder', 'get:jms', 'post:jms', 'get:jms']);
  });

  test('404 for a missing JMS namespace still allows migration', () async {
    api.status['jms'] = 404;
    api.values['fladder'] = previous;
    expect((await prefs.read()).body!.skipForwardDuration.inSeconds, 65);
    expect(api.values['jms']!.customPrefs!['skipForwardDuration'], '65000000');
  });

  test('no migration of empty or unrelated preferences', () async {
    api.values['fladder'] = const DisplayPreferencesDto(customPrefs: {'unrelated': 'value'});
    expect((await prefs.read()).body!.toJson(), UserSettings().toJson());
    expect(api.calls, ['get:jms', 'get:fladder']);
  });

  test('a new JMS save while reading the legacy namespace wins', () async {
    api.values['fladder'] = previous;
    api.onRead = (client) {
      if (client == 'fladder') api.values['jms'] = current;
    };
    expect((await prefs.read()).body!.skipForwardDuration.inSeconds, 41);
    expect(api.calls, ['get:jms', 'get:fladder', 'get:jms']);
  });

  test('a failed copy still returns the previous settings and retries on next read', () async {
    api.values['fladder'] = previous;
    api.rejectWrite = true;
    expect((await prefs.read()).body!.skipForwardDuration.inSeconds, 65);
    expect(api.values.containsKey('jms'), isFalse);
    api.rejectWrite = false;
    await prefs.read();
    expect(api.values['jms']!.customPrefs!['skipForwardDuration'], '65000000');
  });

  test('authorization or server errors never trigger fallback or writes', () async {
    final cached = UserSettings(skipForwardDuration: const Duration(seconds: 23));
    prefs = JellyfinUserPreferences(api, 'alice', () => true, cached: cached);
    api.status['jms'] = 403;
    expect((await prefs.read()).body, cached);
    api.status['jms'] = 500;
    expect((await prefs.write(UserSettings())).statusCode, 500);
    expect(api.calls, ['get:jms', 'get:jms']);
  });

  test('changing accounts aborts migration or an in-flight save', () async {
    var active = true;
    prefs = JellyfinUserPreferences(api, 'alice', () => active);
    api.values['fladder'] = previous;
    api.onRead = (client) {
      if (client == 'fladder') active = false;
    };
    await expectLater(prefs.read(), throwsStateError);
    active = true;
    api.onRead = (_) => active = false;
    await expectLater(prefs.write(UserSettings()), throwsStateError);
    expect(api.calls, ['get:jms', 'get:fladder', 'get:jms']);
  });
}
