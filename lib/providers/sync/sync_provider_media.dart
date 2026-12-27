import 'dart:developer';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/util/jelly_id.dart';

Future<http.Response> _getSyncAsset(String url) async {
  final client = http.Client();
  try {
    return await client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
  } finally {
    client.close();
  }
}

// Keep memory bounded to three image responses per batch. The same URL may
// fill several slots, but each destination keeps its own offline fallback.
Future<Set<String>> _saveImages(Directory directory, Map<String, String> files, {bool Function()? current}) async {
  final destinations = <String, List<String>>{};
  for (final entry in files.entries) {
    (destinations[entry.value] ??= []).add(entry.key);
  }
  final saved = <String>{};
  for (final batch in destinations.entries.slices(3)) {
    if (current?.call() == false) break;
    await Future.wait(
      batch.map((entry) async {
        http.Response? response;
        try {
          response = await _getSyncAsset(entry.key);
        } on Exception {
          // A previously cached copy can still be used offline.
        }
        final mime = response?.headers['content-type']?.split(';').first.trim().toLowerCase();
        final valid =
            response != null &&
            response.statusCode == 200 &&
            response.bodyBytes.isNotEmpty &&
            (mime == null || mime.startsWith('image/') || mime == 'application/octet-stream');
        for (final name in entry.value) {
          if (current?.call() == false) return;
          final file = File(path.join(directory.path, name));
          if (valid && await replaceOfflineAsset(file, response.bodyBytes, current)) {
            saved.add(name);
          } else if (await file.stat() case FileStat(type: FileSystemEntityType.file, size: > 0)) {
            saved.add(name);
          }
        }
      }),
    );
  }
  return saved;
}

// Never truncate an existing attachment when storage fills up mid-write.
Future<bool> replaceOfflineAsset(File file, List<int> data, bool Function()? current) async {
  final staged = File('${file.path}.$jellyId.part');
  var published = false;
  try {
    await staged.writeAsBytes(data);
    if (current?.call() == false) return false;
    await staged.rename(file.path);
    published = true;
    return true;
  } on FileSystemException {
    return false;
  } finally {
    if (!published) {
      try {
        await staged.delete();
      } on FileSystemException {
        // A failed create or a concurrent removal may leave no partial file.
      }
    }
  }
}

extension SyncMediaHelpers on SyncNotifier {
  Future<List<SubStreamModel>> saveExternalSubtitles(
    List<SubStreamModel>? subtitles,
    SyncedItem item, {
    bool Function()? current,
  }) async {
    if (subtitles == null || subtitles.isEmpty) return [];
    final directory = item.directory;
    await directory.create(recursive: true);
    final result = List.of(subtitles);
    for (final (index, track) in subtitles.indexed) {
      if (current?.call() == false) break;
      final url = track.url;
      if (url == null || !track.isExternal && !track.supportsExternalStream) continue;
      try {
        final response = await _getSyncAsset(url);
        if (current?.call() == false) break;
        if (response.statusCode != 200 || response.bodyBytes.isEmpty) continue;
        final ext = subtitleExtension(track.codec);
        final file = File(path.join(directory.path, 'subtitle-${track.index}-$index.$ext'));
        if (await replaceOfflineAsset(file, response.bodyBytes, current)) {
          result[index] = track.copyWith(url: () => file.path, isExternal: true);
        }
      } on Exception {
        log('An optional offline subtitle was unavailable.');
      }
    }
    return result;
  }

  // Map codec to subtitle file extension, defaulting to .srt if unknown
  String subtitleExtension(String codec) {
    return switch (codec.toLowerCase()) {
      'ass' => 'ass',
      'ssa' => 'ssa',
      'subrip' || 'srt' => 'srt',
      'webvtt' || 'vtt' => 'vtt',
      'sub' || 'microdvd' => 'sub',
      'pgs' || 'pgssub' => 'sup',
      _ => 'srt',
    };
  }

  Future<ImagesData?> saveImageData(ImagesData? data, Directory saveDirectory, {bool Function()? current}) async {
    if (data == null || !saveDirectory.existsSync()) return data;
    final files = {
      if (data.primary case final primary?) 'primary.jpg': primary,
      if (data.logo case final logo?) 'logo.jpg': logo,
    };
    final names = <String>{};
    for (final (index, item) in (data.backDrop ?? const <ImageData>[]).indexed) {
      final key = item.key;
      final safe = RegExp(r'^[A-Za-z0-9_-]{0,100}$').hasMatch(key) && names.add(key.toLowerCase());
      files[safe ? 'backdrop-$key.jpg' : 'backdrop.$index.jpg'] = item;
    }
    final saved = await _saveImages(
      saveDirectory,
      {for (final file in files.entries) file.key: file.value.path},
      current: current,
    );
    ImageData? local(String name) => saved.contains(name) ? files[name]?.copyWith(path: name) : null;
    return data.copyWith(
      primary: () => local('primary.jpg'),
      logo: () => local('logo.jpg'),
      backDrop: () => [
        for (final name in files.keys)
          if (name.startsWith('backdrop')) ?local(name),
      ],
    );
  }

  Future<List<Chapter>?> saveChapterImages(List<Chapter>? data, Directory itemPath, {bool Function()? current}) async {
    if (data == null || data.isEmpty || !itemPath.existsSync()) return data;
    final directory = Directory(path.join(itemPath.path, SyncedItem.chaptersPath));
    await directory.create(recursive: true);
    // Localized names can collide or be empty. Save the actual relative path
    // in each chapter as before, so previously synced chapters remain usable.
    String name(int index) => 'chapter-$index-${data[index].startPosition.inMicroseconds}.jpg';
    final saved = await _saveImages(directory, {
      for (final (index, chapter) in data.indexed)
        if (chapter.imageUrl.isNotEmpty) name(index): chapter.imageUrl,
    }, current: current);
    return [
      for (final (index, chapter) in data.indexed)
        saved.contains(name(index))
            ? chapter.copyWith(imageUrl: path.join(SyncedItem.chaptersPath, name(index)))
            : chapter,
    ];
  }

  Future<ImageData?> urlDataToFileData(ImageData? data, Directory directory, String fileName) async {
    if (data == null || fileName != path.basename(fileName)) return null;
    final saved = await _saveImages(directory, {fileName: data.path});
    return saved.contains(fileName) ? data.copyWith(path: fileName) : null;
  }
}
