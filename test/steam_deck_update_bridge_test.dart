import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jms/util/steam_deck_bridge_io.dart';
import 'package:path/path.dart' as path;

void main() {
  late Directory temp;
  late Directory updates;
  late PortableDeckBridge bridge;
  const data = [7, 9, 2, 1];
  final hash = sha256.convert(data).toString();

  Future<void> download({
    Stream<List<int>>? stream,
    bool Function()? permit,
    String? digest,
  }) => bridge.cache(
    bytes: stream ?? Stream.fromIterable([data.sublist(0, 2), data.sublist(2)]),
    sha256: digest ?? hash,
    size: data.length,
    canStage: permit ?? () => true,
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('jms deck cache ');
    updates = await Directory(
      path.join(temp.path, '.jms-steamdeck-test', 'updates'),
    ).create(recursive: true);
    bridge = PortableDeckBridge(
      temp.path,
      '0.12.1-jms.78',
      89,
      canRollback: false,
      rolledBack: false,
    );
  });
  tearDown(() => temp.delete(recursive: true));

  test('cache verifies bytes from disk on reuse and after changes', () async {
    expect(await bridge.hasCache(hash, data.length), isFalse);
    await download();
    expect(await bridge.hasCache(hash, data.length), isTrue);
    final file = (await updates.list().single) as File;
    await file.writeAsBytes(data.reversed.toList());
    expect(await bridge.hasCache(hash, data.length), isFalse);
    await download();
    expect(await bridge.hasCache(hash, data.length), isTrue);
  });

  test(
    'interrupted or rejected transfers preserve the last verified archive',
    () async {
      await download();
      await expectLater(
        download(digest: sha256.convert([]).toString()),
        throwsFormatException,
      );
      await expectLater(
        download(stream: Stream.value([1])),
        throwsFormatException,
      );
      await expectLater(
        download(stream: Stream.value([...data, 0])),
        throwsFormatException,
      );
      await expectLater(
        download(stream: Stream.error(StateError('offline'))),
        throwsStateError,
      );
      var checks = 0;
      await expectLater(
        download(permit: () => ++checks < 2),
        throwsFormatException,
      );
      expect(checks, 2);
      expect(await bridge.hasCache(hash, data.length), isTrue);
      expect(await updates.list().length, 1);
    },
  );

  test('cache does not recreate an invalid launcher directory', () async {
    await updates.delete();
    await expectLater(download(), throwsA(isA<FileSystemException>()));
    expect(await updates.exists(), isFalse);
  });
}
