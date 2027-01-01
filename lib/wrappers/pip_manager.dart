import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pip/pip.dart';

import 'package:jms/services/playback/native_settings_sync.dart';

bool get pipPlatformSupported {
  if (kIsWeb) return false;
  return Platform.isAndroid || Platform.isIOS;
}

abstract class PipClient {
  Future<bool> isSupported();
  Future<bool> isAutoEnterSupported();
  Future<void> setup({
    required double aspectWidth,
    required double aspectHeight,
    required bool autoEnterEnabled,
  });

  // stop() only exits an active session; this re-runs setup with auto-enter off.
  Future<void> disableAutoEnter();
  Future<bool> start();
  Future<void> stop();
  void registerStateChangedObserver(void Function(bool isInPip) observer);
  Future<void> dispose();
}

class _RealPipClient implements PipClient {
  _RealPipClient() : _pip = Pip();

  final Pip _pip;
  bool _observerRegistered = false;

  @override
  Future<bool> isSupported() async {
    if (!pipPlatformSupported) return false;
    return _pip.isSupported();
  }

  @override
  Future<bool> isAutoEnterSupported() => _pip.isAutoEnterSupported();

  @override
  Future<void> setup({
    required double aspectWidth,
    required double aspectHeight,
    required bool autoEnterEnabled,
  }) async {
    await _pip.setup(PipOptions(
      autoEnterEnabled: autoEnterEnabled,
      aspectRatioX: aspectWidth.toInt(),
      aspectRatioY: aspectHeight.toInt(),
    ));
  }

  @override
  Future<void> disableAutoEnter() async {
    await _pip.setup(const PipOptions(autoEnterEnabled: false));
  }

  @override
  Future<bool> start() => _pip.start();

  @override
  Future<void> stop() => _pip.stop();

  @override
  void registerStateChangedObserver(void Function(bool isInPip) observer) {
    final wrapped = PipStateChangedObserver(
      onPipStateChanged: (state, error) {
        observer(state == PipState.pipStateStarted);
      },
    );
    _pip.registerStateChangedObserver(wrapped);
    _observerRegistered = true;
  }

  @override
  Future<void> dispose() async {
    if (_observerRegistered) {
      await _pip.unregisterStateChangedObserver();
      _observerRegistered = false;
    }
    await _pip.dispose();
  }
}

// Only file that imports `package:pip` — everything else depends on PipManager.
class PipManager {
  PipManager({PipClient? client}) : _client = client ?? _RealPipClient() {
    _client.registerStateChangedObserver(_onStateChanged);
  }

  final PipClient _client;
  final StreamController<bool> _stateController = StreamController<bool>.broadcast();

  bool _supportCached = false;
  bool _supportChecked = false;
  int _configuration = 0;

  Stream<bool> get isInPip => _stateController.stream;

  // Always sets up aspect so manual enter() works; autoEnter gates the
  // OS auto-enter-on-background behavior independently.
  Future<bool> enable({
    required double aspectWidth,
    required double aspectHeight,
    required bool autoEnter,
  }) async {
    final request = ++_configuration;
    if (!await _ensureSupported() || request != _configuration) return false;
    final autoEnterAllowed = autoEnter && await _client.isAutoEnterSupported();
    if (request != _configuration) return false;
    await _client.setup(
      aspectWidth: aspectWidth,
      aspectHeight: aspectHeight,
      autoEnterEnabled: autoEnterAllowed,
    );
    return request == _configuration;
  }

  Future<void> disable() async {
    final request = ++_configuration;
    if (!await _ensureSupported() || request != _configuration) return;
    await _client.disableAutoEnter();
    if (request != _configuration) return;
    await _client.stop();
  }

  Future<bool> enter() async {
    if (!await _ensureSupported()) return false;
    return _client.start();
  }

  Future<void> dispose() async {
    _configuration++;
    await _client.dispose();
    await _stateController.close();
  }

  Future<bool> _ensureSupported() async {
    if (_supportChecked) return _supportCached;
    try {
      _supportCached = await _client.isSupported();
    } catch (error) {
      // The audio service may run before the activity installs the PiP
      // channel. A missing plugin says nothing about device capabilities.
      if (nativeChannelUnavailable(error)) return false;
      rethrow;
    }
    _supportChecked = true;
    return _supportCached;
  }

  void _onStateChanged(bool isInPip) {
    if (!_stateController.isClosed) {
      _stateController.add(isInPip);
    }
  }
}
