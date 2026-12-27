import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:chopper/chopper.dart';
import 'package:extended_image/extended_image.dart' show clearMemoryImageCache;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path_provider/path_provider.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/book_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';

class BookViewerModel {
  final BookModel? book;
  final bool loading;
  final List<String> pages;
  final int currentPage;
  const BookViewerModel({this.book, this.loading = false, this.pages = const [], this.currentPage = 0});

  int get clampedCurrentPage => currentPage.clamp(0, pages.length);
}

final bookViewerProvider = StateNotifierProvider<BookViewerNotifier, BookViewerModel>((ref) {
  ref.watch(userProvider.select((user) => (user?.id, user?.credentials)));
  ref.watch(serverUrlProvider);
  return BookViewerNotifier(ref);
});

class BookViewerNotifier extends StateNotifier<BookViewerModel> {
  BookViewerNotifier(this.ref) : super(const BookViewerModel()) {
    // Entering private mode also cancels queued writes from a closing chapter.
    ref.listen(incognitoModeProvider, (_, enabled) {
      if (enabled && ref.read(userProvider)?.incognitoMode == null) _privacyEpoch++;
    });
    ref.listen(userProvider.select((user) => user?.incognitoMode), (_, override) {
      if (override ?? ref.read(incognitoModeProvider)) _privacyEpoch++;
    });
  }

  final Ref ref;
  late final JellyService api = ref.read(jellyApiProvider);
  Directory? _directory;
  int _revision = 0;
  int _privacyEpoch = 0;
  int? _publicAt;
  Future<List<String>?>? _opening;
  Future<Response?>? _saving;

  Future<List<String>?> fetchBook(BookModel? book) {
    if (book == null) return stopPlayback().then((_) => null);
    if (state.loading && state.book?.id == book.id && _opening != null) return _opening!;
    final previous = _replace(BookViewerModel(book: book, loading: true));
    return _opening = _open(book, _revision, previous);
  }

  Future<List<String>?> _open(BookModel book, int revision, Future<Response?> previous) async {
    bool current() => mounted && _revision == revision;
    Directory? pending;
    try {
      final response = await api.itemsItemIdDownloadGet(itemId: book.id);
      if (!current() || !response.isSuccessful || response.bodyBytes.isEmpty) return null;
      final temp = await getTemporaryDirectory();
      if (!current()) return null;
      pending = await temp.createTemp('jms-reader-');
      if (!current()) return null;
      final pages = await compute(_extractPages, (pending.path, response.bodyBytes));
      if (!current() || pages.isEmpty) return null;
      _directory = pending;
      pending = null;
      state = BookViewerModel(book: book, pages: pages);
      return pages;
    } catch (_) {
      return null;
    } finally {
      if (current()) {
        _opening = null;
        if (state.loading) state = BookViewerModel(book: book);
      }
      if (pending != null) await _remove(pending);
      // A slow save may finish after the new pages are displayed.
      await previous;
    }
  }

  Future<Response?> updatePlayback(int page) async {
    if (state.pages.isEmpty) return null;
    final value = page.clamp(0, state.pages.length);
    if (value == state.currentPage) return null;
    state = BookViewerModel(book: state.book, pages: state.pages, currentPage: value);
    if (_publicAt != _privacyEpoch) return null;
    return _saving ??= _saveProgress(_revision);
  }

  // Serialize progress for the same book and skip intermediate pages when a
  // reader turns several pages faster than Jellyfin can acknowledge them.
  Future<Response?> _saveProgress(int revision) async {
    try {
      while (mounted && _revision == revision && _publicAt == _privacyEpoch) {
        final page = state;
        final result = await _report(page);
        if (!mounted || page.currentPage == state.currentPage) return result;
      }
      return null;
    } finally {
      if (_revision == revision) _saving = null;
    }
  }

  bool get _canReport => mounted && !ref.read(incognitoProvider);

  Future<Response?> _report(BookViewerModel page) async {
    if (!_canReport) return null;
    try {
      return await api.sessionsPlayingStoppedPost(
        body: PlaybackStopInfo(
          itemId: page.book!.id,
          mediaSourceId: page.book!.id,
          positionTicks: page.clampedCurrentPage * 10000,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<Response?> stopPlayback() => _replace(const BookViewerModel());

  Future<Response?> _replace(BookViewerModel next) async {
    final old = state;
    final directory = _directory;
    final saving = _saving;
    final oldEpoch = _publicAt;
    _publicAt = next.book != null && !ref.read(incognitoProvider) ? _privacyEpoch : null;
    _revision++;
    _directory = null;
    _opening = null;
    _saving = null;
    state = next;
    if (directory == null) return null;
    final cleanup = _remove(directory);
    try {
      await saving;
      bool canFinish() => oldEpoch == _privacyEpoch && _canReport && old.book?.id != state.book?.id;
      if (old.currentPage == 0 || !canFinish()) return null;
      final complete = old.clampedCurrentPage == old.pages.length;
      final id = old.book!.id;
      if (!complete) await ref.read(userProvider.notifier).markAsPlayed(false, id);
      if (!canFinish()) return null;
      final response = await _report(old);
      if (complete && canFinish()) await ref.read(userProvider.notifier).markAsPlayed(true, id);
      return response;
    } catch (_) {
      return null;
    } finally {
      await cleanup;
    }
  }

  @override
  void dispose() {
    if (_directory case final directory?) unawaited(_remove(directory));
    super.dispose();
  }

  Future<void> _remove(Directory directory) async {
    clearMemoryImageCache(directory.path);
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Temporary storage can also be reclaimed by the OS.
    }
  }
}

// Never use a server ID or the archive's directory layout as an output path.
// Numbered files retain archive order and share one bounded image cache.
List<String> _extractPages((String, Uint8List) input) {
  const images = {'jpg', 'jpeg', 'png', 'gif', 'bmp', 'tiff', 'tif', 'webp'};
  final archive = ZipDecoder().decodeBytes(input.$2);
  final pages = <String>[];
  try {
    for (final entry in archive.files) {
      if (!entry.isFile || entry.isSymbolicLink || entry.size == 0) continue;
      final extension = entry.name.split('.').last.toLowerCase();
      if (!images.contains(extension)) continue;
      final path = '${input.$1}/${pages.length}.$extension';
      final output = OutputFileStream(path);
      try {
        entry.writeContent(output);
        pages.add(path);
      } finally {
        output.closeSync();
      }
    }
    return pages;
  } finally {
    archive.clearSync();
  }
}
