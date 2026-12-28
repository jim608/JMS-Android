import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:extended_image/extended_image.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/models/book_model.dart';
import 'package:jms/providers/book_viewer_provider.dart';
import 'package:jms/providers/items/book_details_provider.dart';
import 'package:jms/providers/settings/book_viewer_settings_provider.dart';
import 'package:jms/screens/book_viewer/book_viewer_chapters.dart';
import 'package:jms/screens/book_viewer/book_viewer_settings.dart';
import 'package:jms/screens/shared/default_title_bar.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/input_handler.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/throttler.dart';
import 'package:jms/widgets/shared/jms_slider.dart';

class BookViewController extends ValueNotifier<bool> {
  BookViewController(int page) : pager = ExtendedPageController(initialPage: page, keepPage: false), super(true);
  final ExtendedPageController pager;
  final _throttler = Throttler(duration: const Duration(milliseconds: 130));

  void toggleControls({bool? value}) {
    this.value = value ?? !this.value;
    SystemChrome.setEnabledSystemUIMode(this.value ? SystemUiMode.edgeToEdge : SystemUiMode.leanBack);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
    );
  }

  void previousPage() => _step(-1);
  void nextPage() => _step(1);
  void _step(int delta) {
    if (!pager.hasClients) return;
    _throttler.run(() {
      if (pager.positions.length != 1) return;
      final context = pager.position.context.storageContext;
      final target = (pager.page?.round() ?? 0) + delta;
      if (MediaQuery.disableAnimationsOf(context)) {
        pager.jumpToPage(target);
      } else {
        pager.animateToPage(target, duration: InterfaceMotion.feedback, curve: InterfaceMotion.curve);
      }
    });
  }

  @override
  void dispose() {
    pager.dispose();
    super.dispose();
  }
}

class BookViewerControls extends ConsumerStatefulWidget {
  const BookViewerControls({
    required this.provider,
    required this.controller,
    required this.book,
    required this.previous,
    required this.next,
    required this.pageCount,
    required this.hasChapters,
    super.key,
  });
  final StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider;
  final BookViewController controller;
  final BookModel book;
  final BookModel? previous;
  final BookModel? next;
  final int pageCount;
  final bool hasChapters;

  @override
  ConsumerState<BookViewerControls> createState() => _BookViewerControlsState();
}

class _BookViewerControlsState extends ConsumerState<BookViewerControls> {
  int? _preview;
  BookViewController get controls => widget.controller;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final left = key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.keyA;
    final right = key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.keyD;
    if (left || right) {
      final rtl = ref.read(bookViewerSettingsProvider).readDirection == ReadDirection.rightToLeft;
      right != rtl ? controls.nextPage() : controls.previousPage();
    } else if (key == LogicalKeyboardKey.keyF && event is KeyDownEvent) {
      controls.toggleControls();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final rtl = ref.watch(bookViewerSettingsProvider.select((s) => s.readDirection == ReadDirection.rightToLeft));
    final current = ref.watch(bookViewerProvider.select((s) => s.currentPage));
    final page = (_preview ?? current).clamp(1, widget.pageCount);
    final l = context.localized;
    return InputHandler(
      onKeyEvent: _onKey,
      child: ValueListenableBuilder(
        valueListenable: controls,
        builder: (_, visible, child) => IgnorePointer(
          ignoring: !visible,
          child: ExcludeFocus(
            excluding: !visible,
            child: AnimatedOpacity(duration: InterfaceMotion.of(context), opacity: visible ? 1 : 0, child: child),
          ),
        ),
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ColoredBox(
                color: Colors.black54,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (AdaptiveLayout.of(context).isDesktop)
                      const DefaultTitleBar(height: 44, brightness: Brightness.dark),
                    Row(
                      children: [
                        const BackButton(),
                        Expanded(
                          child: Text(
                            widget.book.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ],
                ),
              ),
              ColoredBox(
                color: Colors.black54,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _chapterButton(rtl ? widget.next : widget.previous, rtl),
                        _pageLabel(rtl ? widget.pageCount : page),
                        Expanded(
                          child: Transform.flip(
                            flipX: rtl,
                            child: JmsSlider(
                              min: 1,
                              max: widget.pageCount.toDouble(),
                              divisions: widget.pageCount - 1,
                              value: page.toDouble(),
                              onChanged: (value) => setState(() => _preview = value.round()),
                              onChangeEnd: (value) {
                                setState(() => _preview = null);
                                if (controls.pager.hasClients) controls.pager.jumpToPage(value.round());
                              },
                            ),
                          ),
                        ),
                        _pageLabel(rtl ? page : widget.pageCount),
                        _chapterButton(rtl ? widget.previous : widget.next, !rtl),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton(
                          tooltip: l.page(1),
                          onPressed: () => controls.pager.jumpToPage(1),
                          icon: Icon(rtl ? Icons.last_page : Icons.first_page),
                        ),
                        IconButton(
                          tooltip: l.settings,
                          onPressed: () => showBookViewerSettings(context),
                          icon: const Icon(IconsaxPlusLinear.setting_2),
                        ),
                        IconButton(
                          tooltip: l.chapter(2),
                          onPressed: !widget.hasChapters
                              ? null
                              : () => showBookViewerChapters(
                                  context,
                                  widget.provider,
                                  onPressed: (book) {
                                    if (!mounted) return;
                                    Navigator.of(context).pop();
                                    ref.read(bookViewerProvider.notifier).fetchBook(book);
                                  },
                                ),
                          icon: const Icon(IconsaxPlusLinear.bookmark_2),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pageLabel(int value) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .17),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text('$value', style: Theme.of(context).textTheme.titleMedium),
      ),
    ),
  );

  Widget _chapterButton(BookModel? chapter, bool next) {
    final l = context.localized;
    final label = next ? l.nextChapter : l.prevChapter;
    final rtl = ref.read(bookViewerSettingsProvider).readDirection == ReadDirection.rightToLeft;
    return IconButton(
      tooltip: chapter == null ? label : '$label · ${chapter.name}',
      onPressed: chapter == null ? null : () => ref.read(bookViewerProvider.notifier).fetchBook(chapter),
      icon: Icon(next != rtl ? IconsaxPlusLinear.forward : IconsaxPlusLinear.backward),
    );
  }
}
