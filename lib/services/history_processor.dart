part of 'viewing_history.dart';

typedef HistoryPageProgress = ({int length, int? total});
typedef _PageRequest = ({Uint8List bytes, int offset, int? expectedTotal, bool resumable, bool consume});
typedef _ParentRequest = ({Uint8List bytes, List<String> ids, int start});

enum _Query { missingParents, finish }

/// One short-lived session per account load. Only raw response bytes, offsets
/// and the accumulated history cross the isolate boundary. Requests, clients
/// and credentials stay with the provider.
class HistoryProcessor {
  HistoryProcessor({bool? background, String? libraryPath}) : _background = background, _libraryPath = libraryPath;

  final bool? _background;
  final String? _libraryPath;
  _HistoryState? _local = _HistoryState();
  Isolate? _worker;
  ReceivePort? _port;
  StreamIterator<dynamic>? _replies;
  SendPort? _commands;
  var _bytes = 0;
  var _spawnFailed = false;
  var _busy = false;
  var _closed = false;
  var _rustPages = 0;
  int get rustPages => _rustPages;
  bool get usedRust => _rustPages > 0;
  bool get inBackground => _worker != null;

  Future<HistoryPageProgress> addPage(
    Uint8List bytes, {
    required int offset,
    required bool resumable,
    int? expectedTotal,
    bool consume = true,
  }) => _send<HistoryPageProgress>((
    bytes: bytes,
    offset: offset,
    resumable: resumable,
    expectedTotal: expectedTotal,
    consume: consume,
  ), bytes.length);

  Future<List<String>> missingParents() => _send<List<String>>(_Query.missingParents);
  Future<int?> addParents(Uint8List bytes, List<String> ids, int start) =>
      _send<int?>((bytes: bytes, ids: ids, start: start), bytes.length);
  Future<ViewingHistory> finish() => _send<ViewingHistory>(_Query.finish);

  Future<T> _send<T>(Object request, [int length = 0]) async {
    if (_closed || _busy) throw StateError('History session unavailable');
    _busy = true;
    try {
      _bytes += length;
      // A full page normally crosses this threshold. Avoid isolate startup for
      // a small library, and promote the existing snapshot only once.
      if (const bool.fromEnvironment('dart.library.io') &&
          !_spawnFailed &&
          _worker == null &&
          (_background ?? _bytes >= 32768)) {
        await _start();
      }
      if (_closed) throw StateError('History session closed');
      if (_local != null) return _local!.handle(request) as T;
      _commands!.send(request);
      final reply = await _next() as (int, Object?);
      _rustPages = reply.$1;
      return reply.$2 as T;
    } catch (_) {
      // Never send server data or the original parsing exception to callers.
      throw StateError('Unable to process viewing history');
    } finally {
      _busy = false;
    }
  }

  Future<void> _start() async {
    final port = _port = ReceivePort();
    final replies = _replies = StreamIterator<dynamic>(port);
    try {
      final worker = await Isolate.spawn(
        _historyWorker,
        (port.sendPort, _local!, _libraryPath),
        onError: port.sendPort,
        onExit: port.sendPort,
        debugName: 'JMS viewing history',
      );
      if (_closed) {
        worker.kill();
        return;
      }
      _worker = worker;
      if (!await replies.moveNext() || _closed) throw StateError('No history worker');
      _commands = replies.current as SendPort;
      _local = null;
    } catch (_) {
      // No requests have been sent yet. Preserve the local snapshot and avoid
      // retrying startup on every page. Benchmarks require a real worker.
      port.close();
      _worker?.kill();
      _worker = null;
      _spawnFailed = true;
      if (_background == true) rethrow;
    }
  }

  Future<Object> _next() async {
    final replies = _replies!;
    if (!await replies.moveNext() || _closed || replies.current == null || replies.current is List) {
      close();
      throw StateError('History worker stopped');
    }
    return replies.current as Object;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _port?.close();
    // Cancel the reader immediately. Once a page is in flight, let its FFI
    // buffers be released in finally before the worker exits.
    if (_commands == null) {
      _worker?.kill();
    } else {
      _commands!.send(null);
      _commands = null;
    }
    _worker = null;
    _local = null;
  }
}

void _historyWorker((SendPort, _HistoryState, String?) init) {
  final (replies, state, libraryPath) = init;
  final commands = ReceivePort();
  replies.send(commands.sendPort);
  void Function()? release;
  var first = true;
  commands.listen((dynamic request) {
    if (request == null) {
      commands.close();
      release?.call();
      return;
    }
    try {
      if (first) {
        first = false;
        final decoder = native.openDecoder(libraryPath);
        state.decoder = decoder?.decode;
        release = decoder?.close;
      }
      final result = state.handle(request as Object);
      replies.send((state.rustPages, result));
    } catch (_) {
      // A malformed optional series response can be ignored by the loader.
      replies.send(false);
    }
  });
}

typedef _HistoryRow = ({
  String? id,
  BaseItemKind? type,
  String? name,
  String? seriesId,
  String? seriesName,
  int? runTimeTicks,
  List<String> genres,
  bool? played,
  int? playbackPositionTicks,
  int? playCount,
  DateTime? lastPlayedDate,
});
typedef _HistoryPage = ({int? start, int? total, List<_HistoryRow> items});

_HistoryRow _readRow(Map<String, dynamic> row) {
  final data = row['UserData'] == null ? null : UserItemDataDto.fromJson(row['UserData'] as Map<String, dynamic>);
  return (
    id: row['Id'] as String?,
    type: baseItemKindNullableFromJson(row['Type']),
    name: row['Name'] as String?,
    seriesId: row['SeriesId'] as String?,
    seriesName: row['SeriesName'] as String?,
    runTimeTicks: (row['RunTimeTicks'] as num?)?.toInt(),
    genres: row['Genres'] == null ? const <String>[] : List<String>.from(row['Genres'] as List),
    played: data?.played,
    playbackPositionTicks: data?.playbackPositionTicks,
    playCount: data?.playCount,
    lastPlayedDate: data?.lastPlayedDate,
  );
}

/// ABI v1 projects only the fields needed here. Parsed instants remain UTC
/// until the same Dart calendar code converts them to the device's local time.
_HistoryRow _projectedRow(List<dynamic> row) {
  if (row.length != 11) throw const FormatException();
  final instant = row[10];
  return (
    id: row[0] as String?,
    type: const [null, BaseItemKind.movie, BaseItemKind.episode, BaseItemKind.series][row[1] as int],
    name: row[2] as String?,
    seriesId: row[3] as String?,
    seriesName: row[4] as String?,
    runTimeTicks: row[5] as int?,
    genres: List<String>.from(row[6] as List),
    played: row[7] as bool?,
    playbackPositionTicks: row[8] as int?,
    playCount: row[9] as int?,
    lastPlayedDate: switch (instant) {
      null => null,
      int micros => DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true),
      _ => DateTime.parse(instant as String),
    },
  );
}

class _HistoryState {
  final snapshot = _Snapshot();
  final seen = <String>{};
  // Reuse local calendar parts across adjacent pages of bulk marks. Bound
  // this per-load cache even when every play has a different timestamp.
  final times = <DateTime, DateTime>{};
  bool resumable = false;
  int rustPages = 0;
  List<dynamic>? Function(Uint8List)? decoder;

  _HistoryPage _decode(Uint8List bytes) {
    if (decoder != null) {
      try {
        final projected = decoder!(bytes);
        if (projected != null && projected.length == 3) {
          final page = (
            start: projected[0] as int?,
            total: projected[1] as int?,
            items: [for (final row in projected[2] as List) _projectedRow(row as List<dynamic>)],
          );
          rustPages++;
          return page;
        }
      } catch (_) {
        // Retry the original bytes before mutating the snapshot.
      }
    }
    final page = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    return (
      start: (page['StartIndex'] as num?)?.toInt(),
      total: (page['TotalRecordCount'] as num?)?.toInt(),
      items: [for (final row in page['Items'] as List) _readRow(row as Map<String, dynamic>)],
    );
  }

  Object? handle(Object request) => switch (request) {
    _PageRequest page => _addPage(page),
    _ParentRequest parents => _addParents(parents),
    _Query.missingParents => snapshot.missingParents.toList(),
    _Query.finish => snapshot.finish(),
    _ => throw StateError('Unexpected history request'),
  };

  HistoryPageProgress _addPage(_PageRequest request) {
    final page = _decode(request.bytes);
    final count = page.total;
    if ((page.start ?? request.offset) != request.offset ||
        (request.expectedTotal != null && count != request.expectedTotal) ||
        (count != null && count < request.offset + page.items.length)) {
      throw StateError('Incomplete viewing history');
    }
    if (request.consume) {
      if (resumable != request.resumable) {
        resumable = request.resumable;
        seen.clear();
      }
      if (times.length >= 256) times.clear();
      for (final item in page.items) {
        final id = item.id;
        if (id == null || id.isEmpty || !seen.add(id)) throw StateError('Viewing history changed while paging');
        snapshot.add(item, times);
      }
    }
    return (length: page.items.length, total: count);
  }

  int? _addParents(_ParentRequest request) {
    final page = _decode(request.bytes);
    if (page.items.isEmpty || (page.start ?? request.start) != request.start) return null;
    final before = snapshot.parents.length;
    for (final item in page.items) {
      if (item.type == BaseItemKind.series && request.ids.contains(item.id)) {
        snapshot.parents.putIfAbsent(item.id!, () => (item.name, item.genres));
      }
    }
    final next = request.start + page.items.length;
    return (page.total ?? next) <= next || before == snapshot.parents.length ? null : next;
  }
}
