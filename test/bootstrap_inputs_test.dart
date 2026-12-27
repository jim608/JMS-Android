import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/bootstrap/app_bootstrap.dart';
import 'package:jms/models/settings/arguments_model.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/src/video_player_helper.g.dart' show NativeVideoActivity;
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/jms_config.dart';
import 'package:jms/util/settings_backup.dart';

class _Paths extends PathProviderPlatform {
  @override
  Future<String> getApplicationDocumentsPath() async => 'qa-fixture-no-documents';
  @override
  Future<String> getApplicationCachePath() async => 'qa-fixture-no-cache';
}

class _Config extends AssetBundle {
  _Config(this.content);
  final String? content;
  @override
  Future<ByteData> load(String key) async {
    if (key != 'config/config.json' || content == null) throw StateError('unavailable');
    return ByteData.sublistView(utf8.encode(content!));
  }
}

void main() {
  test('malformed or missing hosted configuration clears the old origin before login; a valid retry works', () async {
    final valid = _Config(jsonEncode({'baseUrl': 'https://fixture.invalid/entry'}));
    addTearDown(() => JmsConfig.fromJson({}));
    for (final invalid in [null, '[', '{}', '[]', '{"baseUrl":3}']) {
      await loadHostedConfig(valid);
      expect(JmsConfig.baseUrl, 'https://fixture.invalid/entry');
      await loadHostedConfig(_Config(invalid));
      expect(JmsConfig.baseUrl, isNull);
    }
  });

  const profile = MethodChannel('com.jim608.jms/test_profile');
  const leanBack = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.nl_jknaapen_fladder.video.NativeVideoActivity.isLeanBackEnabled',
    NativeVideoActivity.pigeonChannelCodec,
  );

  for (final (native, legacy, bundle) in [
    (false, true, false),
    (false, false, true),
    (true, false, null),
    (false, false, null),
  ]) {
    testWidgets('startup TV mode native=$native legacy=$legacy bundle=$bundle uses a single probe', (tester) async {
      final originalPaths = PathProviderPlatform.instance;
      final oldLeanBack = leanBackMode;
      final oldLowResource = lowResourceDevice;
      PathProviderPlatform.instance = _Paths();
      final messenger = tester.binding.defaultBinaryMessenger;
      const info = MethodChannel('dev.fluttercommunity.plus/device_info');
      messenger.setMockMethodCallHandler(
        info,
        (call) async => {
          'version': {'codename': 'qa', 'incremental': '1', 'previewSdkInt': 0, 'release': '15', 'sdkInt': 35},
          for (final key in [
            'board',
            'bootloader',
            'brand',
            'device',
            'display',
            'fingerprint',
            'hardware',
            'host',
            'id',
            'manufacturer',
            'model',
            'product',
            'tags',
            'type',
          ])
            key: 'fixture',
          'time': 0,
          'isPhysicalDevice': false,
          'freeDiskSize': 0,
          'totalDiskSize': 0,
          'isLowRamDevice': false,
          'physicalRamSize': 2048,
          'availableRamSize': 1024,
        },
      );
      var calls = 0;
      messenger.setMockMethodCallHandler(profile, (call) async => {'testBuild': false, 'root': null});
      messenger.setMockDecodedMessageHandler(leanBack, (_) async {
        calls++;
        return [native];
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(profile, null);
        messenger.setMockMethodCallHandler(info, null);
        messenger.setMockDecodedMessageHandler(leanBack, null);
        PathProviderPlatform.instance = originalPaths;
        leanBackMode = oldLeanBack;
        lowResourceDevice = oldLowResource;
      });
      SharedPreferences.setMockInitialValues({
        SharedKeys.clientSettingsKey: jsonEncode({'forceLeanBackMode': legacy}),
        if (bundle != null)
          SettingsBundleStore.key: jsonEncode({
            'schemaVersion': 1,
            'client': {'forceLeanBackMode': bundle},
            'player': {},
          }),
      });
      PackageInfo.setMockInitialValues(
        appName: 'Test',
        packageName: 'local',
        version: '1',
        buildNumber: '1',
        buildSignature: '',
      );
      final previousFlutter = FlutterError.onError;
      final previousPlatform = PlatformDispatcher.instance.onError;
      final previousLevel = Logger.root.level;
      late AppBootstrapResult result;
      try {
        result = (await tester.runAsync(() => bootstrapApplication([])))!;
      } finally {
        FlutterError.onError = previousFlutter;
        PlatformDispatcher.instance.onError = previousPlatform;
        Logger.root.level = previousLevel;
      }
      addTearDown(result.crashProvider.dispose);
      final expected = native || (bundle ?? legacy);
      expect(result.argumentsModel.leanBackMode, expected);
      expect(result.argumentsModel.htpcMode, expected);
      expect(result.argumentsModel.lowResourceDevice, isTrue);
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(result.sharedPreferences),
          argumentsStateProvider.overrideWith((ref) => result.argumentsModel),
        ],
      );
      addTearDown(container.dispose);
      await container.read(sharedUtilityProvider).loadSettings();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: AdaptiveLayoutBuilder(child: (context) => const SizedBox(key: Key('viewport'))),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(container.read(clientSettingsProvider).forceLeanBackMode, expected);
      expect(calls, 1);
      final controllers = AdaptiveLayout.of(
        tester.element(find.byKey(const Key('viewport'))),
      ).controller.values.toList();
      expect(controllers, isNotEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      for (final controller in controllers) {
        expect(() => controller.addListener(() {}), throwsFlutterError);
      }
    });
  }
}
