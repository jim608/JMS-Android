import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart'
    show SyncPlayUserAccessType;
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/video_player/components/syncplay_dialog.dart';
import 'package:jms/widgets/shared/selectable_icon_button.dart';
import 'package:jms/widgets/shared/syncplay_home_entry.dart';

/// Start from the selected title rather than opening the normal player first.
/// The room prepares its own compatible player without changing the TV default.
class SyncPlayItemButton extends ConsumerWidget {
  const SyncPlayItemButton({
    required this.item,
    this.showLabel = false,
    super.key,
  });

  final ItemBaseModel item;
  final bool showLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(userProvider);
    final policy = account?.policy;
    if (account == null ||
        account.credentials.deviceId.isEmpty ||
        account.credentials.token.isEmpty ||
        policy?.isDisabled == true ||
        policy?.enableMediaPlayback == false ||
        policy?.syncPlayAccess == SyncPlayUserAccessType.none ||
        policy?.syncPlayAccess == SyncPlayUserAccessType.joingroups ||
        !item.playAble ||
        item.id.isEmpty) {
      return const SizedBox.shrink();
    }

    final title = SyncPlayStrings.of(context).title;
    return SyncPlayHomeEntry(
      createItemId: item.id,
      builder: (context, open) {
        final button = SelectableIconButton(
          icon: Icons.group_outlined,
          label: showLabel ? title : null,
          refreshOnEnd: false,
          onPressed: () {
            open();
          },
        );
        return showLabel ? button : Tooltip(message: title, child: button);
      },
    );
  }
}
