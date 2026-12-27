import 'package:jms/models/book_model.dart';
import 'package:jms/providers/book_viewer_provider.dart';
import 'package:jms/providers/items/book_details_provider.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/modal_side_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

Future<void> showBookViewerChapters(
  BuildContext context,
  StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider, {
  Function(BookModel book)? onPressed,
}) async {
  if (AdaptiveLayout.of(context).isDesktop) {
    return showModalSideSheet(
      context,
      content: BookViewerChapters(provider: provider, onPressed: onPressed),
    );
  } else {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => BookViewerChapters(provider: provider, onPressed: onPressed),
    );
  }
}

class BookViewerChapters extends ConsumerWidget {
  final StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider;
  final Function(BookModel book)? onPressed;
  const BookViewerChapters({required this.provider, this.onPressed, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentId = ref.watch(bookViewerProvider.select((value) => value.book?.id));
    final chapters = ref.watch(provider.select((value) => value.chapters));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(context.localized.chapter(2), style: Theme.of(context).textTheme.titleLarge),
          ),
        ),
        const Divider(),
        Expanded(
          child: ListView.builder(
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
            itemCount: chapters.length,
            itemBuilder: (context, index) {
              final book = chapters[index];
              final current = book.id == currentId;
              return Card(
                elevation: current ? 10 : 3,
                child: ListTile(
                  minTileHeight: 80,
                  selected: current,
                  leading: SizedBox.square(dimension: 56, child: JmsImage(image: book.getPosters?.primary)),
                  title: Text(book.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: Icon(current ? Icons.visibility_rounded : Icons.read_more_rounded),
                  onTap: current || onPressed == null ? null : () => onPressed!(book),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
