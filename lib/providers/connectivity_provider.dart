import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/user_provider.dart';

part 'connectivity_provider.g.dart';

enum ConnectionState {
  offline,
  mobile,
  wifi,
  ethernet,
  vpn;

  bool get homeInternet => switch (this) {
        ConnectionState.offline => false,
        ConnectionState.mobile => false,
        ConnectionState.wifi => true,
        ConnectionState.ethernet => true,
        ConnectionState.vpn => true,
      };
}

final offlineStateProvider = Provider<bool>((ref) {
  final isLoggedIn = ref.watch(userProvider.select((value) => value != null));
  return ref.watch(
        connectivityStatusProvider.select(
          (value) => value == ConnectionState.offline,
        ),
      ) &&
      isLoggedIn;
});

@Riverpod(keepAlive: true)
class ConnectivityStatus extends _$ConnectivityStatus {
  Timer? _debounceTimer;
  int _probeId = 0;
  Completer<void>? _probeCompleter;
  String? _probeTargetUrl;
  ConnectionState? _transport;
  DateTime? _lastProbe;
  bool _active = true;
  final _pendingConnectivityChecks = <void Function()>{};

  @override
  ConnectionState build() {
    ref.listen(userProvider.select((value) => (value?.id, value?.credentials)), (
      previous,
      next,
    ) {
      if (previous != next) {
        _debounceTimer?.cancel();
        _probeId++;
        _lastProbe = null;
        _transport = null;
        _resolveProbe();
        checkConnectivity(immediate: true);
      }
    });

    _active = true;
    StreamSubscription<List<ConnectivityResult>>? subscription;
    void unavailable(Object error, StackTrace stack) {
      // Linux connectivity backends can fail in their asynchronous onListen
      // callback before forwarding an error through the stream itself.
      scheduleMicrotask(() {
        if (_active) {
          _handleBackendUnavailable();
        }
      });
    }

    runZonedGuarded(() {
      subscription = Connectivity().onConnectivityChanged.listen((results) {
        if (_active) _handleHardwareChange(results);
      }, onError: unavailable);
    }, unavailable);

    ref.onDispose(() {
      _active = false;
      for (final finish in _pendingConnectivityChecks.toList()) {
        finish();
      }
      _debounceTimer?.cancel();
      subscription?.cancel();
      _probeId++;
      _resolveProbe();
    });

    checkConnectivity(immediate: true);

    return ConnectionState.mobile;
  }

  Future<void> checkConnectivityThrottled() async {
    final lastProbe = _lastProbe;
    if (lastProbe != null && DateTime.now().difference(lastProbe) < const Duration(seconds: 30)) return;
    await checkConnectivity(immediate: true);
  }

  Future<void> checkConnectivity({bool immediate = false}) {
    if (!_active) return Future<void>.value();
    // Some Linux plugin initialization errors are detached from its returned
    // Future. Keep that work in a guarded zone and complete in the caller's zone.
    final done = Completer<void>();
    var finished = false;
    var backendFailureQueued = false;
    Timer? watchdog;
    void finish() {
      if (finished) return;
      finished = true;
      watchdog?.cancel();
      watchdog = null;
      _pendingConnectivityChecks.remove(finish);
      if (!done.isCompleted) done.complete();
    }

    void unavailable(Object error, StackTrace stack) {
      if (finished || backendFailureQueued) return;
      backendFailureQueued = true;
      scheduleMicrotask(() {
        if (finished) return;
        try {
          if (_active) _handleBackendUnavailable();
        } finally {
          finish();
        }
      });
    }

    _pendingConnectivityChecks.add(finish);
    watchdog = Timer(const Duration(seconds: 3), () {
      unavailable(
        TimeoutException('Connectivity backend unavailable'),
        StackTrace.empty,
      );
    });
    runZonedGuarded(() async {
      try {
        final results = await Connectivity().checkConnectivity();
        if (!finished && _active) {
          _handleHardwareChange(results, immediate: immediate);
        }
      } catch (error, stack) {
        unavailable(error, stack);
      } finally {
        if (!backendFailureQueued) finish();
      }
    }, unavailable);
    return done.future;
  }

  Future<void> waitForProbe() async => _probeCompleter?.future;

  // A request must not confirm a different account, server or network.
  int get requestGeneration => _probeId;

  void confirmLibraryResponse(int generation, String serverUrl) {
    final transport = _transport;
    if (!_active || generation != _probeId || transport == null || _probeCompleter != null) return;
    final credentials = ref.read(userProvider)?.credentials;
    if (credentials == null || credentials.token.trim().isEmpty || normalizeUrl(credentials.url) != serverUrl) return;

    // A signed library query can succeed even when System/Info/Public
    // times out. Reuse that evidence and keep the actual metering policy.
    _lastProbe = DateTime.now();
    if (state != transport) _updateState(transport);
  }

  void _handleBackendUnavailable() {
    final targetUrl = ref.read(userProvider)?.credentials.url;
    if (targetUrl == null || targetUrl.isEmpty) {
      _handleHardwareChange(const [ConnectivityResult.none], immediate: true);
      return;
    }
    // A sandbox can hide NetworkManager while HTTP remains available. Retain
    // the current state until the existing finite server probe decides.
    if (_probeCompleter != null && _probeTargetUrl == targetUrl) return;
    // Unknown transport must not enable the unmetered/home bitrate policy.
    _queueProbe(ConnectionState.mobile, immediate: true);
  }

  void _handleHardwareChange(
    List<ConnectivityResult> results, {
    bool immediate = false,
  }) {
    final hardwareState = _parseHardwareState(results);

    if (hardwareState == ConnectionState.offline) {
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.linux &&
          (ref.read(userProvider)?.credentials.url.isNotEmpty ?? false)) {
        _handleBackendUnavailable();
        return;
      }
      _debounceTimer?.cancel();
      _probeId++;
      _transport = null;
      _resolveProbe();
      _updateState(ConnectionState.offline);
      return;
    }

    _queueProbe(hardwareState, immediate: immediate);
  }

  void _queueProbe(ConnectionState candidateState, {bool immediate = false}) {
    final target = ref.read(userProvider)?.credentials.url;
    // The platform often announces the initial transport just after the
    // startup probe finishes. Never suppress a retry or a real reconnect.
    final lastProbe = _lastProbe;
    if (!immediate &&
        _probeCompleter == null &&
        _transport == candidateState &&
        state == candidateState &&
        lastProbe != null &&
        DateTime.now().difference(lastProbe) < const Duration(seconds: 2)) {
      return;
    }
    if (_probeCompleter != null && _probeTargetUrl == target && _transport == candidateState) {
      // Allow an explicit retry to start a queued check now, but never
      // duplicate the HTTP request once it is in flight.
      if (immediate && (_debounceTimer?.isActive ?? false)) {
        _debounceTimer?.cancel();
        unawaited(_probeReachability(_probeId, candidateState));
      }
      return;
    }
    _debounceTimer?.cancel();
    final id = ++_probeId;
    _probeCompleter ??= Completer<void>();
    _probeTargetUrl = target;
    _transport = candidateState;

    if (immediate) {
      unawaited(_probeReachability(id, candidateState));
    } else {
      _debounceTimer = Timer(
        const Duration(milliseconds: 500),
        () => unawaited(_probeReachability(id, candidateState)),
      );
    }
  }

  Future<void> _probeReachability(
    int id,
    ConnectionState candidateState,
  ) async {
    try {
      final user = ref.read(userProvider);
      if (user == null) return;

      if (_probeId != id) return;

      final remoteUrl = user.credentials.url;
      if (remoteUrl.isNotEmpty) {
        _lastProbe = DateTime.now();
        final checkServer = await fetchSystemInfoDynamic(
          normalizeUrl(remoteUrl),
        );

        if (_probeId != id) return;

        if (checkServer != null) {
          _updateState(candidateState);
          return;
        }
      }

      if (_probeId == id) {
        _updateState(ConnectionState.offline);
      }
    } finally {
      if (_probeId == id) {
        _resolveProbe();
      }
    }
  }

  void _updateState(ConnectionState newState) {
    state = newState;
  }

  void _resolveProbe() {
    if (!(_probeCompleter?.isCompleted ?? true)) {
      _probeCompleter?.complete();
    }
    _probeCompleter = null;
    _probeTargetUrl = null;
  }

  ConnectionState _parseHardwareState(List<ConnectivityResult> results) {
    if (results.contains(ConnectivityResult.vpn)) return ConnectionState.vpn;
    if (results.contains(ConnectivityResult.ethernet)) {
      return ConnectionState.ethernet;
    }
    if (results.contains(ConnectivityResult.wifi)) return ConnectionState.wifi;
    if (results.contains(ConnectivityResult.mobile)) {
      return ConnectionState.mobile;
    }
    return ConnectionState.offline;
  }
}

Future<PublicSystemInfo?> fetchSystemInfoDynamic(String baseUrl) async {
  if (baseUrl.isEmpty) return null;
  http.Client? client;
  try {
    final uri = buildServerUriFromBase(
      baseUrl,
      pathSegments: const ['System', 'Info', 'Public'],
    );
    if (uri == null) return null;

    client = http.Client();
    final response = await client.get(uri).timeout(const Duration(seconds: 2));

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return PublicSystemInfo.fromJson(jsonDecode(response.body));
    }
    return null;
  } catch (e) {
    log(e.toString());
    return null;
  } finally {
    client?.close();
  }
}
