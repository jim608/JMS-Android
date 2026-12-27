import 'package:material_ui/material_ui.dart';

import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/playlist_provider.dart';
import 'package:jms/screens/shared/adaptive_dialog.dart';
import 'package:jms/screens/shared/media_list_picker.dart';

Future<void> addItemToPlaylist(BuildContext context, List<ItemBaseModel> item) async {
  PlaylistModel? destination;
  await showDialogAdaptive(
    context: context,
    builder: (context) => AddToPlaylist(items: item, onOpen: (group) => destination = group),
  );
  if (context.mounted) await destination?.navigateTo(context);
}

class AddToPlaylist extends StatelessWidget {
  final List<ItemBaseModel> items;
  final ValueChanged<PlaylistModel>? onOpen;
  const AddToPlaylist({required this.items, this.onOpen, super.key});

  @override
  Widget build(BuildContext context) =>
      MediaListPicker<PlaylistModel>(items: items, provider: playlistProvider, playlist: true, onOpen: onOpen);
}
