import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/screens/shared/flat_button.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/horizontal_list.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';

void showPlayerChapterDialogue(
  BuildContext context, {
  required List<Chapter> chapters,
  required ValueChanged<Chapter> onChapterTapped,
  required Duration currentPosition,
}) {
  if (chapters.isEmpty) return;
  final current = chapters.lastIndexWhere((chapter) => chapter.startPosition < currentPosition);
  showDialog(
    context: context,
    builder: (context) => Dialog(
      backgroundColor: JmsCinematicStyle.panelColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: const BorderSide(color: Colors.white12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final height = (bounds.maxHeight - 64).clamp(96.0, 200.0);
            final width = math.min(height * 16 / 9, math.max(1.0, bounds.maxWidth - 32));
            final pixels = (width * MediaQuery.devicePixelRatioOf(context)).ceil();
            final theme = Theme.of(context);
            return SingleChildScrollView(
              primary: false,
              child: HorizontalList(
                label: context.localized.chapter(2),
                height: height,
                startIndex: math.max(0, current),
                items: chapters,
                itemBuilder: (context, index) {
                  final chapter = chapters[index];
                  return SizedBox(
                    width: width,
                    child: Card(
                      clipBehavior: Clip.hardEdge,
                      color: Colors.black,
                      child: FlatButton(
                        onTap: () {
                          Navigator.of(context).pop();
                          onChapterTapped(chapter);
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (chapter.imageData != null || chapter.imageUrl.isNotEmpty)
                              Image(
                                image: ResizeImage.resizeIfNeeded(pixels, null, chapter.imageProvider),
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
                              ),
                            Align(
                              alignment: AlignmentDirectional.bottomStart,
                              child: Card(
                                color: index == current ? theme.colorScheme.onPrimary : null,
                                margin: const EdgeInsets.all(8),
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Text(
                                    chapter.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
      ),
    ),
  );
}
