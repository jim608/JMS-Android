import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/util/update_checker.dart';
import 'package:jms/util/update_controller.dart';

import 'jms_update_flow_test.dart' show FlowBridge, FlowChecker, flowRelease;
import 'jms_update_test.dart' show manifest;

class _Bridge extends FlowBridge {
  int automaticDownloads = 0;
  int automaticCancellations = 0;
  Completer<void>? cancelling;

  @override
  Future<void> downloadAutomatic(ReleaseInfo release) {
    automaticDownloads++;
    return super.download(release);
  }

  @override
  Future<void> cancelAutomatic() async {
    automaticCancellations++;
    await super.cancel();
    await cancelling?.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Bridge bridge;
  late FlowChecker checker;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    bridge = _Bridge();
    checker = FlowChecker(
      UpdateCheckResult(UpdateStatus.available, flowRelease()),
    );
  });

  Future<UpdateController> create({
    bool isolated = false,
    bool optIn = true,
  }) async {
    final controller = UpdateController(
      checker: checker,
      bridge: bridge,
      disabledForTestProfile: isolated,
    );
    addTearDown(controller.dispose);
    controller.setAutoDownloadAllowed(optIn);
    await controller.initialize();
    return controller;
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test(
    'default off; opt-in reuses current release without an extra network check',
    () async {
      final c = await create(optIn: false);
      await c.check(manual: false);
      expect(bridge.downloads, 0);
      c.setAutoDownloadAllowed(true);
      await settle();
      expect(bridge.automaticDownloads, 1);
      expect(checker.checks, 1);
      expect(c.hasVerifiedDownload, isTrue);
      expect(c.status, UpdateStatus.downloaded);
      c.setAutoDownloadAllowed(false);
      c.setAutoDownloadAllowed(true);
      await c.check();
      expect(bridge.downloads, 1);
      expect(bridge.installs, 0);
    },
  );

  test(
    'automatic checks off prevent even manual check from silently downloading',
    () async {
      SharedPreferences.setMockInitialValues({'jms.update.auto': false});
      final c = await create();
      await c.check();
      expect(bridge.downloads, 0);
      await c.setAutomatic(true);
      await settle();
      expect(bridge.automaticDownloads, 1);
      expect(c.hasVerifiedDownload, isTrue);
      expect(bridge.installs, 0);
    },
  );

  test('requires an eligible release and no pending installer', () async {
    SharedPreferences.setMockInitialValues({'jms.update.pending': 2006});
    final c = await create();
    await c.check();
    expect(bridge.downloads, 0);
    await (await SharedPreferences.getInstance()).remove('jms.update.pending');
    checker.result = UpdateCheckResult(
      UpdateStatus.available,
      flowRelease(repository: 'invalid/repository'),
    );
    await c.check();
    checker.result = const UpdateCheckResult(UpdateStatus.network);
    await c.check();
    expect(bridge.downloads, 0);
    expect(bridge.installs, 0);
  });

  test('isolated profiles never check, download or install', () async {
    final c = await create(isolated: true);
    await c.check();
    await c.setAutomatic(true);
    expect(checker.checks, 0);
    expect(bridge.downloads, 0);
    expect(bridge.installs, 0);
  });

  for (final action in ['skip', 'later', 'cancel', 'error']) {
    test(
      '$action suppresses automatic retries for the same version but manual download still works',
      () async {
        final c = await create(optIn: false);
        await c.check();
        if (action == 'skip') await c.skip();
        if (action == 'later') c.later();
        if (action == 'cancel') bridge.transfer = Completer<void>();
        if (action == 'error') bridge.downloadFailure = 'signature';
        c.setAutoDownloadAllowed(true);
        if (action == 'cancel') await c.cancel();
        await settle();
        final expected = {'cancel', 'error'}.contains(action) ? 1 : 0;
        expect(bridge.automaticDownloads, expected);
        bridge.transfer = null;
        bridge.downloadFailure = null;
        c.setAutoDownloadAllowed(false);
        c.setAutoDownloadAllowed(true);
        await c.check();
        await settle();
        expect(bridge.downloads, expected);
        expect(c.hasVerifiedDownload, isFalse);
        await c.download();
        expect(c.hasVerifiedDownload, isTrue);
        expect(bridge.downloads, expected + 1);
        expect(bridge.installs, 0);
      },
    );
  }

  test(
    'remembered skipped version stays manual-only; a newer release remains eligible',
    () async {
      SharedPreferences.setMockInitialValues({'jms.update.skipped': 2006});
      final c = await create();
      await c.check(manual: false);
      await c.check();
      expect(bridge.downloads, 0);
      checker.result = UpdateCheckResult(
        UpdateStatus.available,
        flowRelease(metadata: manifest(code: 2007)),
      );
      await c.check();
      await settle();
      expect(bridge.automaticDownloads, 1);
      expect(c.hasVerifiedDownload, isTrue);
    },
  );

  for (final cause in ['policy', 'playback', 'foreground', 'automatic']) {
    test(
      '$cause revocation cancels only the auto transfer, then resumes after idle',
      () async {
        bridge.transfer = Completer<void>();
        bridge.cancelling = Completer<void>();
        final c = await create();
        await c.check(manual: false);
        expect(bridge.automaticDownloads, 1);
        expect(c.busy, isTrue);
        if (cause == 'policy') c.setAutoDownloadAllowed(false);
        if (cause == 'playback') c.setPlayback(true);
        if (cause == 'foreground') {
          c.didChangeAppLifecycleState(AppLifecycleState.paused);
        }
        if (cause == 'automatic') await c.setAutomatic(false);
        await settle();
        expect(bridge.automaticCancellations, 1);
        expect(c.hasVerifiedDownload, isFalse);
        bridge.transfer = null;
        c.setAutoDownloadAllowed(true);
        c.setPlayback(false);
        c.didChangeAppLifecycleState(AppLifecycleState.resumed);
        if (!c.automatic) await c.setAutomatic(true);
        expect(
          bridge.downloads,
          1,
          reason: 'cannot overlap a pending cancellation',
        );
        bridge.cancelling!.complete();
        await settle();
        expect(bridge.automaticDownloads, 2);
        expect(c.hasVerifiedDownload, isTrue);
        expect(bridge.installs, 0);
      },
    );
  }

  test(
    'manual Android transfer still survives background, opt-out and checks disabled',
    () async {
      bridge.transfer = Completer<void>();
      final c = await create(optIn: false);
      await c.check();
      final operation = c.download();
      c.setAutoDownloadAllowed(true);
      c.didChangeAppLifecycleState(AppLifecycleState.paused);
      c.setAutoDownloadAllowed(false);
      await c.setAutomatic(false);
      expect(bridge.cancellations, 0);
      bridge.transfer!.complete();
      await operation;
      expect(c.hasVerifiedDownload, isTrue);
      expect(bridge.automaticDownloads, 0);
      expect(bridge.installs, 0);
    },
  );

  test(
    'Android uses independent automatic actions without accepting feed policy fields',
    () async {
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidUpdateBridge.channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidUpdateBridge.channel,
          null,
        ),
      );
      final native = AndroidUpdateBridge();
      await native.downloadAutomatic(flowRelease());
      await native.cancelAutomatic();
      await native.download(flowRelease());
      await native.cancel();
      expect(calls, [
        'downloadAutomatic',
        'cancelAutomatic',
        'download',
        'cancel',
      ]);
    },
  );
}
