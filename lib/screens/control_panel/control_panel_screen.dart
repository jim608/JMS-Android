import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/settings_scaffold.dart';
import 'package:jms/screens/settings/widgets/settings_label_divider.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/jms_smooth_scroll.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/theme_extensions.dart';
import 'package:jms/widgets/shared/tab_back_gesture.dart';

@RoutePage()
class ControlPanelScreen extends ConsumerStatefulWidget {
  const ControlPanelScreen({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ControlPanelScreenState();
}

class _ControlPanelScreenState extends ConsumerState<ControlPanelScreen> {
  final scrollController = JmsSmoothScrollController();

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AutoTabsRouter(
      builder: (context, content) {
        checkForNullIndex(context);
        return PopScope(
          canPop: context.tabsRouter.activeIndex == 0 || AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) {
              context.tabsRouter.setActiveIndex(0);
            }
          },
          child: AdaptiveLayout.layoutModeOf(context) == LayoutMode.single
              ? Card(
                  elevation: 0,
                  child: SinglePaneTabs(
                    showDetail: context.tabsRouter.activeIndex != 0,
                    onBack: () => context.tabsRouter.setActiveIndex(0),
                    menu: _leftPane(context),
                    detail: content,
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 2, child: _leftPane(context)),
                    Expanded(
                      flex: 3,
                      child: content,
                    ),
                  ],
                ),
        );
      },
    );
  }

  void checkForNullIndex(BuildContext context) {
    if (AdaptiveLayout.layoutModeOf(context) != LayoutMode.dual || context.tabsRouter.activeIndex != 0) return;
    WidgetsBinding.instance.endOfFrame.then((_) {
      if (context.mounted &&
          AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual &&
          context.tabsRouter.activeIndex == 0) {
        context.tabsRouter.navigate(const ControlDashboardRoute());
      }
    });
  }

  Widget _leftPane(BuildContext context) {
    void navigateTo(PageRouteInfo route) => context.tabsRouter.navigate(route);

    bool containsRoute(PageRouteInfo route) =>
        AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual && context.tabsRouter.current.name == route.routeName;

    return Padding(
      padding: EdgeInsetsDirectional.only(start: AdaptiveLayout.of(context).sideBarWidth),
      child: Container(
        color: context.colors.surface,
        child: SettingsScaffold(
          label: context.localized.controlPanel,
          scrollController: scrollController,
          showBackButtonNested: true,
          showUserIcon: true,
          items: [
            SettingsLabelDivider(label: context.localized.server),
            SettingsListTile(
              label: Text(context.localized.dashboard),
              subLabel: Text(context.localized.dashboardDesc),
              autoFocus: true,
              selected: containsRoute(const ControlDashboardRoute()),
              icon: IconsaxPlusLinear.data_2,
              onTap: () => navigateTo(const ControlDashboardRoute()),
            ),
            SettingsListTile(
              label: Text(context.localized.server),
              subLabel: Text(context.localized.controlPanelServerDesc),
              selected: containsRoute(const ControlServerRoute()),
              icon: IconsaxPlusLinear.barcode,
              onTap: () => navigateTo(const ControlServerRoute()),
            ),
            SettingsListTile(
              label: Text(context.localized.users),
              selected: containsRoute(const ControlUsersRoute()),
              icon: IconsaxPlusLinear.user,
              onTap: () => navigateTo(const ControlUsersRoute()),
            ),
            SettingsLabelDivider(label: context.localized.library(2)),
            SettingsListTile(
              label: Text(context.localized.library(2)),
              selected: containsRoute(const ControlLibrariesRoute()),
              icon: IconsaxPlusLinear.book,
              onTap: () => navigateTo(const ControlLibrariesRoute()),
            ),
            SettingsListTile(
              label: Text(context.localized.liveTV),
              subLabel: Text(context.localized.liveTvManageTunersEpg),
              selected: containsRoute(const ControlLiveTvRoute()),
              icon: IconsaxPlusLinear.video_circle,
              onTap: () => navigateTo(const ControlLiveTvRoute()),
            ),
            SettingsLabelDivider(label: context.localized.advanced),
            SettingsListTile(
              label: Text(context.localized.plannedTasks),
              selected: containsRoute(const ControlActiveTasksRoute()),
              icon: IconsaxPlusLinear.timer_1,
              onTap: () => navigateTo(const ControlActiveTasksRoute()),
            ),
          ],
        ),
      ),
    );
  }
}
