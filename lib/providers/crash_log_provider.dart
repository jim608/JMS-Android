import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

import 'package:jms/models/error_log_model.dart';
import 'package:jms/services/playback_diagnostics.dart';

final crashLogProvider = StateNotifierProvider<CrashLogNotifier, List<ErrorLogModel>>((ref) => CrashLogNotifier());

class CrashLogNotifier extends StateNotifier<List<ErrorLogModel>> {
  CrashLogNotifier() : super([]) {
    init();
  }

  final logger = Logger.root;
  final maxLength = 50;
  StreamSubscription<LogRecord>? _records;
  Timer? _debounceTimer;
  Level? _previousLevel;
  FlutterExceptionHandler? _previousFlutter;
  bool Function(Object, StackTrace)? _previousPlatform;
  File? _file;
  bool _cleared = false;
  Future<void> _pending = Future.value();

  @visibleForTesting
  Future<void> get settled => _pending;

  void init() {
    _previousLevel = logger.level;
    logger.level = Level.ALL;
    _records = logger.onRecord.listen(logPrint);
    _previousFlutter = FlutterError.onError;
    _previousPlatform = PlatformDispatcher.instance.onError;
    FlutterError.onError = logFile;
    PlatformDispatcher.instance.onError = _onPlatformError;
    if (!kIsWeb) _pending = _loadLogs();
  }

  bool _onPlatformError(Object error, StackTrace stack) {
    logFile(FlutterErrorDetails(exception: error, stack: stack, library: 'Unhandled'));
    return false;
  }

  Future<void> _loadLogs() async {
    try {
      final directory = await getApplicationCacheDirectory();
      final file = _file = File('${directory.path}/crash_logs.json');
      if (!mounted || _cleared || !await file.exists()) return;
      final raw = await file.readAsString();
      if (!mounted || _cleared || raw.isEmpty || state.length >= maxLength) return;
      final history = jsonDecode(raw);
      if (history is! List) return;
      // Logs received while the file was being read belong before the old ones.
      final merged = [...state];
      for (final record in history.whereType<Map<String, dynamic>>()) {
        if (merged.length == maxLength) break;
        try {
          merged.add(ErrorLogModel.fromJson(record));
        } catch (_) {
          // A single incomplete record must not discard the rest of the history.
        }
      }
      state = merged;
    } catch (_) {
      // A missing or unavailable cache must not prevent startup or log recursively.
      debugPrint('Crash log cache unavailable');
    }
  }

  // Clear and delayed writes must complete in order even if the cache
  // directory is still resolving or a previous save has already started.
  Future<void> _save(List<ErrorLogModel> entries) {
    return _pending = _pending.then((_) async {
      try {
        await _file?.writeAsString(jsonEncode(entries));
      } catch (_) {
        debugPrint('Could not save crash history');
      }
    });
  }

  Future<void> clearLogs() {
    _cleared = true;
    _debounceTimer?.cancel();
    state = [];
    return kIsWeb ? Future.value() : _save(const []);
  }

  void logPrint(LogRecord rec) {
    if (!mounted) return;
    if (kDebugMode) debugPrint('${rec.level.name}: ${rec.time}: ${PlaybackDiagnosticRedactor.sanitize(rec.message)}');
    if (rec.level <= Level.INFO) return;
    state = [ErrorLogModel.fromLogRecord(rec), ...state.take(maxLength - 1)];
    if (!kIsWeb) {
      _debounceTimer?.cancel();
      _debounceTimer = Timer(const Duration(milliseconds: 500), () async {
        await _pending;
        if (mounted && state.isNotEmpty) await _save(state);
      });
    }
  }

  void logFile(FlutterErrorDetails details) {
    final error = PlaybackDiagnosticRedactor.sanitize(details.exceptionAsString());
    final trace = ErrorLogModel.safeTrace(details.stack);
    logger.severe('Flutter error: $error', null, trace);
    if (kDebugMode && trace != null) debugPrint(trace.toString());
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    unawaited(_records?.cancel());
    if (FlutterError.onError == logFile) FlutterError.onError = _previousFlutter;
    if (PlatformDispatcher.instance.onError == _onPlatformError) {
      PlatformDispatcher.instance.onError = _previousPlatform;
    }
    if (_previousLevel != null && logger.level == Level.ALL) logger.level = _previousLevel!;
    super.dispose();
  }
}
