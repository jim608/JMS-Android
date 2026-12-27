import 'package:jms/util/low_resource_detection.dart';
import 'package:jms/util/brand.dart';
import 'package:jms/util/jms_edition.dart';
import 'package:jms/util/jms_test_profile_policy.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/settings/arguments_model.dart';
import 'package:jms/bootstrap/windows_test_profile.dart';
import 'package:jms/providers/crash_log_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/src/video_player_helper.g.dart';
import 'package:jms/util/application_info.dart';
import 'package:jms/util/jms_config.dart';
import 'package:jms/util/settings_backup.dart';

bool get isDesktopPlatform {
  if (kIsWeb) return false;
  return [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
  ].contains(defaultTargetPlatform);
}

class AppBootstrapResult {
  const AppBootstrapResult({
    required this.sharedPreferences,
    required this.applicationInfo,
    required this.applicationDirectory,
    required this.argumentsModel,
    required this.crashProvider,
  });

  final SharedPreferences sharedPreferences;
  final ApplicationInfo applicationInfo;
  final Directory applicationDirectory;
  final ArgumentsModel argumentsModel;
  final CrashLogNotifier crashProvider;
}

Future<AppBootstrapResult> bootstrapApplication(List<String> args) async {
  await initializeWindowsTestProfile(
    args,
    testBuild: JmsTestProfilePolicy.buildEnabled || (jmsEarlyEdition && !kIsWeb && Platform.isWindows),
  );

  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        ['JMS / Fladder (DonutWare and contributors)'],
        await rootBundle.loadString('LICENSE'));
    yield LicenseEntryWithLineBreaks(['Noto Sans CJK TC'],
        await rootBundle.loadString('assets/subtitle_fonts/OFL.txt'));
    yield LicenseEntryWithLineBreaks(['Noto Sans TC (interface)'],
        await rootBundle.loadString('assets/fonts/notosanstc/OFL.txt'));
    yield LicenseEntryWithLineBreaks(['JMS Android native components'],
        await rootBundle.loadString('assets/licenses/JMS_NATIVE_NOTICES.txt'));
  });
  final crashProvider = CrashLogNotifier();

  // These reads are independent, but must run after profile isolation. The
  // hosted configuration is needed by login, not by the platform probes.
  final (sharedPreferences, leanBack, lowResourceDevice, packageInfo, applicationDirectory, windowArguments, _) = await (
    SharedPreferences.getInstance(),
    resolveLeanBackEnabled(),
    resolveLowResourceDevice(),
    PackageInfo.fromPlatform(),
    kIsWeb ? Future.value(Directory('')) : getApplicationDocumentsDirectory(),
    isDesktopPlatform ? _resolveWindowArguments() : Future.value(''),
    kIsWeb ? loadHostedConfig(rootBundle) : Future<void>.value(),
  ).wait;
  final leanBackEnabled = leanBack || _storedLeanBackMode(sharedPreferences);

  final applicationInfo = ApplicationInfo(
    name: Brand.name,
    version: packageInfo.version,
    buildNumber: packageInfo.buildNumber,
    platform: defaultTargetPlatform,
  );

  final argumentsModel = ArgumentsModel.fromArguments(
    args,
    windowArguments,
    leanBackEnabled,
    lowResourceDetected: lowResourceDevice,
  );

  return AppBootstrapResult(
    sharedPreferences: sharedPreferences,
    applicationInfo: applicationInfo,
    applicationDirectory: applicationDirectory,
    argumentsModel: argumentsModel,
    crashProvider: crashProvider,
  );
}

Future<void> loadHostedConfig(AssetBundle assets) async {
  try {
    final source = await assets.loadString('config/config.json');
    JmsConfig.fromJson(jsonDecode(source) as Map<String, dynamic>);
  } catch (_) {
    // The login page can still use its same-origin entry or offer a retry.
    JmsConfig.fromJson({});
  }
}

Future<bool> resolveLeanBackEnabled() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }

  try {
    return await NativeVideoActivity().isLeanBackEnabled();
  } catch (e) {
    print('Leanback detection failed (non-TV Android device): $e');
    return false;
  }
}

bool _storedLeanBackMode(SharedPreferences sharedPreferences) {
  try {
    final clientSettings = SettingsBundleStore(sharedPreferences).section('client') ??
        jsonDecode(sharedPreferences.getString(SharedKeys.clientSettingsKey) ?? '{}');
    return clientSettings['forceLeanBackMode'] == true;
  } catch (_) {
    return false;
  }
}

Future<String> _resolveWindowArguments() async {
  try {
    final windowController = await WindowController.fromCurrentEngine();
    return windowController.arguments;
  } catch (e) {
    print('Window arguments resolution failed: $e');
    return '';
  }
}
