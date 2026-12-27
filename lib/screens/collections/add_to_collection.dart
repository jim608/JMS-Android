import 'package:material_ui/material_ui.dart';

import 'package:jms/models/boxset_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/collections_provider.dart';
import 'package:jms/screens/shared/adaptive_dialog.dart';
import 'package:jms/screens/shared/media_list_picker.dart';

Future<void> addItemToCollection(BuildContext context, List<ItemBaseModel> item) => showDialogAdaptive(
  context: context,
  builder: (context) => AddToCollection(items: item),
);

class AddToCollection extends StatelessWidget {
  final List<ItemBaseModel> items;
  const AddToCollection({required this.items, super.key});

  @override
  Widget build(BuildContext context) =>
      MediaListPicker<BoxSetModel>(items: items, provider: collectionsProvider, playlist: false);
}
