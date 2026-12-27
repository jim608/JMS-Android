import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/seerr/seerr_dashboard_model.dart';
import 'package:jms/providers/seerr_user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/seerr/widgets/seerr_request_popup.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';

Widget seerrCardButton(
  BuildContext context,
  WidgetRef ref,
  SeerrDashboardPosterModel poster, {
  required Widget child,
  bool requestBanner = false,
  ValueChanged<SeerrDashboardPosterModel>? onTap,
  ValueChanged<bool>? onFocusChanged,
  Widget Function(VoidCallback request)? requestShortcut,
  List<Widget> overlays = const [],
}) {
  final tv = poster.type == SeerrMediaType.tvshow;
  bool allowed(SeerrUserModel? user) => user?.canRequestMedia(isTv: tv) ?? true;
  final canManage = poster.hasDisplayStatus || poster.id.isNotEmpty;
  // Banners allow further requests (e.g. other seasons) even with a status.
  final canRequest = (requestBanner || !poster.hasDisplayStatus) && ref.watch(seerrUserProvider.select(allowed));
  late final local = poster.itemBaseModel;
  final hasMenu = canManage || canRequest || local != null;

  void manage() {
    if (!context.mounted) return;
    context.router.push(SeerrDetailsRoute(mediaType: tv ? 'tvshow' : 'movie', tmdbId: poster.tmdbId, poster: poster));
  }

  void open() {
    if (!context.mounted) return;
    final item = local;
    if (item == null) {
      manage();
    } else {
      item.navigateTo(context);
    }
  }

  Future<void> request() async {
    if (context.mounted && allowed(ref.read(seerrUserProvider))) await openSeerrRequestPopup(context, poster);
  }

  // Resolve the Jellyfin model and menu widgets only when the card is used.
  List<ItemAction> actions() => [
    if (canManage)
      ItemActionButton(
        icon: const Icon(IconsaxPlusBold.folder_open),
        label: Text(context.localized.manageRequest),
        action: manage,
      ),
    if (canRequest)
      ItemActionButton(icon: const Icon(IconsaxPlusBold.add), label: Text(context.localized.request), action: request),
    if (local case final item?)
      ItemActionButton(icon: Icon(item.type.icon), label: Text(context.localized.showDetails), action: open),
  ];

  void showSheet() {
    final menu = actions();
    showBottomSheetPill(
      context: context,
      content: (sheet, _) =>
          Column(mainAxisSize: MainAxisSize.min, children: menu.listTileItems(sheet, useIcons: true)),
    );
  }

  final radius = JmsTheme.smallShape.borderRadius;
  return FocusButton(
    onTap: onTap == null ? open : () => onTap(poster),
    onFocusChanged: onFocusChanged,
    onLongPress: hasMenu ? showSheet : null,
    onSecondaryTapDown: hasMenu ? (tap) => showItemContextMenu(context, ref, tap.globalPosition, actions()) : null,
    focusedOverlays: [
      if (canRequest && requestShortcut != null && AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer)
        requestShortcut(request),
    ],
    overlays: overlays,
    child: Container(
      decoration: BoxDecoration(borderRadius: radius, color: Theme.of(context).colorScheme.surfaceContainer),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(width: 1, color: Colors.white.withAlpha(45)),
      ),
      clipBehavior: Clip.hardEdge,
      child: child,
    ),
  );
}
