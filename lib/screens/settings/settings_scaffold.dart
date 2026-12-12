import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/providers/arguments_provider.dart';
import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/screens/shared/user_icon.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/jms_smooth_scroll.dart';
import 'package:fladder/util/router_extension.dart';

class SettingsScaffold extends ConsumerWidget {
  final String label;
  final ScrollController? scrollController;
  final double itemSpacing;
  final List<Widget> items;
  final List<Widget> bottomActions;
  final bool showUserIcon;
  final bool categoryPane;
  final bool showBackButtonNested;
  final Widget? floatingActionButton;
  const SettingsScaffold({
    required this.label,
    this.scrollController,
    this.itemSpacing = 0.0,
    required this.items,
    this.bottomActions = const [],
    this.floatingActionButton,
    this.showUserIcon = false,
    this.categoryPane = false,
    this.showBackButtonNested = false,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final padding = MediaQuery.paddingOf(context);
    final singleLayout =
        AdaptiveLayout.layoutModeOf(context) == LayoutMode.single;
    final classic = ref.watch(classicInterfaceProvider);
    final cinematic = ref.watch(adaptiveCinematicInterfaceProvider);
    final theme = Theme.of(context);
    final panel = cinematic
        ? categoryPane && !singleLayout
            ? theme.colorScheme.surfaceContainerLow
            : theme.colorScheme.surface
        : null;
    final inset = !cinematic
        ? 0.0
        : singleLayout || categoryPane
            ? 16.0
            : (MediaQuery.sizeOf(context).width * .035).clamp(16.0, 72.0);
    final showNestedBack = showBackButtonNested && !ref.watch(argumentsStateProvider.select((value) => value.htpcMode));
    return Scaffold(
      backgroundColor: panel,
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: floatingActionButton,
      body: Padding(
        padding: EdgeInsets.only(top: AdaptiveLayout.of(context).topBarHeight),
        child: Column(
          children: [
            Flexible(
              child: JmsScrollControllerScope(
                controller: scrollController,
                builder: (context, controller) => CustomScrollView(
                  controller: controller,
                  slivers: [
                    if (!classic)
                      PinnedHeaderSliver(
                        child: Material(
                          color: panel ?? theme.scaffoldBackgroundColor,
                          child: SafeArea(
                            bottom: false,
                            child: Padding(
                              padding: cinematic
                                  ? EdgeInsetsDirectional.fromSTEB(inset, singleLayout ? 12 : 28, inset, 20)
                                  : const EdgeInsetsDirectional.fromSTEB(8, 8, 16, 8),
                              child: Row(
                                children: [
                                  if (singleLayout || showNestedBack)
                                    BackButton(
                                      onPressed: () => backAction(context),
                                      style: cinematic
                                          ? IconButton.styleFrom(
                                              backgroundColor: theme.colorScheme.surfaceContainerHigh,
                                              minimumSize: const Size.square(44),
                                              shape: const CircleBorder(),
                                            )
                                          : null,
                                    ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Semantics(
                                      header: true,
                                      child: Text(
                                        label,
                                        style: cinematic
                                            ? theme.textTheme.headlineMedium?.copyWith(
                                                fontSize: singleLayout ? 28 : 32, fontWeight: FontWeight.w700,
                                              )
                                            : theme.textTheme.headlineSmall,
                                      ),
                                    ),
                                  ),
                                  if (showUserIcon)
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(start: 12),
                                      child: SizedBox.square(
                                        dimension: 32,
                                        child: UserIcon(user: ref.watch(userProvider), cornerRadius: 200),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      )
                    else if (singleLayout)
                      SliverAppBar.large(
                        leading: BackButton(
                          onPressed: () => backAction(context),
                        ),
                        flexibleSpace: FlexibleSpaceBar(
                          titlePadding: EdgeInsets.only(
                                  left: padding.left,
                                  right: padding.right,
                                  bottom: 4)
                              .add(const EdgeInsets.symmetric(horizontal: 16)),
                          title: Row(
                            children: [
                              Text(label,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineLarge),
                              const Spacer(),
                              if (showUserIcon)
                                SizedBox.fromSize(
                                  size: const Size.fromRadius(14),
                                  child: UserIcon(
                                    user: ref.watch(userProvider),
                                    cornerRadius: 200,
                                  ),
                                )
                            ],
                          ),
                          expandedTitleScale: 1.2,
                        ),
                        expandedHeight: 100,
                        collapsedHeight: 80,
                        pinned: false,
                        floating: true,
                      )
                    else
                      SliverToBoxAdapter(
                        child: Padding(
                          padding:
                              MediaQuery.paddingOf(context).copyWith(bottom: 0),
                          child: Row(
                            children: [
                              if (showNestedBack)
                                BackButton(
                                  onPressed: () => backAction(context),
                                )
                            ],
                          ),
                        ),
                      ),
                    SliverPadding(
                      padding: (singleLayout ? padding.copyWith(top: 0, bottom: 0) : EdgeInsets.zero)
                          .add(EdgeInsets.symmetric(horizontal: inset)),
                      sliver: SliverList.separated(
                        itemBuilder: (context, index) => items[index],
                        separatorBuilder: (context, index) =>
                            SizedBox(height: itemSpacing / 2),
                        itemCount: items.length,
                      ),
                    ),
                    const SliverToBoxAdapter(
                        child:
                            SizedBox(height: kBottomNavigationBarHeight + 40)),
                  ],
                ),
              ),
            ),
            if (bottomActions.isNotEmpty) ...{
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4).add(
                  EdgeInsets.only(bottom: padding.bottom),
                ),
                child: Row(
                  spacing: 16,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: bottomActions,
                ),
              ),
            },
          ],
        ),
      ),
    );
  }

  void backAction(BuildContext context) {
    if (kIsWeb) {
      if (AdaptiveLayout.layoutModeOf(context) == LayoutMode.single &&
          context.tabsRouter.activeIndex != 0) {
        context.tabsRouter.setActiveIndex(0);
      } else {
        context.router.pop();
      }
    } else {
      context.router.popBack();
    }
  }
}
