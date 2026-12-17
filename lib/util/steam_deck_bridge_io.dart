import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as path;

import 'package:jms/util/steam_deck_update.dart';

bool get portableDeckLaunch =>
    Platform.isLinux &&
    !Platform.environment.containsKey('FLATPAK_ID') &&
    !File('/.flatpak-info').existsSync() &&
    (Platform.environment['JMS_DECK_PORTABLE'] == '1' ||
        Platform.environment.containsKey('JMS_DECK_ROOT') ||
        File(
          path.join(
            path.dirname(Platform.resolvedExecutable),
            'JMS_STEAMDECK_TEST.json',
          ),
        ).existsSync());

DeckUpdateBridge? createDeckUpdateBridge() {
  if (!portableDeckLaunch) return null;
  final env = Platform.environment;
  final root = env['JMS_DECK_ROOT'];
  final version = env['JMS_DECK_VERSION'];
  final build = int.tryParse(env['JMS_DECK_BUILD'] ?? '');
  if (root == null ||
      !path.isAbsolute(root) ||
      root != path.normalize(root) ||
      version == null ||
      build == null ||
      build < 1 ||
      env['XDG_CONFIG_HOME'] !=
          path.join(root, '.jms-steamdeck-test', 'config') ||
      !File(path.join(root, 'jms_steamdeck_runtime.py')).existsSync()) {
    return null;
  }
  final binary = path.relative(Platform.resolvedExecutable, from: root);
  if (binary != 'jms' &&
      !RegExp(
        r'^\.jms-steamdeck-test/updates/slot-[0-9a-f]{64}/jms$',
      ).hasMatch(binary)) {
    return null;
  }
  return PortableDeckBridge(
    root,
    version,
    build,
    canRollback: env['JMS_DECK_CAN_ROLLBACK'] == '1',
    rolledBack: env['JMS_DECK_NOTICE'] == 'rolledBack',
  );
}

/// A trial is only acknowledged after the first frame and desktop initialization.
/// Only a fresh token file in this launcher's private temp folder may be created.
Future<void> acknowledgeDeckLaunch() async {
  final token = Platform.environment['JMS_DECK_READY'];
  if (token == null || token.isEmpty) return;
  final bridge = createDeckUpdateBridge();
  if (bridge is! PortableDeckBridge ||
      path.dirname(token) !=
          path.join(bridge.root, '.jms-steamdeck-test', 'tmp') ||
      !RegExp(r'^ready-[0-9a-f]{32}$').hasMatch(path.basename(token))) {
    return;
  }
  final marker = File(token);
  await marker.create(exclusive: true);
  await marker.writeAsString('ready\n', flush: true);
}

Future<void> restartDeck() async {
  if (createDeckUpdateBridge() != null) exit(42);
}

class PortableDeckBridge implements DeckUpdateBridge {
  PortableDeckBridge(
    this.root,
    this.currentVersion,
    this.currentBuild, {
    required this.canRollback,
    required this.rolledBack,
  });

  final String root;
  @override
  final String currentVersion;
  @override
  final int currentBuild;
  @override
  final bool canRollback;
  @override
  final bool rolledBack;

  // One replaceable archive. A digest supplied by a feed is never used as a path.
  File get _archive => File(
    path.join(root, '.jms-steamdeck-test', 'updates', 'download.tar.gz'),
  );

  @override
  Future<bool> hasCache(String digest, int size) async {
    final file = _archive;
    return await FileSystemEntity.type(file.path, followLinks: false) ==
            FileSystemEntityType.file &&
        await file.length() == size &&
        await _matches(file.path, digest);
  }

  static Future<bool> _matches(String file, String digest) => Isolate.run(
    () async =>
        (await crypto.sha256.bind(File(file).openRead()).first).toString() ==
        digest,
  );

  @override
  Future<void> cache({
    required Stream<List<int>> bytes,
    required String sha256,
    required int size,
    required bool Function() canStage,
  }) async {
    final destination = _archive;
    if (await FileSystemEntity.type(
          destination.parent.path,
          followLinks: false,
        ) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Missing portable update directory');
    }
    final temp = await destination.parent.createTemp('transfer-');
    final part = File(path.join(temp.path, 'partial'));
    try {
      final file = await part.open(mode: FileMode.writeOnly);
      try {
        var remaining = size;
        await for (final chunk in bytes) {
          remaining -= chunk.length;
          if (remaining < 0) {
            throw const FormatException('Oversized update archive');
          }
          await file.writeFrom(chunk);
        }
        await file.flush();
      } finally {
        await file.close();
      }
      if (await part.length() != size ||
          !canStage() ||
          !await _matches(part.path, sha256) ||
          !canStage()) {
        throw const FormatException('Download was interrupted or invalid');
      }
      await part.rename(destination.path);
    } finally {
      if (await part.exists()) await part.delete();
      await temp.delete();
    }
  }

  @override
  Future<void> stage({
    required Stream<List<int>>? bytes,
    required String sha256,
    required int size,
    required String version,
    required int code,
    required String prefix,
    required bool Function() canStage,
    required void Function() onStaging,
  }) async {
    if (bytes != null) {
      await cache(bytes: bytes, sha256: sha256, size: size, canStage: canStage);
    }
    if (!canStage()) throw StateError('Transfer cancelled');
    onStaging();
    // The launcher rechecks the digest, archive contents and installed version.
    await _command([
      'stage',
      _archive.path,
      sha256,
      '$size',
      version,
      '$code',
      prefix,
    ]);
    try {
      await _archive.delete();
    } on FileSystemException {
      // The pending transaction is already durable. The next download replaces it.
    }
  }

  @override
  Future<void> rollback() => _command(['rollback']);

  Future<void> _command(List<String> arguments) async {
    final result = await Process.run('python3', [
      '-I',
      '-B',
      path.join(root, 'jms_steamdeck_runtime.py'),
      ...arguments,
    ], workingDirectory: root);
    if (result.exitCode != 0) throw StateError('Deck update failed');
  }
}
