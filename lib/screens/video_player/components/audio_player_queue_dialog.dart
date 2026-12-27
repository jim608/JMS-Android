import 'package:material_ui/material_ui.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/screens/video_player/components/queue_sections.dart';

export 'package:jms/screens/video_player/components/queue_sections.dart' show QueueSectionReorderCallback;

void showAudioQueueDialog(
  BuildContext context, {
  required QueueSectionReorderCallback onSectionReorder,
  required Function(ItemBaseModel item) playSelected,
}) {
  showDialog(
    useSafeArea: true,
    useRootNavigator: true,
    context: context,
    builder: (context) {
      return Dialog(
        child: AudioQueueDialog(onSectionReorder: onSectionReorder, playSelected: playSelected),
      );
    },
  );
}

class AudioQueueDialog extends StatelessWidget {
  final QueueSectionReorderCallback onSectionReorder;
  final Function(ItemBaseModel item) playSelected;

  const AudioQueueDialog({super.key, required this.onSectionReorder, required this.playSelected});

  @override
  Widget build(BuildContext context) =>
      PlaybackQueuePanel(onSectionReorder: onSectionReorder, playSelected: playSelected);
}
