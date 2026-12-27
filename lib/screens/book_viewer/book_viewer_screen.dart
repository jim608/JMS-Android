import 'package:extended_image/extended_image.dart';
import 'package:jms/models/book_model.dart';
import 'package:jms/providers/book_viewer_provider.dart';
import 'package:jms/providers/items/book_details_provider.dart';
import 'package:jms/providers/settings/book_viewer_settings_provider.dart';
import 'package:jms/screens/book_viewer/book_viewer_controls.dart';
import 'package:jms/screens/book_viewer/book_viewer_reader.dart'
    if (dart.library.js_interop) 'package:jms/screens/book_viewer/book_viewer_reader_web.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/services/playback/screen_awake.dart';
import 'package:flutter/services.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

Future<void> openBookViewer(
  BuildContext context,
  StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider, {
  int? initialPage,
}) async {
  return showDialog(
    context: context,
    useRootNavigator: true,
    useSafeArea: false,
    builder: (context) => Dialog.fullscreen(
      child: BookViewerScreen(initialPage: initialPage ?? 0, provider: provider),
    ),
  );
}

class BookViewerScreen extends ConsumerStatefulWidget {
  final int initialPage;
  final StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider;
  const BookViewerScreen({required this.provider, this.initialPage = 0, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _BookViewerScreenState();
}

class _BookViewerScreenState extends ConsumerState<BookViewerScreen> {
  final _screen = ScreenAwake.shared.request();
  late final String? _firstBook;

  @override
  void initState() {
    super.initState();
    _firstBook = ref.read(bookViewerProvider).book?.id;
    _screen.setActive(true);
    Future.microtask(() {
      if (mounted) ref.read(bookViewerSettingsProvider.notifier).setSavedBrightness();
    });
  }

  @override
  void dispose() {
    _screen.dispose();
    ScreenBrightness().resetApplicationScreenBrightness();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (book, pages, loading) = ref.watch(bookViewerProvider.select((s) => (s.book, s.pages, s.loading)));
    final l10n = context.localized;
    return Theme(
      data: ThemesData.of(context).dark,
      child: PopScope(
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) ref.read(bookViewerProvider.notifier).stopPlayback();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: book != null && pages.isNotEmpty
              ? _ReadingPages(
                  key: ObjectKey(pages),
                  provider: widget.provider,
                  book: book,
                  pages: pages,
                  initialPage: book.id == _firstBook ? widget.initialPage.clamp(0, pages.length) : 0,
                )
              : SafeArea(
                  child: Column(
                    children: [
                      const Align(alignment: AlignmentDirectional.centerStart, child: BackButton()),
                      if (book != null)
                        Expanded(
                          child: Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                children: [
                                  if (loading)
                                    const CircularProgressIndicator()
                                  else
                                    const Icon(Icons.menu_book_rounded),
                                  const SizedBox(height: 12),
                                  Text(loading ? l10n.loading : l10n.errorOpeningMedia, textAlign: TextAlign.center),
                                  Text(
                                    book.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                  ),
                                  if (!loading)
                                    FilledButton.icon(
                                      onPressed: () => ref.read(bookViewerProvider.notifier).fetchBook(book),
                                      icon: const Icon(Icons.refresh),
                                      label: Text(l10n.retry),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

// A replacement chapter owns a fresh controller. It never jumps through the
// outgoing chapter's scroll position while the next archive is loading.
class _ReadingPages extends ConsumerStatefulWidget {
  const _ReadingPages({
    required super.key,
    required this.book,
    required this.pages,
    required this.provider,
    required this.initialPage,
  });
  final BookModel book;
  final List<String> pages;
  final StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider;
  final int initialPage;

  @override
  ConsumerState<_ReadingPages> createState() => _ReadingPagesState();
}

class _ReadingPagesState extends ConsumerState<_ReadingPages> {
  late final controls = BookViewController(widget.initialPage);
  late double lastScale = ref.read(bookViewerSettingsProvider).initZoomState == InitZoomState.contained ? 1 : 1.75;
  bool outOfRange = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(ref.read(bookViewerProvider).pages, widget.pages)) {
        ref.read(bookViewerProvider.notifier).updatePlayback(widget.initialPage);
      }
    });
  }

  @override
  void dispose() {
    controls.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(bookViewerSettingsProvider);
    final chapters = ref.watch(widget.provider.select((s) => s.chapters));
    final index = chapters.indexWhere((c) => c.id == widget.book.id);
    final prev = index > 0 ? chapters[index - 1] : null;
    final next = index < 0 ? null : chapters.elementAtOrNull(index + 1);
    return Stack(
      fit: StackFit.expand,
      children: [
        ExtendedImageGesturePageView.builder(
          itemCount: widget.pages.length + 2,
          controller: controls.pager,
          canScrollPage: (gesture) => !settings.disableScrollOnZoom || (gesture?.totalScale ?? 1) <= 1,
          onPageChanged: (page) {
            final boundary = page == 0 || page > widget.pages.length;
            if (outOfRange != boundary) controls.toggleControls(value: outOfRange = boundary);
            ref.read(bookViewerProvider.notifier).updatePlayback(page);
          },
          reverse: settings.readDirection == ReadDirection.rightToLeft,
          itemBuilder: (context, page) {
            if (page == 0) return _edge(context, prev, false);
            if (page > widget.pages.length) return _edge(context, next, true);
            return BookViewerReader(
              index: page,
              pages: widget.pages,
              bookViewSettings: settings,
              previousPage: controls.previousPage,
              nextPage: controls.nextPage,
              viewController: controls,
              lastScale: lastScale,
              newScale: (scale) => lastScale = scale,
            );
          },
        ),
        BookViewerControls(
          provider: widget.provider,
          controller: controls,
          previous: prev,
          next: next,
          book: widget.book,
          pageCount: widget.pages.length,
          hasChapters: chapters.length > 1,
        ),
      ],
    );
  }

  Widget _edge(BuildContext context, BookModel? adjacent, bool end) {
    final l = context.localized;
    final page = end ? widget.pages.length : 1;
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 64, 16, 132),
          child: Column(
            children: [
              Text(
                widget.book.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: () => controls.pager.jumpToPage(page),
                icon: Icon(end ? Icons.last_page : Icons.first_page),
                label: Text(l.page(page)),
              ),
              if (adjacent != null) ...[
                const SizedBox(height: 12),
                Text(end ? l.nextChapter : l.prevChapter),
                const SizedBox(height: 4),
                FilledButton(
                  onPressed: () => ref.read(bookViewerProvider.notifier).fetchBook(adjacent),
                  child: Text(adjacent.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
