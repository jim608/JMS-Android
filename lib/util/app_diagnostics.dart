import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:jms/util/diagnostic_event.dart';
import 'package:jms/util/diagnostics_http_client.dart';
import 'package:jms/util/jms_test_profile_policy.dart';

enum DiagnosticCategory { flutterFramework, unhandledAsync, slowFrames }

extension on DiagnosticCategory {
  String get wireName => switch (this) {
    DiagnosticCategory.flutterFramework => 'flutter_framework',
    DiagnosticCategory.unhandledAsync => 'unhandled_async',
    DiagnosticCategory.slowFrames => 'slow_frames',
  };
}

/// Only the explicit diagnostic API is accepted. Service/account URLs are never
/// inferred, and credentials, queries and fragments cannot be added to it.
Uri? diagnosticEndpoint(
  String? value, {
  Uri? webOrigin,
  bool allowInsecureForTesting = false,
}) {
  if (value == null || value.length > 2048) return null;
  var uri = Uri.tryParse(value.trim());
  if (uri == null) return null;
  if (!uri.hasScheme && value.trim() == '/api/jms/diagnostics/v1') {
    if (webOrigin == null) return null;
    uri = webOrigin.resolveUri(uri);
  }
  final secure = uri.scheme == 'https';
  final testLocal =
      allowInsecureForTesting &&
      uri.scheme == 'http' &&
      {'localhost', '127.0.0.1', '::1'}.contains(uri.host);
  if ((!secure && !testLocal) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.path != '/api/jms/diagnostics/v1') {
    return null;
  }
  return uri;
}

/// Counts are shared across consent changes during this application run.
/// A different receiver may see its first event, but cannot reset the total.
final class DiagnosticBudget {
  final Map<(Uri?, String), DateTime> _attempts = {};
  int _count = 0;
}

/// The transport cannot accept exception text, stacks, identities or log files.
/// Every field comes from an enum, validated build metadata or bounded counts.
class AppDiagnostics {
  AppDiagnostics({
    required this.endpoint,
    required this.platform,
    required this.version,
    required this.buildId,
    String? sourceCommit,
    http.Client Function()? clientFactory,
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 3),
    this.minimumInterval = const Duration(minutes: 5),
    this.maximumReports = 20,
    DiagnosticBudget? budget,
    bool disabledForTestProfile = false,
  }) : disabledForTestProfile =
           JmsTestProfilePolicy.enabled || disabledForTestProfile,
       sourceCommit =
           sourceCommit != null &&
               RegExp(r'^[0-9a-f]{40}$').hasMatch(sourceCommit)
           ? sourceCommit
           : null,
       _budget = budget ?? DiagnosticBudget(),
       _clientFactory = clientFactory ?? createDiagnosticClient,
       _now = now ?? DateTime.now;

  final Uri? endpoint;
  final String platform;
  final String version;
  final String buildId;
  final String? sourceCommit;
  final Duration timeout;
  final Duration minimumInterval;
  final int maximumReports;
  final bool disabledForTestProfile;
  final http.Client Function() _clientFactory;
  final DateTime Function() _now;
  final DiagnosticBudget _budget;
  bool extended = false;
  DiagnosticDevice device = DiagnosticDevice.unknown;
  DiagnosticPage page = DiagnosticPage.other;
  DiagnosticAction _action = DiagnosticAction.none;
  DateTime? _actionTime;
  DiagnosticAction get action {
    final since = _actionTime;
    return since != null &&
            _now().difference(since) < const Duration(seconds: 8)
        ? _action
        : DiagnosticAction.none;
  }

  void markAction(DiagnosticAction action) {
    if (!extended || !_enabled) return;
    _action = action;
    _actionTime = _now();
  }

  bool _enabled = false;
  bool _disposed = false;
  int _generation = 0;
  final _clients = <http.Client>{};

  bool get configured =>
      diagnosticEndpoint(endpoint?.toString()) != null &&
      {
        'android',
        'windows',
        'linux',
        'web',
        'ios',
        'macos',
      }.contains(platform) &&
      RegExp(r'^\d+\.\d+\.\d+-jms\.\d+$').hasMatch(version) &&
      (RegExp(
            '^JMS-${RegExp.escape(version)}'
            r'(?:-(?:android|windows|linux|web))?-[a-f0-9]{12,64}$',
          ).hasMatch(buildId) ||
          (platform == 'linux' &&
              RegExp(
                '^JMS-${RegExp.escape(version)}'
                r'-flatpak-[a-f0-9]{12}$',
              ).hasMatch(buildId)));

  set enabled(bool value) {
    _enabled = value && !disabledForTestProfile;
    if (!_enabled) {
      _generation++;
      _actionTime = null;
      page = DiagnosticPage.other;
      final clients = _clients.toList();
      _clients.clear();
      for (final client in clients) {
        client.close();
      }
    }
  }

  Future<bool> runtimeError(
    DiagnosticCategory category, {
    DiagnosticError error = DiagnosticError.other,
  }) async {
    if (category == DiagnosticCategory.slowFrames) return false;
    return _send('runtime_error', category.wireName, error: error);
  }

  Future<bool> report(DiagnosticEvent event) async {
    if (!extended ||
        (event.category == 'dropped_frames' &&
            !event.metrics.containsKey('droppedFrames'))) {
      return false;
    }
    return _send(
      event.event,
      event.category,
      metrics: event.metrics,
      eventPage: event.page,
      eventAction: event.action,
    );
  }

  Future<bool> performance({
    required int frameCount,
    required int slowFrameCount,
    required int worstFrameMs,
    required int totalDurationMs,
    int? fps,
    bool baseline = false,
  }) async {
    if (baseline && (!extended || fps == null)) return false;
    if (frameCount < 1 ||
        frameCount > 600 ||
        slowFrameCount < (baseline ? 0 : 1) ||
        slowFrameCount > frameCount ||
        worstFrameMs < 0 ||
        worstFrameMs > 60000 ||
        totalDurationMs < 0 ||
        totalDurationMs > 180000) {
      return false;
    }
    return _send(
      'performance',
      baseline ? 'frame_sample' : 'slow_frames',
      metrics: {
        if (extended && fps != null) 'fps': fps.clamp(1, 240),
        'frameCount': frameCount,
        'slowFrameCount': slowFrameCount,
        'worstFrameMs': worstFrameMs,
        'totalDurationMs': totalDurationMs,
      },
    );
  }

  Future<bool> _send(
    String event,
    String category, {
    Map<String, Object>? metrics,
    DiagnosticAction? eventAction,
    DiagnosticPage? eventPage,
    DiagnosticError? error,
  }) async {
    if (disabledForTestProfile ||
        _disposed ||
        !_enabled ||
        !configured ||
        _clients.length >= (extended ? 2 : 1) ||
        _budget._count >= maximumReports) {
      return false;
    }
    final now = _now();
    // Reconnect completion often follows the attempt within a second.
    final key = category == 'sync_reconnect'
        ? "$category/${metrics?['result']}"
        : category;
    final previous = _budget._attempts[(endpoint, key)];
    if (previous != null && now.difference(previous) < minimumInterval) {
      return false;
    }
    _budget._attempts[(endpoint, key)] = now;
    _budget._count++;
    final generation = _generation;
    http.Client? client;
    try {
      client = _clientFactory();
      _clients.add(client);
      final request = http.Request('POST', endpoint!)
        ..followRedirects = false
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({
          'schemaVersion': extended ? 2 : 1,
          'event': event,
          if (extended) ...{
            'device': device.name,
            'page': (eventPage ?? page).name,
            'action': (eventAction ?? action).name,
            if (error != null) 'errorCode': error.name,
          },
          'platform': platform,
          'version': version,
          'buildId': buildId,
          if (sourceCommit != null) 'sourceCommit': sourceCommit,
          'category': category,
          if (metrics != null) 'metrics': metrics,
        });
      final response = await client.send(request).timeout(timeout);
      return _enabled &&
          !_disposed &&
          generation == _generation &&
          response.statusCode >= 200 &&
          response.statusCode < 300;
    } catch (_) {
      // A diagnostic outage must never throw into the application error hooks.
      return false;
    } finally {
      client?.close();
      _clients.remove(client);
    }
  }

  void dispose() {
    _disposed = true;
    enabled = false;
  }
}
