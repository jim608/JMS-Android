import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/viewing_activity_provider.dart';
import 'package:jms/services/notification_service.dart';
import 'package:jms/widgets/shared/viewing_hub.dart';
import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/collection_types.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/library_filters_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/settings/home_settings_model.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/dashboard_mode_provider.dart';
import 'package:jms/providers/dashboard_provider.dart';
import 'package:jms/providers/home_saved_filters_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/library_filters_provider.dart';
import 'package:jms/providers/music_dashboard_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/views_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/dashboard/home_banner_widget.dart';
import 'package:jms/screens/dashboard/music_dashboard_screen.dart';
import 'package:jms/screens/home_screen.dart';
import 'package:jms/screens/shared/media/poster_row.dart';
import 'package:jms/screens/shared/nested_scaffold.dart';
import 'package:jms/screens/shared/nested_sliver_appbar.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/sliver_list_padding.dart';
import 'package:jms/widgets/navigation_scaffold/components/background_image.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:jms/widgets/shared/pinch_poster_zoom.dart';
import 'package:jms/widgets/shared/poster_size_slider.dart';
import 'package:jms/widgets/shared/pull_to_refresh.dart';

@RoutePage()
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  late final Timer _refreshTimer;
  late final AppLifecycleListener _lifecycleListener;
  bool _visible = true;
  final GlobalKey<RefreshIndicatorState> _refreshIndicatorKey = GlobalKey<RefreshIndicatorState>();

  final textController = TextEditingController();

  final selectedPoster = ValueNotifier<ItemBaseModel?>(null);


  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(onResume: _refreshOnReturn);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkArrivals());
    _refreshTimer = Timer.periodic(const Duration(minutes: 2), (timer) {
      if (!_canRefresh) return;
      unawaited(_checkArrivals());
      if (!ref.read(jellyfinWebSocketConnectedProvider)) {
        _refresh();
      } else if (!ref.read(musicDashboardModeProvider)) {
        ref.read(dashboardProvider.notifier).refreshLiveTV();
      }
    });
  }

  void _refresh() {
    ref.read(musicDashboardModeProvider)
        ? ref.read(musicDashboardProvider.notifier).fetchMusicHome(silent: true)
        : ref.read(dashboardProvider.notifier).refreshLoadedSections();
  }

  Future<void> _checkArrivals() async {
    if (!mounted || !_canRefresh) return;
    final tracker = ref.read(seriesTrackerProvider);
    if (tracker == null || tracker.store.ids.isEmpty) return;
    final count = await tracker.refresh();
    if (!mounted || !_canRefresh || count < 1 || !identical(tracker, ref.read(seriesTrackerProvider))) return;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final summary = chinese ? '追番有 $count 集新上架' : 'New episodes in Following ($count)';
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(summary),
      action: SnackBarAction(label: chinese ? '查看' : 'View', onPressed: () {
        if (mounted) showViewingHub(context);
      }),
    ));
    if (tracker.store.alerts) {
      try {
        await NotificationService.showNewItemsNotification('JMS', summary);
      } catch (_) {
        // Arrival badges remain available even if the OS has disabled notifications.
      }
    }
  }

  void _refreshOnReturn() {
    if (mounted && _canRefresh) {
      unawaited(_checkArrivals());
      _refresh();
    }
  }

  bool get _canRefresh {
    final appInForeground = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    final videoFullScreen = ref.read(mediaPlaybackProvider).state == VideoPlayerState.fullScreen;
    return _visible && appInForeground && !videoFullScreen;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = context.watchRouter.topRoute.name == DashboardRoute.name;
    final entered = visible && !_visible;
    _visible = visible;
    if (entered) Future.microtask(_refreshOnReturn);
  }

  @override
  void dispose() {
    _refreshTimer.cancel();
    _lifecycleListener.dispose();
    textController.dispose();
    selectedPoster.dispose();
    super.dispose();
  }

  Future<void> _refreshHome() async {
    if (!mounted) return;
    await ref.read(userProvider.notifier).updateInformation();
    if (!mounted) return;
    ref.invalidate(pinnedSeriesProvider);
    await ref.read(dashboardProvider.notifier).refreshDashboard();
  }

  @override
  Widget build(BuildContext context) {
    return _buildDashboard(context);
  }

  Widget _buildDashboard(BuildContext context) {
    if (ref.watch(musicDashboardModeProvider)) {
      return const MusicDashboardScreen();
    }

    final cinematic = ref.watch(adaptiveCinematicInterfaceProvider);
    final controllerHome = cinematic && AdaptiveLayout.of(context).controllerMode;
    final heroPadding = AdaptiveLayout.adaptivePadding(context, horizontalPadding: 0);
    final contentWidth = MediaQuery.sizeOf(context).width - heroPadding.horizontal;
    final padding = AdaptiveLayout.adaptivePadding(
      context,
      horizontalPadding: cinematic ? JmsCinematicStyle.contentInset(contentWidth) : 12,
    );
    // Background loading and progress outside these rows need no full rebuild.
    final dashboardData = ref.watch(dashboardProvider.select((state) => (
      resumeVideo: state.resumeVideo,
      resumeAudio: state.resumeAudio,
      resumeBooks: state.resumeBooks,
      activePrograms: state.activePrograms,
      nextUp: state.nextUp,
      loadedSections: state.loadedSections,
    )));
    final views = ref.watch(viewsProvider);
    final savedFilters = ref.watch(libraryFiltersByKeyProvider(FilterSortKey.dashboard));
    final homeSettings = ref.watch(homeSettingsProvider);
    final bannerType = homeSettings.homeBanner;
    final homeBanner = bannerType != HomeBanner.hide;
    final resumeVideo = dashboardData.resumeVideo;
    final resumeAudio = dashboardData.resumeAudio;
    final resumeBooks = dashboardData.resumeBooks;
    final tvChannels = dashboardData.activePrograms;

    final dashboardSorting = ref.watch(userProvider.select((value) => value?.userSettings?.dashboardSorting)) ??
        DashboardSorting.defaultSorting;

    final allResume = [...resumeVideo, ...resumeAudio, ...resumeBooks].toList();

    final configuredItems = switch (homeSettings.carouselSettings) {
      HomeCarouselSettings.nextUp => dashboardData.nextUp,
      HomeCarouselSettings.combined => [...allResume, ...dashboardData.nextUp],
      HomeCarouselSettings.cont => allResume,
    };

    final featured = cinematic && bannerType == HomeBanner.carousel;
    final candidates = featured && configuredItems.isEmpty && dashboardSorting[DashboardSorting.recentlyAdded] == true
        ? views.dashboardViews
            .where((view) => view.collectionType != CollectionType.livetv)
            .expand((view) => view.recentlyAdded)
            .where((item) => const {FladderItemType.movie, FladderItemType.series, FladderItemType.episode}.contains(item.type))
            .take(12)
        : configuredItems;
    final seen = <String>{};
    final homeCarouselItems = featured ? candidates.where((item) => seen.add(item.id)).toList() : configuredItems;
    final showsBanner = homeBanner && homeCarouselItems.isNotEmpty;
    final immersiveBanner = featured && showsBanner;
    final wideToolbar = cinematic && {ViewSize.tablet,ViewSize.desktop}.contains(AdaptiveLayout.layoutOf(context));

    final loadedSections = dashboardData.loadedSections;
    final visibleSections = homeBanner && !loadedSections.contains(DashboardSorting.nextUp)
        ? <DashboardSorting>[]
        : dashboardSorting.entries
            .where((entry) => entry.value)
            .map((entry) => entry.key)
            .takeWhile(loadedSections.contains)
            .toList();

    final viewSize = AdaptiveLayout.viewSizeOf(context);

    final useTVExpandedLayout = ref.watch(clientSettingsProvider.select((value) => value.useTVExpandedLayout));

    return NestedScaffold(
      background: cinematic ? SizedBox.expand(child: ColoredBox(color: Theme.of(context).colorScheme.surface)) : ValueListenableBuilder<ItemBaseModel?>(
        valueListenable: selectedPoster,
        builder: (_, value, _) {
          return BackgroundImage(
            images: (value != null
                    ? [value]
                    : [
                        ...homeCarouselItems,
                        ...dashboardData.nextUp,
                        ...allResume,
                      ])
                .map((e) => e.images)
                .nonNulls
                .toList(),
          );
        },
      ),
      body: PullToRefresh(
        autoFocus: !controllerHome,
        refreshKey: _refreshIndicatorKey,
        contextRefresh: false,
        displacement: 80 + MediaQuery.of(context).viewPadding.top,
        onRefresh: () async => await _refreshHome(),
        child: (context) => PinchPosterZoom(
          scaleDifference: (difference) => ref.read(clientSettingsProvider.notifier).addPosterSize(difference),
          child: CustomScrollView(
            controller: AdaptiveLayout.scrollOf(context, HomeTabs.dashboard),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (!immersiveBanner && wideToolbar) SliverToBoxAdapter(child:SizedBox(height:MediaQuery.paddingOf(context).top+78))
              else if (!immersiveBanner && bannerType != HomeBanner.detailedBanner) const DefaultSliverTopBadding(),
              if (!immersiveBanner && viewSize == ViewSize.phone)
                NestedSliverAppBar(
                  route: LibrarySearchRoute(),
                  parent: context,
                ),
              if (showsBanner) ...{
                SliverToBoxAdapter(
                  child: Stack(
                    children: [
                      Padding(
                        padding: immersiveBanner ? EdgeInsets.zero : heroPadding,
                        child: HomeBannerWidget(
                          posters: homeCarouselItems,
                          onSelect: (poster) => selectedPoster.value = poster,
                        ),
                      ),
                      if (immersiveBanner && viewSize == ViewSize.phone) const CinematicHomeToolbar(),
                    ],
                  ),
                ),
              },
              if (!cinematic && AdaptiveLayout.of(context).isDesktop)
                const SliverToBoxAdapter(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      PosterSizeWidget(),
                    ],
                  ),
                ),
              SliverToBoxAdapter(
                child: Consumer(builder: (context, ref, _) {
                  final pins = ref.watch(pinnedSeriesProvider).asData?.value;
                  if (pins == null || pins.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: PosterRow(
                      contentPadding: padding,
                      tvMode: useTVExpandedLayout,
                      adaptiveCinematic: cinematic,
                      homeShelf: true,
                      label: Localizations.localeOf(context).languageCode == 'zh' ? '置頂影集' : 'Pinned series',
                      posters: pins,
                    ),
                  );
                }),
              ),
              ...[
                for (final section in visibleSections)
                  ...switch (section) {
                    DashboardSorting.liveTV => [
                        if (tvChannels.isNotEmpty)
                          PosterRow(
                            contentPadding: padding,
                            tvMode: useTVExpandedLayout,
                            label: context.localized.activeTvChannels,
                            adaptiveCinematic: cinematic,
                            collectionAspectRatio: 0.55,
                            onLabelClick: () {
                              return LiveTvRoute().navigate(context);
                            },
                            posters: tvChannels,
                          ),
                      ],
                    DashboardSorting.nextUp => [
                        if (resumeVideo.isNotEmpty &&
                            (homeSettings.nextUp == HomeNextUp.cont || homeSettings.nextUp == HomeNextUp.separate))
                          PosterRow(
                            tvMode: useTVExpandedLayout,
                            contentPadding: padding,
                            label: context.localized.dashboardContinueWatching,
                            adaptiveCinematic: cinematic,
                            homeShelf: true,
                            posters: resumeVideo,
                          ),
                        if (resumeAudio.isNotEmpty &&
                            (homeSettings.nextUp == HomeNextUp.cont || homeSettings.nextUp == HomeNextUp.separate))
                          PosterRow(
                            tvMode: useTVExpandedLayout,
                            contentPadding: padding,
                            label: context.localized.dashboardContinueListening,
                            posters: resumeAudio,
                          ),
                        if (resumeBooks.isNotEmpty &&
                            (homeSettings.nextUp == HomeNextUp.cont || homeSettings.nextUp == HomeNextUp.separate))
                          PosterRow(
                            tvMode: useTVExpandedLayout,
                            contentPadding: padding,
                            label: context.localized.dashboardContinueReading,
                            posters: resumeBooks,
                          ),
                        if (dashboardData.nextUp.isNotEmpty &&
                            (homeSettings.nextUp == HomeNextUp.nextUp || homeSettings.nextUp == HomeNextUp.separate))
                          PosterRow(
                            tvMode: useTVExpandedLayout,
                            contentPadding: padding,
                            label: context.localized.nextUp,
                            adaptiveCinematic: cinematic,
                            homeShelf: true,
                            posters: dashboardData.nextUp,
                          ),
                        if ([...allResume, ...dashboardData.nextUp].isNotEmpty &&
                            homeSettings.nextUp == HomeNextUp.combined)
                          PosterRow(
                            tvMode: useTVExpandedLayout,
                            contentPadding: padding,
                            label: context.localized.dashboardContinue,
                            adaptiveCinematic: cinematic,
                            homeShelf: true,
                            posters: [...allResume, ...dashboardData.nextUp],
                          ),
                      ],
                    DashboardSorting.recentlyAdded => [
                        ...views.dashboardViews
                            .where(
                              (element) =>
                                  element.recentlyAdded.isNotEmpty && element.collectionType != CollectionType.livetv,
                            )
                            .map(
                              (view) => PosterRow(
                                tvMode: useTVExpandedLayout,
                                contentPadding: padding,
                                label: context.localized.dashboardRecentlyAdded(view.name),
                                adaptiveCinematic: cinematic && view.collectionType != CollectionType.music && view.collectionType != CollectionType.books,
                                collectionAspectRatio: view.collectionType.aspectRatio,
                                onLabelClick: () {
                                  if (view.collectionType == CollectionType.livetv) {
                                    return LiveTvRoute().navigate(context);
                                  }
                                  return context.router.push(
                                    LibrarySearchRoute(
                                      parentId: [view.id],
                                      types: switch (view.collectionType) {
                                        CollectionType.tvshows => {
                                            FladderItemType.episode: true,
                                          },
                                        _ => {},
                                      },
                                      sortingOptions: switch (view.collectionType) {
                                        CollectionType.books ||
                                        CollectionType.boxsets ||
                                        CollectionType.folders ||
                                        CollectionType.music =>
                                          SortingOptions.dateLastContentAdded,
                                        _ => SortingOptions.dateAdded,
                                      },
                                      sortOrder: SortingOrder.descending,
                                      recursive: true,
                                    ),
                                  );
                                },
                                posters: view.recentlyAdded,
                              ),
                            ),
                      ],
                    DashboardSorting.filters => [
                        for (final filter in savedFilters)
                          HomeSavedFilterRow(
                            key: ValueKey(filter.id),
                            filter: filter,
                            adaptiveCinematic: cinematic,
                            contentPadding: padding,
                            tvMode: useTVExpandedLayout,
                          ),
                      ],
                  },
              ]
                  .nonNulls
                  .toList()
                  .mapIndexed(
                    (index, child) => SliverToBoxAdapter(
                      child: FocusProvider(
                        autoFocus: !showsBanner &&
                            index == 0 &&
                            (!cinematic || (controllerHome && FocusScope.of(context).focusedChild == null)),
                        child: child,
                      ),
                    ),
                  )
                  .toList()
                  .addInBetween(
                    const SliverToBoxAdapter(
                      child: SizedBox(height: 16),
                    ),
                  ),
              if (cinematic && AdaptiveLayout.of(context).isDesktop)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: padding,
                    child: const Align(alignment: AlignmentDirectional.centerEnd, child: PosterSizeWidget()),
                  ),
                ),
              SliverToBoxAdapter(
                child: Center(child: TextButton.icon(
                  icon: const Icon(Icons.tune_rounded),
                  label: Text(Localizations.localeOf(context).languageCode == 'zh' ? '自訂首頁' : 'Customize Home'),
                  onPressed: () async {
                    await showDialog<void>(context: context, builder: (_) => const _HomeEditor());
                    if (mounted) await ref.read(dashboardProvider.notifier).refreshLoadedSections();
                  },
                )),
              ),
              const DefaultSliverBottomPadding(),
            ],
          ),
        ),
      ),
    );
  }
}

class HomeSavedFilterRow extends ConsumerWidget {
  const HomeSavedFilterRow({
    required this.filter,
    required this.contentPadding,
    required this.tvMode,
    this.adaptiveCinematic = false,
    super.key,
  });

  final LibraryFiltersModel filter;
  final EdgeInsets contentPadding;
  final bool tvMode;
  final bool adaptiveCinematic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.localized;
    if (ref.watch(offlineStateProvider)) return _status(context, strings.offline);

    final preview = homeSavedFilterPreviewProvider(filter.id);
    final result = ref.watch(preview);
    return result.when(
      skipLoadingOnRefresh: result.hasValue,
      data: (posters) => posters.isEmpty
          ? _status(context, strings.jmsSavedFilterNoPreview)
          : PosterRow(
              label: filter.name,
              posters: posters,
              contentPadding: contentPadding,
              tvMode: tvMode,
              adaptiveCinematic: adaptiveCinematic,
              homeShelf: true,
              onLabelClick: () => filter.navigateTo(context),
            ),
      loading: () => _status(context, strings.loading),
      error: (_, _) => _status(context, strings.somethingWentWrong, onRetry: () => ref.invalidate(preview)),
    );
  }

  Widget _status(BuildContext context, String text, {VoidCallback? onRetry}) {
    return Padding(
      padding: contentPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: () => filter.navigateTo(context),
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.chevron_right),
            label: Text(filter.name),
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Semantics(liveRegion: true, child: Text(text)),
              if (onRetry != null) TextButton(onPressed: onRetry, child: Text(context.localized.retry)),
            ],
          ),
        ],
      ),
    );
  }
}

class _HomeEditor extends ConsumerWidget {
  const _HomeEditor();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final sorting = ref.watch(userProvider.select((user) => user?.userSettings?.dashboardSorting));
    final keys = (sorting ?? DashboardSorting.defaultSorting).keys.toList();
    final ids = ref.watch(homePinsProvider);
    final series = ref.watch(pinnedSeriesProvider).asData?.value;
    void move(int index, int delta) {
      final updated = [...keys];
      final moved = updated.removeAt(index);
      updated.insert(index + delta, moved);
      ref.read(userProvider.notifier).setDashboardSorting(updated);
    }

    return AlertDialog(
      title: Text(zh ? '自訂首頁' : 'Customize Home'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
      content: SizedBox(width: 430, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < keys.length; i++)
            Row(key: ValueKey(keys[i]), children: [
              Checkbox(
                value: sorting?[keys[i]] ?? true,
                semanticLabel: keys[i].label(context),
                onChanged: sorting == null ? null : (enabled) =>
                  ref.read(userProvider.notifier).setDashboardEnabled([
                    for (final key in keys) if (key == keys[i] ? enabled == true : sorting[key] == true) key,
                  ]),
              ),
              Expanded(child: Text(keys[i].label(context))),
              IconButton(
                tooltip: zh ? '上移' : 'Move up',
                onPressed: i == 0 || sorting == null ? null : () => move(i, -1),
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
              IconButton(
                tooltip: zh ? '下移' : 'Move down',
                onPressed: i == keys.length - 1 || sorting == null ? null : () => move(i, 1),
                icon: const Icon(Icons.arrow_downward_rounded),
              ),
            ]),
          const Divider(),
          Text(zh ? '在影集詳情點圖釘，可將最多 12 部影集置頂。' : 'Tap the pin on a series to keep up to 12 shows at the top.'),
          for (final id in ids)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(series?.firstWhereOrNull((s) => s.id == id)?.name ?? (zh ? '置頂影集' : 'Pinned series')),
              trailing: IconButton(
                tooltip: zh ? '取消置頂' : 'Unpin',
                icon: const Icon(Icons.push_pin),
                onPressed: () => ref.read(homePinsProvider.notifier).toggle(id),
              ),
            ),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(zh ? '完成' : 'Done')),
      ],
    );
  }
}
