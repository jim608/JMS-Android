import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jms/services/playback/native_settings_sync.dart';
import 'package:jms/src/video_player_helper.g.dart' as pigeon;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  void resume() {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }

  testWidgets(
    'repeated initializations and unchanged resumes do not resend Android settings',
    (tester) async {
      final sent = <pigeon.SubtitleSettings>[];
      final sync = NativeSettingsSync<pigeon.SubtitleSettings>(
        (value) async => sent.add(value),
      );
      addTearDown(sync.dispose);
      pigeon.SubtitleSettings snapshot(double fontSize) =>
          pigeon.SubtitleSettings(
            fontSize: fontSize,
            fontWeight: 400,
            verticalOffset: 8.0,
            color: 0xff000000,
            outlineColor: 0xffffffff,
            outlineSize: 2.0,
            backgroundColor: 0xff000000,
            shadow: 1.0,
          );
      for (var i = 0; i < 100; i++) {
        sync.submit(snapshot(16));
      }
      await tester.pump();
      sync.submit(snapshot(16));
      resume();
      await tester.pump();
      expect(sent.map((s) => s.fontSize), [16]);
      sync.submit(snapshot(18));
      await tester.pump();
      expect(sent.map((s) => s.fontSize), [16, 18]);
    },
  );

  testWidgets(
    'during one write keep only the latest change, including a change back',
    (tester) async {
      final sent = <int>[];
      final ready = Completer<void>();
      final sync = NativeSettingsSync<int>((value) async {
        sent.add(value);
        if (value == 2) await ready.future;
      });
      addTearDown(sync.dispose);
      sync.submit(1);
      await tester.pump();
      sync.submit(2);
      sync.submit(3);
      sync.submit(4);
      sync.submit(1);
      await tester.pump();
      expect(sent, [1, 2]);
      ready.complete();
      await tester.pump();
      expect(sent, [1, 2, 1]);
    },
  );

  for (final missing in [
    MissingPluginException(),
    PlatformException(code: 'channel-error'),
  ]) {
    testWidgets(
      'background engine retains only the newest setting after ${missing.runtimeType}',
      (tester) async {
        final sent = <String>[];
        final sync = NativeSettingsSync<String>((value) async {
          sent.add(value);
          if (sent.length == 1) throw missing;
        });
        addTearDown(sync.dispose);
        sync.submit('prompt');
        await tester.pump();
        sync.submit('auto');
        sync.submit('off');
        await tester.pump(const Duration(minutes: 5));
        expect(sent, ['prompt']);
        resume();
        await tester.pump();
        resume();
        await tester.pump();
        expect(sent, ['prompt', 'off']);
      },
    );
  }

  testWidgets(
    'attachment during a failing write retries once even if no more settings change',
    (tester) async {
      final ready = Completer<void>();
      final sent = <int>[];
      final sync = NativeSettingsSync<int>((value) async {
        sent.add(value);
        if (sent.length == 1) await ready.future;
      });
      addTearDown(sync.dispose);
      sync.submit(1);
      resume();
      ready.completeError(PlatformException(code: 'channel-error'));
      await tester.pump();
      expect(sent, [1, 1]);
    },
  );

  testWidgets(
    'disposing ignores in-flight failures and cancels pending settings and listeners',
    (tester) async {
      final ready = Completer<void>();
      final sent = <int>[];
      final sync = NativeSettingsSync<int>((value) async {
        sent.add(value);
        await ready.future;
      });
      sync.submit(1);
      sync.submit(2);
      sync.dispose();
      ready.completeError(MissingPluginException());
      await tester.pump();
      resume();
      sync.submit(3);
      await tester.pump();
      expect(sent, [1]);
    },
  );

  testWidgets(
    'reports unexpected platform errors without spinning or blocking later changes',
    (tester) async {
      final error = PlatformException(code: 'invalid-settings');
      final sent = <int>[];
      final sync = NativeSettingsSync<int>((value) async {
        sent.add(value);
        if (value == 1) throw error;
      });
      addTearDown(sync.dispose);
      sync.submit(1);
      await tester.pump();
      expect(tester.takeException(), same(error));
      resume();
      await tester.pump();
      expect(sent, [1]);
      sync.submit(2);
      await tester.pump();
      expect(sent, [1, 2]);
    },
  );
}
