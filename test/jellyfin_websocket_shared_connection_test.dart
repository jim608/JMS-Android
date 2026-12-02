@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/jellyfin_session_socket_provider.dart';
import 'package:fladder/providers/jellyfin_websocket_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/services/jellyfin_session_socket.dart';
import 'package:fladder/util/application_info.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _User extends User {
  _User(this.account);
  final AccountModel account;

  @override
  AccountModel build() => account;
}

void main() {
  test(
    'library updates and remote input share one physical session socket',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      final firstSocket = Completer<WebSocket>();
      var connectionAttempts = 0;
      server.listen((request) async {
        connectionAttempts++;
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        socket.listen((_) {});
        if (!firstSocket.isCompleted) firstSocket.complete(socket);
      });
      addTearDown(() async {
        await Future.wait(sockets.map((socket) => socket.close()));
        await server.close(force: true);
      });
      final address = '127.0.0.1:${server.port}';
      final account = AccountModel(
        name: 'Synthetic',
        id: 'first',
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel(
          token: 'synthetic',
          deviceId: 'demo',
          url: 'http://$address/jellyfin',
        ),
      );
      final uri = Uri.parse(
        'ws://$address/jellyfin/socket?ApiKey=synthetic&deviceId=demo',
      );
      final remote = Provider<JellyfinSessionSocket>(
        (ref) => jellyfinSessionSocketFactoryForAccount(
          ref,
          account,
          isCurrent: () => true,
        )(uri),
      );
      final container = ProviderContainer(
        overrides: [
          userProvider.overrideWith(() => _User(account)),
          offlineStateProvider.overrideWithValue(false),
          applicationInfoProvider.overrideWith(
            (ref) => ApplicationInfo(
              name: 'JMS',
              version: '0.0.0',
              buildNumber: '0',
              platform: TargetPlatform.windows,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final connected = Completer<void>();
      var userData = Completer<String?>();
      container.listen(jellyfinWebSocketConnectedProvider, (_, value) {
        if (value && !connected.isCompleted) connected.complete();
      });
      container.listen(jellyfinWebSocketProvider, (_, next) {
        final value = next.asData?.value;
        if (value is JellyfinUserDataChanged && !userData.isCompleted) {
          userData.complete(value.userId);
        }
      });
      const deadline = Duration(seconds: 3);
      await connected.future.timeout(deadline);
      final socket = await firstSocket.future.timeout(deadline);
      final receiver = container.read(remote);
      addTearDown(receiver.close);
      await receiver.ready.timeout(deadline);
      expect(connectionAttempts, 1);

      const message =
          '{"MessageType":"UserDataChanged",'
          '"Data":{"UserId":"first","UserDataList":[]}}';
      final receiverMessage = receiver.messages.first;
      socket.add(message);
      expect(await receiverMessage.timeout(deadline), message);
      expect(await userData.future.timeout(deadline), 'first');

      await receiver.close();
      userData = Completer<String?>();
      socket.add(message.replaceFirst('first', 'second'));
      expect(await userData.future.timeout(deadline), 'second');
      expect(connectionAttempts, 1);
    },
  );
}
