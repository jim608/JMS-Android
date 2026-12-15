import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/models/settings/arguments_model.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/playback_orientation_provider.dart';
import 'package:jms/src/video_player_helper.g.dart' show NativeVideoActivity;
import 'package:jms/widgets/pip_lifecycle_controller.dart';
import 'package:jms/wrappers/players/native_player.dart';

void main() {
  const portrait = ['DeviceOrientation.portraitUp'];
  const system = <String>[];

  final requests = <List<String>>[];

  Future<ProviderContainer> launch(
    WidgetTester tester, {
    Size pixels = const Size(2560, 1182),
    double density = 3,
    Size? display,
    bool tv = false,
    bool htpc = false,
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    requests.clear();
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = density;
    tester.view.display.size = display ?? pixels;
    addTearDown(tester.view.display.resetSize);
    tester.view.physicalSize = pixels;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        requests.add(List<String>.from(call.arguments as List));
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final container = ProviderContainer(
      overrides: [argumentsStateProvider.overrideWith((ref) => ArgumentsModel(leanBackMode: tv, htpcMode: htpc))],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PipLifecycleController(child: SizedBox()),
      ),
    );
    debugDefaultTargetPlatformOverride = null;
    return container;
  }

  testWidgets('a landscape phone launches upright and releases to Android after portrait layout', (tester) async {
    await launch(tester);
    expect(requests, [portrait]);
    await tester.pump();
    expect(requests, [portrait]);
    tester.view.physicalSize = const Size(1182, 2560);
    await tester.pump();
    expect(requests, [portrait, system]);
    tester.view.physicalSize = const Size(2560, 1182);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(requests, [portrait, system]);
  });

  testWidgets('an upright launch also returns control to the system', (tester) async {
    await launch(tester, pixels: const Size(1182, 2560));
    await tester.pump();
    expect(requests, [portrait, system]);
  });

  testWidgets('an ignored rotation request cannot leave an orientation lock behind', (tester) async {
    await launch(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(requests, [portrait, system]);
    tester.view.physicalSize = const Size(1182, 2560);
    await tester.pump();
    expect(requests, [portrait, system]);
  });

  testWidgets('a player replacing another before disposal retains its own rotation', (tester) async {
    final app = await launch(tester);
    final orientation = app.read(playbackOrientationProvider);
    final old = Object();
    final current = Object();
    orientation.enter(old, {DeviceOrientation.landscapeLeft});
    tester.view.physicalSize = const Size(1182, 2560);
    orientation.enter(current, {DeviceOrientation.landscapeRight});
    orientation.update(old, {DeviceOrientation.portraitDown});
    orientation.exit(old);
    await tester.pump(const Duration(seconds: 3));
    expect(requests, [
      portrait,
      ['DeviceOrientation.landscapeLeft'],
      ['DeviceOrientation.landscapeRight'],
    ]);
    orientation.exit(current);
    await tester.pump();
    expect(requests.skip(3), [portrait, system]);
  });

  testWidgets('fullscreen playback wins over a queued unlock, exiting upright releases to the system', (tester) async {
    final app = await launch(tester);
    final orientation = app.read(playbackOrientationProvider);
    final player = Object();
    tester.view.physicalSize = const Size(1182, 2560);
    orientation.enter(player, null);
    await tester.pump();
    expect(requests.last, hasLength(4));
    orientation.update(player, {DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight});
    await tester.pump();
    expect(requests.last, ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);
    orientation.exit(player);
    await tester.pump();
    expect(requests.skip(3), [portrait, system]);
  });

  testWidgets('exiting the separate Android player starts a new one-shot request', (tester) async {
    final app = await launch(tester, pixels: const Size(1182, 2560));
    await tester.pump();
    requests.clear();
    tester.view.physicalSize = const Size(2560, 1182);
    app.read(playbackOrientationProvider).nativePlayerClosed();
    await tester.pump();
    expect(requests, [portrait]);
    tester.view.physicalSize = const Size(1182, 2560);
    await tester.pump();
    expect(requests, [portrait, system]);
  });

  testWidgets('closing the player while in PiP does not force portrait', (tester) async {
    final app = await launch(tester);
    final orientation = app.read(playbackOrientationProvider);
    final player = Object();
    orientation.enter(player, {DeviceOrientation.landscapeRight});
    requests.clear();
    orientation.setPip(true);
    orientation.exit(player);
    orientation.nativePlayerClosed();
    orientation.setPip(false);
    await tester.pump(const Duration(seconds: 3));
    expect(requests, [system]);
  });

  for (final device in ['tablet', 'split tablet', 'television', 'htpc', 'ios']) {
    testWidgets('$device does not inherit the phone launch or native exit policy', (tester) async {
      final app = await launch(
        tester,
        pixels: device == 'tablet' ? const Size(2400, 1800) : const Size(2560, 1182),
        display: device == 'split tablet' ? const Size(3200, 2400) : null,
        tv: device == 'television',
        htpc: device == 'htpc',
        platform: device == 'ios' ? TargetPlatform.iOS : TargetPlatform.android,
      );
      app.read(playbackOrientationProvider).nativePlayerClosed();
      await tester.pump(const Duration(seconds: 3));
      expect(requests, isEmpty);
    });
  }

  testWidgets('a failed native launch does not count as exiting a video', (tester) async {
    await launch(tester, pixels: const Size(1182, 2560));
    await tester.pump();
    requests.clear();
    const channel = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.nl_jknaapen_fladder.video.NativeVideoActivity.launchActivity',
      NativeVideoActivity.pigeonChannelCodec,
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler(channel, (_) async => ['activity-error', 'Could not start', null]);
    addTearDown(() => messenger.setMockDecodedMessageHandler(channel, null));
    final context = tester.element(find.byType(PipLifecycleController));
    await expectLater(NativePlayer().open(context), throwsA(isA<PlatformException>()));
    await tester.pump();
    expect(nativeActivityStarted, isFalse);
    expect(requests, isEmpty);
  });
}
