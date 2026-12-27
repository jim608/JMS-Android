import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:jms/models/error_log_model.dart';
import 'package:jms/providers/crash_log_provider.dart';

class _Cache extends PathProviderPlatform {
  final gate = Completer<String>();
  @override
  Future<String> getApplicationCachePath() => gate.future;
}

const marker = 'private-marker-64';
Map<String, dynamic> entry(String message) => {
  'time': DateTime.utc(2026).toIso8601String(),
  'message': message,
  'level': 'warning',
  'stackTrace': '#0   Library.open (package:jms/library.dart:8:3)',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('sensitive context stays out of historical entries, new copies and saved data', () {
    for (final item in [
      ErrorLogModel.fromJson({
        ...entry('image https://host.invalid/?api_key=$marker'),
        'stackTrace': 'Authorization: Bearer $marker',
      }),
      ErrorLogModel.fromLogRecord(
        LogRecord(
          Level.WARNING,
          'Cookie: $marker',
          'local',
          null,
          StackTrace.fromString('Authorization: Bearer $marker'),
        ),
      ),
    ]) {
      expect(item.clipBoard, isNot(contains(marker)));
      expect(jsonEncode(item.toJson()), isNot(contains(marker)));
    }
    final safe = ErrorLogModel.fromJson(entry('Player failed to initialize'));
    expect(safe.label, contains('Player failed to initialize'));
    expect(safe.content, contains('library.dart:8:3'));
  });

  group('local crash history', () {
    late Directory dir;
    late File file;
    late _Cache cache;
    late ProviderContainer container;
    late CrashLogNotifier notifier;
    late bool disposed;
    setUp(() async {
      final paths = PathProviderPlatform.instance;
      final previousPlatform = PlatformDispatcher.instance.onError;
      final previousFlutter = FlutterError.onError;
      final previousLevel = Logger.root.level;
      dir = await Directory.systemTemp.createTemp('jms-log-test-');
      file = File('${dir.path}/crash_logs.json');
      cache = _Cache();
      PathProviderPlatform.instance = cache;
      disposed = false;
      container = ProviderContainer();
      notifier = container.read(crashLogProvider.notifier);
      addTearDown(() async {
        if (!cache.gate.isCompleted) cache.gate.complete(dir.path);
        if (!disposed) container.dispose();
        PathProviderPlatform.instance = paths;
        PlatformDispatcher.instance.onError = previousPlatform;
        FlutterError.onError = previousFlutter;
        Logger.root.level = previousLevel;
        if (await file.exists()) await file.delete();
        await dir.delete();
      });
    });
    test('clearing while startup is blocked discards old history on screen and disk', () async {
      await file.writeAsString(jsonEncode([entry('old')]));
      final clear = notifier.clearLogs();
      cache.gate.complete(dir.path);
      await clear;
      await notifier.settled;
      expect(container.read(crashLogProvider), isEmpty);
      expect(jsonDecode(await file.readAsString()), isEmpty);
    });
    test('early reports survive a late file read, a malformed record and the 50 entry cap', () async {
      await file.writeAsString(
        jsonEncode([
          entry('first'),
          {'unknown': true},
          for (int i = 0; i < 60; i++) entry('old $i'),
        ]),
      );
      notifier.logPrint(LogRecord(Level.WARNING, 'new', 'qa'));
      cache.gate.complete(dir.path);
      await notifier.settled;
      final current = container.read(crashLogProvider);
      expect(current, hasLength(50));
      expect(current.take(3).map((e) => e.message), ['new', 'first', 'old 0']);
      await notifier.clearLogs();
      expect(jsonDecode(await file.readAsString()), isEmpty);
    });
    test('a later consumer keeps its handlers after the original logger is disposed', () async {
      void flutter(FlutterErrorDetails details) {}
      bool platform(Object error, StackTrace stack) => false;
      FlutterError.onError = flutter;
      PlatformDispatcher.instance.onError = platform;
      cache.gate.complete(dir.path);
      container.dispose();
      disposed = true;
      await notifier.settled;
      expect(FlutterError.onError, same(flutter));
      expect(PlatformDispatcher.instance.onError, same(platform));
    });

    test('disposing a logger gives the global callbacks back to their owner', () async {
      final held = FlutterError.onError;
      final platform = PlatformDispatcher.instance.onError;
      cache.gate.complete(dir.path);
      container.dispose();
      disposed = true;
      expect(FlutterError.onError, isNot(same(held)));
      expect(PlatformDispatcher.instance.onError, isNot(same(platform)));
      await notifier.settled;
    });
  });
}
