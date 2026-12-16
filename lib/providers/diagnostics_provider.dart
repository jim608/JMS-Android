import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/shared_provider.dart';
import 'package:jms/util/app_diagnostics.dart';
import 'package:jms/util/application_info.dart';
import 'package:jms/util/build_info.dart';
import 'package:jms/util/diagnostic_event.dart';
import 'package:jms/util/handheld_session.dart';
import 'package:jms/util/jms_config.dart';
import 'package:jms/util/jms_test_profile_policy.dart';

// Only the running application wires the sink. Isolated players and tests
// never bootstrap a network client or read preferences just to emit an event.
final diagnosticSinkProvider = Provider<DiagnosticSink?>((ref) => null);

DiagnosticDevice _device() {
  if (kIsWeb) return DiagnosticDevice.web;
  if (const bool.fromEnvironment('JMS_ANDROID_TV')) return DiagnosticDevice.tv;
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
    case TargetPlatform.iOS:
      final view = PlatformDispatcher.instance.implicitView;
      if (view == null || view.physicalSize.isEmpty) {
        return DiagnosticDevice.unknown;
      }
      return view.physicalSize.shortestSide / view.devicePixelRatio >= 600
          ? DiagnosticDevice.tablet
          : DiagnosticDevice.phone;
    case TargetPlatform.linux:
      return automaticSteamDeckGamingMode
          ? DiagnosticDevice.handheld
          : DiagnosticDevice.desktop;
    case TargetPlatform.macOS:
    case TargetPlatform.windows:
      return DiagnosticDevice.desktop;
    default:
      return DiagnosticDevice.unknown;
  }
}

final diagnosticsProvider = ChangeNotifierProvider<DiagnosticsSettings>((ref) {
  final info = ref.read(applicationInfoProvider);
  return DiagnosticsSettings(
    preferences: ref.read(sharedPreferencesProvider),
    version: info.version,
    device: _device(),
    buildId: JmsBuildInfo.id,
    platform: kIsWeb
        ? 'web'
        : switch (defaultTargetPlatform) {
            TargetPlatform.android => 'android',
            TargetPlatform.windows => 'windows',
            TargetPlatform.linux => 'linux',
            TargetPlatform.iOS => 'ios',
            TargetPlatform.macOS => 'macos',
            TargetPlatform.fuchsia => 'unsupported',
          },
    configuredEndpoint: kIsWeb ? JmsConfig.diagnosticsEndpoint : null,
    webOrigin: kIsWeb ? Uri.base : null,
  );
});

class DiagnosticsSettings extends ChangeNotifier implements DiagnosticSink {
  DiagnosticsSettings({
    required this.preferences,
    required this.version,
    required this.buildId,
    required this.platform,
    this.device = DiagnosticDevice.unknown,
    this.configuredEndpoint,
    this.webOrigin,
    this.clientFactory,
    bool disabledForTestProfile = false,
  }) : disabledForTestProfile =
           JmsTestProfilePolicy.enabled || disabledForTestProfile {
    if (this.disabledForTestProfile) {
      _awaitingActivation = true;
      return;
    }
    // Native server/account state is loaded later. A legacy global consent must
    // not install hooks or send a report before that scope is known.
    _awaitingActivation = platform != 'web';
    _enabled =
        !_awaitingActivation &&
        (preferences.getBool(consentKey) ?? false) &&
        _receiverMatchesConsent(allowLegacy: true);
    _start();
  }

  static const consentKey = 'jms.diagnostics.consent.v1';
  static const endpointKey = 'jms.diagnostics.endpoint.v1';
  static const _activeScopeKey = 'jms.diagnostics.active-scope.v1';
  static const _migrationKey = 'jms.diagnostics.legacy-manual-migrated.v1';
  static const _legacyScope = 'legacy';
  static const _buildEndpoint = String.fromEnvironment(
    'JMS_DIAGNOSTICS_ENDPOINT',
  );
  static const _sourceCommit = String.fromEnvironment('JMS_SOURCE_COMMIT');
  final SharedPreferences preferences;
  final String version;
  final String buildId;
  final String platform;
  final DiagnosticDevice device;
  final String? configuredEndpoint;
  final Uri? webOrigin;
  final bool disabledForTestProfile;
  @visibleForTesting
  final http.Client Function()? clientFactory;
  bool _enabled = false;
  bool _awaitingActivation = false;
  bool _activated = false;
  bool _disposed = false;
  int _generation = 0;
  String? _serverScope;
  String? _providedEndpoint;
  final _budget = DiagnosticBudget();
  AppDiagnostics? _reporter;
  DiagnosticsHooks? _hooks;

  static String _scopePrefix(String? scope) => scope == null
      ? _legacyScope
      : 'jms.diagnostics.server.v1.${sha256.convert(utf8.encode(scope))}';
  String get _prefix => _scopePrefix(_serverScope);
  String get _consentKey =>
      _serverScope == null ? consentKey : '$_prefix.consent';
  String get _endpointKey =>
      _serverScope == null ? endpointKey : '$_prefix.endpoint';
  String get _consentReceiverKey => _serverScope == null
      ? 'jms.diagnostics.consent-receiver.v1'
      : '$_prefix.consent-receiver';

  String get _extendedKey => 'jms.diagnostics.extended.v2.$_prefix';
  bool get enabled => _enabled;
  @override
  int get generation => _generation;
  @override
  bool get extendedEnabled =>
      enabled && configured && _reporter?.extended == true;

  @override
  void record(DiagnosticEvent event) {
    if (!extendedEnabled) return;
    _reporter!.markAction(event.action);
    unawaited(_reporter!.report(event));
  }

  @override
  void markAction(DiagnosticAction action) {
    if (extendedEnabled) _reporter!.markAction(action);
  }

  int _pageRevision = 0;
  int get pageRevision => _pageRevision;
  DiagnosticPage get activePage => _reporter?.page ?? DiagnosticPage.other;

  void enterPage(DiagnosticPage page, DiagnosticAction action) {
    if (!extendedEnabled) return;
    _pageRevision++;
    _hooks?.changePage(page);
    markAction(action);
  }

  String? get activeServerScope => _serverScope;
  bool get serverProvided =>
      !disabledForTestProfile &&
      _serverScope != null &&
      (preferences.getString(_endpointKey)?.isNotEmpty != true) &&
      _providedEndpoint != null;
  String get endpointValue {
    if (disabledForTestProfile) return '';
    final manual = preferences.getString(_endpointKey);
    if (manual != null && manual.isNotEmpty) return manual;
    if (_serverScope != null) return _providedEndpoint ?? '';
    return manual ?? configuredEndpoint ?? _buildEndpoint;
  }

  Uri? get endpoint => diagnosticEndpoint(endpointValue, webOrigin: webOrigin);
  bool get configured =>
      !disabledForTestProfile &&
      !_awaitingActivation &&
      (_reporter?.configured ?? false);

  bool _receiverMatchesConsent({bool allowLegacy = false}) {
    final receiver = endpoint?.toString();
    if (receiver == null) return false;
    final accepted = preferences.getString(_consentReceiverKey);
    return receiver == accepted || (allowLegacy && accepted == null);
  }

  /// Select only this server/account's receiver. Discovery never grants consent.
  /// An unchanged persisted scope may resume its explicitly accepted receiver;
  /// changing scope or receiver revokes both the old and selected consent.
  Future<bool> activateServer(
    String? serverScope,
    String? providedEndpoint,
  ) async {
    if (disabledForTestProfile) return false;
    final trimmed = serverScope?.trim();
    final scope = trimmed == null || trimmed.isEmpty ? null : trimmed;
    final provided = diagnosticEndpoint(
      providedEndpoint,
      webOrigin: webOrigin,
    )?.toString();
    final prefix = _scopePrefix(scope);
    final previousPrefix = _activated
        ? _prefix
        : preferences.getString(_activeScopeKey) ?? _legacyScope;
    final previousReceiver = _activated ? endpoint?.toString() : null;
    if (_disposed) return false;
    if (_activated &&
        !_awaitingActivation &&
        scope == _serverScope &&
        provided == _providedEndpoint) {
      return true;
    }
    final oldConsentKey = previousPrefix == _legacyScope
        ? consentKey
        : '$previousPrefix.consent';
    final initialActivation = !_activated;
    final generation = ++_generation;
    _stopReporting();
    _awaitingActivation = true;
    _serverScope = scope;
    _providedEndpoint = provided;
    _activated = true;
    final targetEndpointKey = _endpointKey;
    final targetConsentKey = _consentKey;
    notifyListeners();
    try {
      // Keep the legacy value intact. Only the first server can adopt it, and
      // consent is deliberately not migrated along with an endpoint.
      var migrated = false;
      if (scope != null && preferences.getBool(_migrationKey) != true) {
        final legacy = preferences.getString(endpointKey);
        if (!preferences.containsKey(targetEndpointKey) &&
            legacy != null &&
            legacy.isNotEmpty &&
            diagnosticEndpoint(legacy, webOrigin: webOrigin) != null) {
          if (!await preferences.setString(targetEndpointKey, legacy)) {
            return false;
          }
          migrated = true;
        }
        if (_disposed || generation != _generation) return false;
        if (!await preferences.setBool(_migrationKey, true)) return false;
      }
      if (_disposed || generation != _generation) return false;
      final sameScope = previousPrefix == prefix;
      final sameReceiver = initialActivation
          ? _receiverMatchesConsent(allowLegacy: scope == null)
          : previousReceiver == endpoint?.toString();
      final resume = sameScope && sameReceiver && !migrated;
      if (!resume) {
        if (!await preferences.setBool(oldConsentKey, false)) return false;
        if (_disposed || generation != _generation) return false;
        if (!await preferences.remove(
          'jms.diagnostics.extended.v2.$previousPrefix',
        )) {
          return false;
        }
        if (_disposed || generation != _generation) return false;
        if (!await preferences.remove(_extendedKey)) return false;
        if (_disposed || generation != _generation) return false;
        if (!await preferences.setBool(targetConsentKey, false)) return false;
      }
      if (_disposed || generation != _generation) return false;
      if (!await preferences.setString(_activeScopeKey, prefix)) return false;
      if (_disposed || generation != _generation) return false;
      _awaitingActivation = false;
      _enabled = resume && (preferences.getBool(_consentKey) ?? false);
      _start();
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setEnabled(bool value, {bool extended = false}) async {
    if (disabledForTestProfile) return false;
    if (_disposed || (value && !configured)) return false;
    final generation = ++_generation;
    final consent = _consentKey;
    final extendedKey = _extendedKey;
    final receiverKey = _consentReceiverKey;
    final receiver = endpoint?.toString();
    _stopReporting();
    notifyListeners();
    try {
      // Disable persistently before changing scope-specific preferences. An
      // interrupted settings save must never turn a basic grant into v2.
      if (!await preferences.setBool(consent, false)) return false;
      if (_disposed || generation != _generation) return false;
      // New fields need their own affirmative consent. Never infer it from
      // a v1 preference or from an earlier server/receiver.
      if (!await preferences.remove(extendedKey)) return false;
      if (_disposed || generation != _generation) return false;
      if (value && !await preferences.setString(receiverKey, receiver!)) {
        return false;
      }
      if (_disposed || generation != _generation) return false;
      if (value && extended) {
        if (!await preferences.setString(extendedKey, receiver!)) return false;
        if (_disposed || generation != _generation) return false;
      }
      if (value && !await preferences.setBool(consent, true)) {
        if (!_disposed && generation == _generation) {
          await preferences.setBool(consent, false);
        }
        return false;
      }
      if (_disposed || generation != _generation) return false;
    } catch (_) {
      // SharedPreferences updates its memory cache before awaiting the store.
      if (!_disposed && generation == _generation) {
        try {
          await preferences.setBool(consent, false);
        } catch (_) {
          // Reporting remains stopped even when persistence is unavailable.
        }
      }
      return false;
    }
    _enabled = value;
    _reporter?.extended = value && extended;
    _reporter?.enabled = value;
    if (value && extended) _reporter?.page = DiagnosticPage.settings;
    if (value) _hooks?.start();
    notifyListeners();
    return true;
  }

  Future<bool> setEndpoint(String value) async {
    if (disabledForTestProfile) return false;
    final normalized = value.trim();
    if (_disposed ||
        (normalized.isNotEmpty &&
            diagnosticEndpoint(normalized, webOrigin: webOrigin) == null)) {
      return false;
    }
    final generation = ++_generation;
    final endpointPreference = _endpointKey;
    final consent = _consentKey;
    final wasAwaitingActivation = _awaitingActivation;
    _awaitingActivation = true;
    _stopReporting();
    notifyListeners();
    try {
      if (!await preferences.setBool(consent, false)) return false;
      if (_disposed || generation != _generation) return false;
      if (!await preferences.remove(_extendedKey)) return false;
      if (_disposed || generation != _generation) return false;
      if (!await preferences.setString(endpointPreference, normalized)) {
        return false;
      }
      if (_disposed || generation != _generation) return false;
    } catch (_) {
      return false;
    }
    _awaitingActivation = wasAwaitingActivation;
    _start();
    notifyListeners();
    return true;
  }

  void _stopReporting() {
    _enabled = false;
    _hooks?.stop();
    _reporter?.enabled = false;
  }

  void _start() {
    if (disabledForTestProfile) return;
    _hooks?.stop();
    _reporter?.dispose();
    _reporter =
        AppDiagnostics(
            endpoint: endpoint,
            platform: platform,
            version: version,
            buildId: buildId,
            sourceCommit: _sourceCommit,
            clientFactory: clientFactory,
            budget: _budget,
          )
          ..device = device
          ..extended =
              enabled &&
              endpoint != null &&
              preferences.getString(_extendedKey) == endpoint.toString()
          ..enabled = enabled;
    _hooks = DiagnosticsHooks(_reporter!);
    if (enabled && configured) _hooks!.start();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _stopReporting();
    _reporter?.dispose();
    super.dispose();
  }
}

DiagnosticError classifyDiagnosticError(Object error) => switch (error) {
  TimeoutException() => DiagnosticError.timeout,
  http.ClientException() => DiagnosticError.network,
  FormatException() => DiagnosticError.format,
  StateError() => DiagnosticError.state,
  RangeError() => DiagnosticError.range,
  ArgumentError() => DiagnosticError.argument,
  TypeError() => DiagnosticError.type,
  PlatformException() => DiagnosticError.platform,
  AssertionError() => DiagnosticError.assertion,
  _ => DiagnosticError.other,
};

/// Hooks augment the local crash recorder. They never consume its error details
/// or change whether an unhandled platform error was handled.
class DiagnosticsHooks with WidgetsBindingObserver {
  DiagnosticsHooks(this.reporter, {DateTime Function()? now})
    : _now = now ?? DateTime.now {
    _flutterHandler = (details) {
      unawaited(
        reporter.runtimeError(
          DiagnosticCategory.flutterFramework,
          error: classifyDiagnosticError(details.exception),
        ),
      );
      _previousFlutter?.call(details);
    };
    _platformHandler = (error, stack) {
      unawaited(
        reporter.runtimeError(
          DiagnosticCategory.unhandledAsync,
          error: classifyDiagnosticError(error),
        ),
      );
      return _previousPlatform?.call(error, stack) ?? false;
    };
  }

  final AppDiagnostics reporter;
  final DateTime Function() _now;
  late final FlutterExceptionHandler _flutterHandler;
  late final ErrorCallback _platformHandler;
  FlutterExceptionHandler? _previousFlutter;
  ErrorCallback? _previousPlatform;
  bool _started = false;
  bool _foreground = true;
  DateTime? _windowStart;
  int _frameCount = 0;
  int _slowFrameCount = 0;
  int _worstFrameMs = 0;
  int _totalDurationMs = 0;
  int? _lastVsync;
  int _activeMicros = 0;
  int _intervals = 0;

  void changePage(DiagnosticPage page) {
    if (reporter.page == page) return;
    if (_started && _foreground && _frameCount > 0) _flush();
    _resetFrames();
    reporter.page = page;
  }

  void start() {
    if (_started ||
        JmsTestProfilePolicy.enabled ||
        reporter.disabledForTestProfile) {
      return;
    }
    _started = true;
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _resetFrames();
    _previousFlutter = FlutterError.onError;
    _previousPlatform = PlatformDispatcher.instance.onError;
    FlutterError.onError = _flutterHandler;
    PlatformDispatcher.instance.onError = _platformHandler;
    SchedulerBinding.instance.addTimingsCallback(recordTimings);
    WidgetsBinding.instance.addObserver(this);
  }

  void stop() {
    if (!_started) return;
    _started = false;
    if (identical(FlutterError.onError, _flutterHandler)) {
      FlutterError.onError = _previousFlutter;
    }
    if (identical(PlatformDispatcher.instance.onError, _platformHandler)) {
      PlatformDispatcher.instance.onError = _previousPlatform;
    }
    SchedulerBinding.instance.removeTimingsCallback(recordTimings);
    WidgetsBinding.instance.removeObserver(this);
    _resetFrames();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _resetFrames();
  }

  void recordTimings(List<FrameTiming> timings) {
    if (!_started || !_foreground) return;
    for (final timing in timings) {
      final duration = timing.totalSpan.inMilliseconds;
      if (duration < 0 || duration > 60000) continue;
      // Only consecutive active frames contribute. A still screen does not
      // mean low FPS, and totalSpan includes pipelined build/raster work.
      if (reporter.extended) {
        final vsync = timing.timestampInMicroseconds(FramePhase.vsyncStart);
        final previous = _lastVsync;
        _lastVsync = vsync;
        if (previous != null &&
            vsync > previous &&
            vsync - previous <= 250000) {
          _activeMicros += vsync - previous;
          _intervals++;
        }
      }
      _windowStart ??= _now();
      _frameCount++;
      if (duration > 50) _slowFrameCount++;
      if (duration > _worstFrameMs) _worstFrameMs = duration;
      _totalDurationMs += duration;
      if (_frameCount >= 600 ||
          _totalDurationMs >= 120000 ||
          _now().difference(_windowStart!) >= const Duration(seconds: 30)) {
        _flush();
        _resetFrames();
      }
    }
  }

  void _flush() {
    final slow =
        _worstFrameMs >= 250 ||
        (_slowFrameCount > 0 && _slowFrameCount / _frameCount >= 0.1);
    final fps = _intervals >= 12
        ? (1000000 * _intervals / _activeMicros).round()
        : null;
    if (!slow && (!reporter.extended || fps == null || _frameCount < 60)) {
      return;
    }
    unawaited(
      reporter.performance(
        frameCount: _frameCount,
        slowFrameCount: _slowFrameCount,
        worstFrameMs: _worstFrameMs,
        totalDurationMs: _totalDurationMs,
        fps: fps,
        baseline: !slow,
      ),
    );
  }

  void _resetFrames() {
    _lastVsync = null;
    _activeMicros = 0;
    _intervals = 0;
    _windowStart = null;
    _frameCount = 0;
    _slowFrameCount = 0;
    _worstFrameMs = 0;
    _totalDurationMs = 0;
  }
}
