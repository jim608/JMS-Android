import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _NativeIndex = UintPtr Function(Pointer<Uint8>, UintPtr, Pointer<Uint32>, UintPtr);
typedef _Index = int Function(Pointer<Uint8>, int, Pointer<Uint32>, int);

/// Only an explicitly trusted local test build can load this library. No
/// directory search, user setting or media-provided path participates.
List<({Duration start, String text})>? trySubtitleIndex(Uint8List bytes) {
  const path = String.fromEnvironment('JMS_SUBTITLE_RUST_LIBRARY');
  if (path.isEmpty) return null;
  final bundled = Platform.isAndroid && path == 'android:bundled';
  if (!bundled) {
    if (!Platform.isWindows || Abi.current() != Abi.windowsX64) return null;
    if (!RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path) || path.split(RegExp(r'[\\/]')).last != 'jms_subtitles.dll') {
      return null;
    }
  }
  if (bytes.isEmpty || bytes.length > 2 * 1024 * 1024) return null;
  DynamicLibrary? dll;
  try {
    if (!bundled && !File(path).existsSync()) return null;
    dll = DynamicLibrary.open(bundled ? 'libjms_subtitles.so' : path);
    final index = dll.lookupFunction<_NativeIndex, _Index>('jms_srt_index_v1');
    return _project(index, bytes);
  } on ArgumentError {
    return null;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  } finally {
    dll?.close();
  }
}

List<({Duration start, String text})>? _project(_Index index, Uint8List bytes) {
  // A canonical record needs more than 24 bytes, including its two
  // timestamps. Never allocate from a cue number supplied in the text.
  final capacity = (bytes.length ~/ 24 + 1).clamp(1, 25000);
  return using((arena) {
    final input = arena<Uint8>(bytes.length);
    final out = arena<Uint32>(capacity * 3);
    input.asTypedList(bytes.length).setAll(0, bytes);
    final n = index(input, bytes.length, out, capacity);
    if (n <= 0 || n > capacity) return null;
    // The ABI returns [start in ms, byte offset, byte length] per cue.
    // Decode the original UTF-8 slices before releasing the temporary buffers.
    final view = out.asTypedList(n * 3);
    final rows = <({Duration start, String text})>[];
    var previous = -1;
    for (var i = 0; i < view.length; i += 3) {
      final ms = view[i], from = view[i + 1], length = view[i + 2];
      if (ms <= previous || ms >= 3600000000 || length == 0 || from + length > bytes.length) return null;
      rows.add((start: Duration(milliseconds: ms), text: utf8.decoder.convert(bytes, from, from + length)));
      previous = ms;
    }
    return rows;
  });
}
