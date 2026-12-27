import 'package:material_ui/material_ui.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/screens/video_player/components/queue_sections.dart';

export 'package:jms/screens/video_player/components/queue_sections.dart' show QueueSectionReorderCallback;

void showFullScreenItemQueue(
  BuildContext context, {
  required List<ItemBaseModel> items,
  QueueSectionReorderCallback? onSectionReorder,
  Function(ItemBaseModel itemStreamModel)? playSelected,
  ItemBaseModel? currentItem,
}) {
  showDialog(
    useSafeArea: false,
    useRootNavigator: true,
    context: context,
    builder: (context) {
      return Dialog(
        child: VideoPlayerQueue(
          items: items,
          currentItem: currentItem,
          onSectionReorder: onSectionReorder,
          playSelected: playSelected,
        ),
      );
    },
  );
}

class VideoPlayerQueue extends StatelessWidget {
  final List<ItemBaseModel> items;
  final ItemBaseModel? currentItem;
  final Function(ItemBaseModel)? playSelected;
  final QueueSectionReorderCallback? onSectionReorder;

  const VideoPlayerQueue({super.key, required this.items, this.currentItem, this.playSelected, this.onSectionReorder});

  @override
  Widget build(BuildContext context) => PlaybackQueuePanel(
    video: true,
    items: items,
    currentItem: currentItem,
    onSectionReorder: onSectionReorder,
    playSelected: playSelected,
  );
}
