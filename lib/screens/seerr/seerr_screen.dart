import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/seerr/seerr_dashboard_model.dart';
import 'package:jms/providers/seerr_dashboard_provider.dart';
import 'package:jms/providers/seerr_user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/home_screen.dart';
import 'package:jms/screens/seerr/widgets/seerr_poster_row.dart';
import 'package:jms/screens/seerr/widgets/seerr_request_banner_row.dart';
import 'package:jms/screens/seerr/widgets/seerr_request_popup.dart';
import 'package:jms/screens/shared/nested_scaffold.dart';
import 'package:jms/screens/shared/nested_sliver_appbar.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/screens/seerr/seerr_records_screen.dart';
import 'package:jms/screens/seerr/seerr_support_text.dart';
import 'package:jms/screens/seerr/seerr_link_panel.dart';
import 'package:jms/providers/seerr_link_provider.dart';
import 'package:jms/screens/settings/widgets/seerr_connection_dialog.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/sliver_list_padding.dart';
import 'package:jms/widgets/navigation_scaffold/components/background_image.dart';
import 'package:jms/widgets/shared/pull_to_refresh.dart';

@RoutePage()
class SeerrScreen extends ConsumerStatefulWidget {
  const SeerrScreen({super.key});

  @override
  ConsumerState<SeerrScreen> createState() => _SeerrScreenState();
}

class _SeerrScreenState extends ConsumerState<SeerrScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (ref.read(seerrLinkProvider) == 'connected') {
        await ref.read(seerrDashboardProvider.notifier).fetchDashboard();
      } else {
        await ref.read(seerrLinkProvider.notifier).ensure();
      }
    });
  }

  Future<void> openRequest(BuildContext context, SeerrDashboardPosterModel poster) async {
    await openSeerrRequestPopup(context, poster);
    if (mounted) await ref.read(seerrDashboardProvider.notifier).fetchDashboard(refresh: true);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(seerrLinkProvider, (previous, next) {
      if (previous != 'connected' && next == 'connected') {
        unawaited(ref.read(seerrDashboardProvider.notifier).fetchDashboard());
      }
    });
    final padding = AdaptiveLayout.adaptivePadding(context);
    final dashboardState = ref.watch(seerrDashboardProvider);
    final connected = ref.watch(seerrLinkProvider) == 'connected';
    final canViewRecent = connected && ref.watch(seerrUserProvider.select((state) => state?.canViewRecent ?? false));
    final backgroundImages = [
      ...dashboardState.recentlyAdded,
      ...dashboardState.recentRequests,
      ...dashboardState.trending,
      ...dashboardState.popularMovies,
      ...dashboardState.popularSeries,
      ...dashboardState.expectedMovies,
      ...dashboardState.expectedSeries,
    ].map((e) => e.images).toList(growable: false);

    return MediaQuery.removeViewInsets(
      context: context,
      child: NestedScaffold(
        background: BackgroundImage(
          images: backgroundImages,
        ),
        body: PullToRefresh(
          onRefresh: () => connected
              ? ref.read(seerrDashboardProvider.notifier).fetchDashboard(refresh: true)
              : ref.read(seerrLinkProvider.notifier).ensure(manual: true),
          child: (context) => CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            controller: AdaptiveLayout.scrollOf(context, HomeTabs.seerr),
            slivers: [
              if (AdaptiveLayout.viewSizeOf(context) == ViewSize.phone)
                NestedSliverAppBar(parent: context)
              else
                const DefaultSliverTopBadding(),
              const SliverToBoxAdapter(child: SeerrLinkPanel()),
              SliverToBoxAdapter(child: Wrap(spacing: 12, alignment: WrapAlignment.center, children: [
                OutlinedButton.icon(onPressed: () => showSeerrConnectionDialog(context), icon: const Icon(Icons.settings),
                  label: Text(seerrText(context, 'Jellyseerr / Seerr connection', 'Jellyseerr／Seerr 連線設定'))),
                FilledButton.icon(onPressed: () => openSeerrRecords(context), icon: const Icon(Icons.history),
                  label: Text(seerrText(context, 'My requests / reports', '我的申請／回報'))),
              ])),
              if (canViewRecent && dashboardState.recentlyAdded.isNotEmpty)
                SliverToBoxAdapter(
                  child: SeerrPosterRow(
                    label: context.localized.recentlyAdded,
                    posters: dashboardState.recentlyAdded,
                    contentPadding: padding,
                  ),
                ),
              if (dashboardState.recentRequests.isNotEmpty)
                SliverToBoxAdapter(
                  child: SeerrRequestBannerRow(
                    label: context.localized.recentRequests,
                    posters: dashboardState.recentRequests,
                    contentPadding: padding,
                    onRequestAddTap: (poster) => openRequest(context, poster),
                  ),
                ),
              if (dashboardState.trending.isNotEmpty)
                SliverToBoxAdapter(
                  child: SeerrPosterRow(
                    label: context.localized.trending,
                    posters: dashboardState.trending,
                    contentPadding: padding,
                    onLabelClick: () => context.pushRoute(SeerrSearchRoute(mode: SeerrSearchMode.trending)),
                  ),
                ),
              if (dashboardState.popularMovies.isNotEmpty)
                SliverToBoxAdapter(
                  child: SeerrPosterRow(
                    label: context.localized.popularMovies,
                    posters: dashboardState.popularMovies,
                    contentPadding: padding,
                    onLabelClick: () => context.pushRoute(SeerrSearchRoute(mode: SeerrSearchMode.discoverMovies)),
                  ),
                ),
              if (dashboardState.popularSeries.isNotEmpty)
                SliverToBoxAdapter(
                  child: SeerrPosterRow(
                    label: context.localized.popularSeries,
                    posters: dashboardState.popularSeries,
                    contentPadding: padding,
                    onLabelClick: () => context.pushRoute(SeerrSearchRoute(mode: SeerrSearchMode.discoverTv)),
                  ),
                ),
              if (dashboardState.expectedMovies.isNotEmpty)
                SliverToBoxAdapter(
                  child: SeerrPosterRow(
                    label: context.localized.expectedMovies,
                    posters: dashboardState.expectedMovies,
                    contentPadding: padding,
                    onLabelClick: () => context.pushRoute(
                      SeerrSearchRoute(
                        mode: SeerrSearchMode.discoverMovies,
                        yearGte: DateTime.now().year,
                      ),
                    ),
                  ),
                ),
              if (dashboardState.expectedSeries.isNotEmpty)
                SliverToBoxAdapter(
                  child: SeerrPosterRow(
                    label: context.localized.expectedSeries,
                    posters: dashboardState.expectedSeries,
                    contentPadding: padding,
                    onLabelClick: () => context.pushRoute(
                      SeerrSearchRoute(
                        mode: SeerrSearchMode.discoverTv,
                        yearGte: DateTime.now().year,
                      ),
                    ),
                  ),
                ),
              const DefaultSliverBottomPadding(),
            ],
          ),
        ),
      ),
    );
  }
}
