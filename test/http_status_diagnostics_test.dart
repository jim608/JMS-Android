import 'package:chopper/chopper.dart' show chopperLogger;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:jms/models/seerr_credentials_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/util/notification_helpers.dart';

import 'linux_connectivity_http_fallback_test.dart' show ProbeBackend, healthy, waitForProbe, withFixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final service in ['Jellyfin', 'Seerr']) {
    test('$service status logs retain method and code without attaching HTTP data', () async {
      final records = <String>[];
      final objects = <Object?>[];
      final sub = chopperLogger.onRecord.listen((record) {
        records.add(record.message);
        objects.add(record.object);
      });
      addTearDown(sub.cancel);

      http.Response denied() => http.Response(
        '{"error":"private-response"}',
        403,
        headers: {'content-type': 'application/json'},
        reasonPhrase: 'private-reason',
      );
      if (service == 'Jellyfin') {
        await withFixture(
          ProbeBackend(results: [ConnectivityResult.wifi]),
          (request) => request.url.path.endsWith('/System/Info/Public') ? healthy() : denied(),
          (container) async {
            await waitForProbe(container);
            final api = container.read(jellyApiProvider).api;
            final reply = await api.showsSeriesIdEpisodesGet(seriesId: 'private-title', userId: 'private-user');
            expect(reply.statusCode, 403);
          },
        );
      } else {
        await http.runWithClient(() async {
          final api = NotificationHelpers.createSeerrClient(
            const SeerrCredentialsModel(serverUrl: 'https://service.example.invalid', sessionCookie: 'private-session'),
          );
          try {
            expect((await api.getMe()).statusCode, 403);
          } finally {
            api.client.dispose();
          }
        }, () => MockClient((_) async => denied()));
      }

      expect(records.join(' '), isNot(contains('example.invalid')));
      expect(records.join(' '), isNot(contains('private-')));
      expect(records, contains('$service GET 403'));
      // Even the structured record must not carry an authenticated Request.
      expect(objects.where((value) => value != null && value is! String), isEmpty);
    });
  }
}
