import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Project = UintPtr Function(Pointer<Uint8>, UintPtr, Pointer<Uint8>, UintPtr);
typedef _DartProject = int Function(Pointer<Uint8>, int, Pointer<Uint8>, int);

/// Only an explicit lab build may request the packaged Android library.
/// Windows experiments use a trusted absolute path, never a search by name.
({List<dynamic>? Function(Uint8List) decode, void Function() close})? openDecoder(String? path) {
  if (path == null || path.isEmpty) return null;
  final bundled = Platform.isAndroid && path == 'android:bundled';
  if (!bundled) {
    if (!Platform.isWindows || !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) return null;
    if (path.split(RegExp(r'[\\/]')).last != 'jms_history.dll') return null;
  }
  DynamicLibrary? library;
  try {
    if (!bundled && !File(path).existsSync()) return null;
    library = DynamicLibrary.open(bundled ? 'libjms_history.so' : path);
    final project = library.lookupFunction<_Project, _DartProject>('jms_history_page_v1');
    return (
      close: library.close,
      decode: (Uint8List bytes) {
        // Cap the extra FFI allocations independently of declared item counts.
        final size = bytes.length;
        if (size == 0 || size > 4 * 1024 * 1024) return null;
        final capacity = size * 2 + 1024;
        final input = malloc<Uint8>(size + capacity);
        try {
          input.asTypedList(size).setAll(0, bytes);
          final output = input + size;
          final written = project(input, size, output, capacity);
          if (written <= 0 || written > capacity) return null;
          return jsonDecode(utf8.decode(output.asTypedList(written))) as List<dynamic>;
        } finally {
          malloc.free(input);
        }
      },
    );
  } on ArgumentError {
    library?.close();
    return null;
  } on FileSystemException {
    return null;
  }
}
