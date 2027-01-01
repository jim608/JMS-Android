import 'package:jms/widgets/shared/viewing_hub.dart';
import 'package:jms/widgets/shared/jms_guide.dart';
import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart' show CollectionType;
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/providers/views_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/shared/jms_icon.dart';
import 'package:jms/screens/video_player/components/syncplay_dialog.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/navigation_scaffold/components/destination_model.dart';
import 'package:jms/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:jms/widgets/navigation_scaffold/components/settings_user_icon.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';
import 'package:jms/widgets/shared/remote_control_entry.dart';
import 'package:jms/widgets/shared/syncplay_home_entry.dart';

enum CinemaSection {
  movies,
  anime,
  series;

  static bool isAnime(String name) =>
      RegExp(r'^(anime|動漫|動畫|动漫|动画)(\s*[(（]anime[)）])?$', caseSensitive: false).hasMatch(name.trim());

  /// Never let an empty parent filter turn a category into an unrestricted search.
  List<String> ids(Iterable<ViewModel> views) => views
      .where((v) {
        if (isAnime(v.name)) return this == anime;
        return switch (this) {
          anime => false,
          movies => v.collectionType == CollectionType.movies || v.collectionType == CollectionType.folders,
          series => v.collectionType == CollectionType.tvshows || v.collectionType == CollectionType.folders,
        };
      })
      .map((v) => v.id)
      .where((id) => id.isNotEmpty)
      .toSet()
      .toList();

  String title(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return switch (this) {
      movies => FladderItemType.movie.label(context.localized, count: 2),
      anime => zh ? '動漫' : 'Anime',
      series => zh ? '影集' : FladderItemType.series.label(context.localized, count: 2),
    };
  }

  LibrarySearchRoute route(List<String> parents) => LibrarySearchRoute(
    // Identify the navigation tab without putting its label in the query or URL.
    key: ValueKey(this),
    parentId: parents,
    recursive: true,
    types: {if (this != series) FladderItemType.movie: true, if (this != movies) FladderItemType.series: true},
  );
}

String _more(BuildContext context) => switch (Localizations.localeOf(context).languageCode) {
  'zh' => '更多',
  'en' => 'More',
  _ => context.localized.moreOptions,
};

Future<void> _openMore(BuildContext context, List<DestinationModel> destinations, VoidCallback openDrawer) {
  final router = context.router;
  final container = ProviderScope.containerOf(context, listen: false);
  final settings = AdaptiveLayout.layoutModeOf(context) == LayoutMode.single
      ? const SettingsRoute()
      : const ClientSettingsRoute();
  return showBottomSheetPill(
    context: context,
    content: (sheet, controller) {
      Widget tile(String label, Widget icon, VoidCallback action, {Widget? badge}) => ListTile(
        leading: icon,
        title: Text(label),
        trailing: badge ?? const Icon(Icons.chevron_right_rounded),
        onTap: () {
          Navigator.of(sheet).pop();
          action();
        },
      );
      return ListView(
        controller: controller,
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 18),
            child: Text(
              _more(context),
              style: Theme.of(sheet).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          Material(
            color: Theme.of(sheet).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final d in destinations)
                  if (d.route is SeerrRoute || d.route is SyncedRoute || d.route is LibraryRoute)
                    tile(d.label, d.icon!, () => d.action?.call(), badge: d.badge),
                tile(
                  RemoteControlStrings(context).title,
                  const Icon(Icons.settings_remote_outlined),
                  () => showRemoteControlDialog(context),
                ),
                tile(context.localized.navigation, const Icon(Icons.menu_rounded), openDrawer),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Material(
            color: Theme.of(sheet).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                tile(hubTitle(context), const Icon(Icons.calendar_month_outlined), () => showViewingHub(context)),
                tile(guideTitle(context), const Icon(Icons.help_outline_rounded), () => showJmsGuide(context)),
                tile(context.localized.settings, const Icon(Icons.settings_outlined), () => router.push(settings)),
                tile(context.localized.switchUser, const Icon(Icons.switch_account_outlined), () async {
                  await container.read(userProvider.notifier).logoutUser();
                  if (context.mounted) await router.replaceAll([LoginRoute()]);
                }),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class CinemaDock extends StatelessWidget {
  const CinemaDock({required this.destinations, required this.current, required this.openDrawer, super.key});
  final List<DestinationModel> destinations;
  final String current;
  final VoidCallback openDrawer;

  @override
  Widget build(BuildContext context) {
    final visible = destinations.where(
      (d) => d.route is DashboardRoute || d.route is LibraryRoute || d.route is FavouritesRoute,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final d in visible) Expanded(child: d.toNavigationButton(current == d.route?.routeName, false, false)),
        Expanded(
          child: SyncPlayHomeEntry(
            builder: (context, open) => NavigationButton(
              label: SyncPlayStrings.of(context).title,
              icon: const Icon(Icons.group_outlined),
              selectedIcon: const Icon(Icons.group),
              horizontal: false,
              expanded: false,
              onPressed: open,
            ),
          ),
        ),
        Expanded(
          child: NavigationButton(
            label: _more(context),
            icon: const Icon(Icons.more_horiz_rounded),
            selectedIcon: const Icon(Icons.more_horiz_rounded),
            selected: !visible.any((d) => d.route?.routeName == current),
            horizontal: false,
            expanded: false,
            onPressed: () => _openMore(context, destinations, openDrawer),
          ),
        ),
      ],
    );
  }
}

class CinemaWordmark extends StatelessWidget {
  const CinemaWordmark({required this.onPressed, super.key});
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: context.localized.navigation,
    onPressed: onPressed,
    padding: EdgeInsets.zero,
    icon: const SizedBox(
      width: 64,
      height: 44,
      child: ClipRect(
        child: OverflowBox(
          minWidth: 104,
          maxWidth: 104,
          minHeight: 104,
          maxHeight: 104,
          child: JmsIconOutlined(size: 104, color: Colors.white),
        ),
      ),
    ),
  );
}

class CinemaHeader extends ConsumerWidget {
  const CinemaHeader({
    required this.homeFocus,
    required this.destinations,
    required this.currentIndex,
    required this.openDrawer,
    super.key,
  });
  final List<DestinationModel> destinations;
  final FocusNode homeFocus;
  final int currentIndex;
  final VoidCallback openDrawer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final views = ref.watch(viewsProvider.select((v) => v.views));
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 1060 || AdaptiveLayout.of(context).controllerMode;
    final current = destinations.elementAtOrNull(currentIndex);
    final action = current?.floatingActionButton ?? destinations.firstOrNull?.floatingActionButton;
    final sections = {for (final s in CinemaSection.values) s: s.ids(views)};
    Widget tab(String label, VoidCallback onTap, {bool selected = false, FocusNode? node, VoidCallback? onLongPress}) =>
        TextButton(
          onPressed: onTap,
          onLongPress: onLongPress,
          focusNode: node,
          style:
              TextButton.styleFrom(
                backgroundColor: selected ? Colors.white.withValues(alpha: .19) : Colors.transparent,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                minimumSize: const Size(50, 48),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 21),
                textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
              ).copyWith(
                side: WidgetStateProperty.resolveWith(
                  (s) => s.contains(WidgetState.focused)
                      ? const BorderSide(color: Colors.white, width: 2)
                      : BorderSide.none,
                ),
              ),
          child: Text(label, maxLines: 1),
        );
    final buttons = <Widget>[
      for (final d in destinations.where((d) => d.route is DashboardRoute))
        tab(
          d.label,
          () => d.action?.call(),
          selected: current == d,
          node: homeFocus,
          onLongPress: () => d.onLongPress?.call(),
        ),
      for (final entry in sections.entries)
        if (entry.value.isNotEmpty)
          tab(entry.key.title(context), () => context.pushRoute(entry.key.route(entry.value))),
      for (final d in destinations.where((d) => d.route is FavouritesRoute))
        tab(d.label, () => d.action?.call(), selected: current == d),
      SyncPlayHomeEntry(
        builder: (context, open) => compact
            ? IconButton(
                tooltip: SyncPlayStrings.of(context).title,
                onPressed: open,
                style: IconButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size.square(46)),
                icon: const Icon(Icons.group_outlined),
              )
            : tab(SyncPlayStrings.of(context).title, open),
      ),
    ];
    final iconStyle = IconButton.styleFrom(
      backgroundColor: const Color(0x8021272D),
      foregroundColor: Colors.white,
      minimumSize: const Size.square(46),
      side: const BorderSide(color: Colors.white24),
      shape: const CircleBorder(),
    );
    return Material(
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xBB000000), Colors.transparent],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: JmsCinematicStyle.contentInset(size.width), vertical: 10),
            child: Row(
              children: [
                SizedBox(
                  width: compact ? 76 : 160,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: CinemaWordmark(onPressed: openDrawer),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xA6141A20),
                        borderRadius: BorderRadius.circular(36),
                        border: Border.all(color: Colors.white.withValues(alpha: .14)),
                      ),
                      padding: const EdgeInsets.all(4),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (action != null)
                  IconButton(style: iconStyle, tooltip: action.title, onPressed: action.onPressed, icon: action.child),
                const SizedBox(width: 8),
                IconButton(
                  style: iconStyle,
                  tooltip: _more(context),
                  icon: const Icon(Icons.more_horiz_rounded),
                  onPressed: () => _openMore(context, destinations, openDrawer),
                ),
                const SizedBox(width: 8),
                const SizedBox.square(dimension: 46, child: SettingsUserIcon()),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
