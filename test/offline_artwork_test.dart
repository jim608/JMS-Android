@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/providers/sync/sync_provider_media.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;

final class _FullDisk extends IOOverrides {
  @override
  File createFile(String path) => path.endsWith('.part') ? _NoSpace(super.createFile(path)) : super.createFile(path);
}

class _NoSpace extends Fake implements File {
  _NoSpace(this.file);
  final File file;
  @override
  String get path => file.path;
  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) async {
    await file.writeAsBytes([0]);
    throw const FileSystemException('disk full');
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => file.delete(recursive: recursive);
}

class _Sync extends Fake implements SyncNotifier {}

void main() {
  final sync = _Sync();
  final logo = ImageData(path: 'https://media.example.invalid/logo');
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jms-artwork-'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('chapters with matching names keep their own images and menu order when requests finish out of order', () async {
    final chapters = List.generate(
      9,
      (i) => Chapter(
        name: i < 6 ? 'Same chapter' : '',
        imageUrl: 'https://media.example.invalid/chapter/$i',
        startPosition: Duration(seconds: i),
      ),
    );
    var active = 0, peak = 0;
    final assets = await http.runWithClient(
      () => sync.saveChapterImages(chapters, dir),
      () => MockClient((request) async {
        final index = int.parse(request.url.pathSegments.last);
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(Duration(milliseconds: index.isEven ? 10 : 2));
        active--;
        return http.Response.bytes([index], 200, headers: {'content-type': 'image/jpeg'});
      }),
    );
    debugPrint('OFFLINE chapter_images=9 peak=$peak distinct=${assets!.map((e) => e.imageUrl).toSet().length}');
    expect(assets.map((e) => e.startPosition), chapters.map((e) => e.startPosition));
    expect(assets.map((e) => e.imageUrl).toSet(), hasLength(9));
    expect(peak, inInclusiveRange(2, 3));
    for (final (index, asset) in assets.indexed) {
      final file = File(path.join(dir.path, asset.imageUrl));
      expect(await file.readAsBytes(), [index]);
    }
  });

  test('an error page cannot replace a saved chapter image', () async {
    final chapters = [
      Chapter(name: 'Test', imageUrl: 'https://media.example.invalid/chapter', startPosition: Duration.zero),
    ];
    final initial = await http.runWithClient(
      () => sync.saveChapterImages(chapters, dir),
      () => MockClient((_) async => http.Response.bytes([1], 200, headers: {'content-type': 'image/jpeg'})),
    );
    await http.runWithClient(
      () => sync.saveChapterImages(chapters, dir),
      () => MockClient((_) async => http.Response('log in', 200, headers: {'content-type': 'text/html'})),
    );
    expect(await File(path.join(dir.path, initial!.single.imageUrl)).readAsBytes(), [1]);
  });

  test('duplicate artwork requests share a fetch but separate backdrops never overwrite each other', () async {
    final same = ImageData(path: 'https://media.example.invalid/shared');
    final second = ImageData(path: 'https://media.example.invalid/another');
    final third = ImageData(key: 'case/key', path: 'https://media.example.invalid/third');
    final requests = <String>[];
    final data = await http.runWithClient(
      () => sync.saveImageData(ImagesData(primary: same, logo: same, backDrop: [same, second, third]), dir),
      () => MockClient((request) async {
        final id = request.url.pathSegments.last;
        requests.add(id);
        return http.Response.bytes(id.codeUnits, 200, headers: {'content-type': 'image/jpeg'});
      }),
    );
    expect(requests.where((id) => id == 'shared'), hasLength(1));
    expect(await File(path.join(dir.path, 'primary.jpg')).readAsString(), 'shared');
    expect(await File(path.join(dir.path, 'logo.jpg')).readAsString(), 'shared');
    final backdrops = data!.backDrop!;
    expect(backdrops.map((e) => e.path).toSet(), hasLength(3));
    for (final (index, image) in backdrops.indexed) {
      expect(path.basename(image.path), image.path);
      expect(await File(path.join(dir.path, image.path)).readAsString(), ['shared', 'another', 'third'][index]);
    }
  });

  test('full storage keeps the previous artwork available and removes partial writes', () async {
    final old = File(path.join(dir.path, 'primary.jpg'));
    await old.writeAsString('previous');
    final result = await IOOverrides.runWithIOOverrides(
      () => http.runWithClient(
        () => sync.saveImageData(ImagesData(primary: logo, logo: logo), dir),
        () => MockClient((_) async => http.Response.bytes([1, 2, 3], 200, headers: {'content-type': 'image/jpeg'})),
      ),
      _FullDisk(),
    );
    expect(await old.readAsString(), 'previous');
    expect(result?.primary?.path, 'primary.jpg');
    expect(result?.logo, isNull);
    expect(dir.listSync().map((e) => path.basename(e.path)), ['primary.jpg']);
  });

  test('failed artwork does not replace a previously cached poster or create a bad logo', () async {
    final file = File(path.join(dir.path, 'primary.jpg'));
    await file.writeAsBytes([0xff, 0xd8, 0xff, 0xd9]);
    final result = await http.runWithClient(
      () => sync.saveImageData(ImagesData(primary: logo, logo: logo), dir),
      () => MockClient((_) async => http.Response('Not found', 404)),
    );
    expect(result?.primary?.path, 'primary.jpg');
    expect(await file.readAsBytes(), [0xff, 0xd8, 0xff, 0xd9]);
    expect(result?.logo, isNull);
    expect(await File(path.join(dir.path, 'logo.jpg')).exists(), isFalse);
  });

  test('a stalled optional image finishes without preventing item sync', () async {
    final request = Completer<http.Response>();
    final result = await http.runWithClient(
      () => sync.urlDataToFileData(logo, dir, 'logo.jpg'),
      () => MockClient((_) => request.future),
    );
    expect(result, isNull);
    expect(await File(path.join(dir.path, 'logo.jpg')).exists(), isFalse);
  }, timeout: const Timeout(Duration(seconds: 22)));

  test('valid artwork is saved and a login page is omitted', () async {
    final result = await http.runWithClient(
      () => sync.saveImageData(
        ImagesData(
          primary: logo,
          logo: logo.copyWith(path: '${logo.path}/missing'),
        ),
        dir,
      ),
      () => MockClient(
        (r) async => r.url.path.endsWith('/missing')
            ? http.Response('<html>Login</html>', 200, headers: {'content-type': 'text/html'})
            : http.Response.bytes([0xff, 0xd8, 0xff, 0xd9], 200, headers: {'content-type': 'image/jpeg'}),
      ),
    );
    expect(result?.primary?.path, 'primary.jpg');
    expect(await File(path.join(dir.path, 'primary.jpg')).readAsBytes(), [0xff, 0xd8, 0xff, 0xd9]);
    expect(result?.logo, isNull);
  });
}
