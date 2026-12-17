import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/connectivity_provider.dart' as net;
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';
import 'package:jms/util/jms_test_profile_policy.dart';

class _Network extends net.ConnectivityStatus {
  @override
  net.ConnectionState build() => net.ConnectionState.wifi;

  void change(net.ConnectionState next) => state = next;
}

class _Room extends StateNotifier<SyncPlayViewState>
    implements SyncPlayNotifier {
  _Room() : super(const SyncPlayViewState());

  void show(SyncPlayViewState view) => state = view;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ProviderContainer _container({_Network? network, _Room? room}) {
  final container = ProviderContainer(
    overrides: [
      net.connectivityStatusProvider.overrideWith(() => network ?? _Network()),
      syncPlayProvider.overrideWith((ref) => room ?? _Room()),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'downloads are opt-in, persist across restarts, and stop immediately on revocation',
    () async {
      final first = _container();
      expect(first.read(autoDownloadAllowedProvider), isFalse);
      await first.read(autoDownloadUpdatesProvider.notifier).setEnabled(true);
      expect(first.read(autoDownloadAllowedProvider), isTrue);

      final second = _container();
      expect(second.read(autoDownloadAllowedProvider), isFalse);
      await second.pump();
      expect(second.read(autoDownloadAllowedProvider), isTrue);
      final saved = second
          .read(autoDownloadUpdatesProvider.notifier)
          .setEnabled(false);
      expect(second.read(autoDownloadAllowedProvider), isFalse);
      await saved;
      expect(
        (await SharedPreferences.getInstance()).getBool(
          AutoDownloadUpdates.key,
        ),
        isFalse,
      );
    },
  );

  test(
    'a pending preference restore cannot undo an immediate opt-out',
    () async {
      SharedPreferences.setMockInitialValues({AutoDownloadUpdates.key: true});
      final c = _container();
      final changes = <bool>[];
      c.listen(
        autoDownloadAllowedProvider,
        (_, allowed) => changes.add(allowed),
      );
      await c.read(autoDownloadUpdatesProvider.notifier).setEnabled(false);
      await c.pump();
      expect(changes, isNot(contains(true)));
      expect(c.read(autoDownloadAllowedProvider), isFalse);
    },
  );

  test(
    'only Wi-Fi and Ethernet permit downloads, including live connection changes',
    () async {
      final network = _Network();
      final c = _container(network: network);
      await c.read(autoDownloadUpdatesProvider.notifier).setEnabled(true);
      expect(c.read(autoDownloadAllowedProvider), isTrue);
      for (final connection in net.ConnectionState.values) {
        network.change(connection);
        expect(
          c.read(autoDownloadAllowedProvider),
          connection == net.ConnectionState.wifi ||
              connection == net.ConnectionState.ethernet,
          reason: connection.name,
        );
      }
    },
  );

  test(
    'SyncPlay preparation, active rooms and reconnection suspend downloads',
    () async {
      final room = _Room();
      final c = _container(room: room);
      await c.read(autoDownloadUpdatesProvider.notifier).setEnabled(true);
      expect(c.read(autoDownloadAllowedProvider), isTrue);
      for (final view in const [
        SyncPlayViewState(busy: true),
        SyncPlayViewState(preparingPlayback: true),
        SyncPlayViewState(
          room: SyncPlayControllerState(status: SyncPlayStatus.joined),
        ),
        SyncPlayViewState(
          room: SyncPlayControllerState(status: SyncPlayStatus.disconnected),
        ),
      ]) {
        room.show(view);
        expect(c.read(autoDownloadAllowedProvider), isFalse);
        room.show(const SyncPlayViewState());
        expect(c.read(autoDownloadAllowedProvider), isTrue);
      }
    },
  );

  test(
    'isolated profiles ignore an existing opt-in and do not change it',
    () async {
      SharedPreferences.setMockInitialValues({AutoDownloadUpdates.key: true});
      JmsTestProfilePolicy.enableRuntimeIsolation();
      addTearDown(JmsTestProfilePolicy.resetRuntimeIsolationForTesting);
      final c = _container();
      await c.read(autoDownloadUpdatesProvider.notifier).setEnabled(false);
      expect(c.read(autoDownloadUpdatesProvider), isFalse);
      expect(c.read(autoDownloadAllowedProvider), isFalse);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          AutoDownloadUpdates.key,
        ),
        isTrue,
      );
    },
  );
}
