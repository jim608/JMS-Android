import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/items/movies_details_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/details_screens/components/media_stream_information.dart';
import 'package:jms/screens/details_screens/components/overview_header.dart';
import 'package:jms/screens/seerr/widgets/seerr_poster_row.dart';
import 'package:jms/screens/shared/detail_scaffold.dart';
import 'package:jms/screens/shared/detail_load_state.dart';
import 'package:jms/screens/shared/media/chapter_row.dart';
import 'package:jms/screens/shared/media/components/media_play_button.dart';
import 'package:jms/screens/shared/media/expanding_text.dart';
import 'package:jms/screens/shared/media/external_urls.dart';
import 'package:jms/screens/shared/media/people_row.dart';
import 'package:jms/screens/shared/media/poster_row.dart';
import 'package:jms/screens/shared/media/special_features_row.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/router_extension.dart';
import 'package:jms/util/widget_extensions.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';
import 'package:jms/widgets/shared/remote_control_entry.dart';
import 'package:jms/widgets/shared/playback_plan_button.dart';
import 'package:jms/widgets/shared/selectable_icon_button.dart';
import 'package:jms/widgets/shared/syncplay_item_button.dart';

class MovieDetailScreen extends ConsumerStatefulWidget {
  final ItemBaseModel item;
  const MovieDetailScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _ItemDetailScreenState();
}

enum _DetailRequest { pending, loading, finished }

class _ItemDetailScreenState extends ConsumerState<MovieDetailScreen> {
  MovieDetailsProvider get providerInstance =>
      movieDetailsProvider(widget.item.id);
  // The initial pull-to-refresh animation runs before the first request.
  _DetailRequest _request = _DetailRequest.pending;

  Future<void> _refreshDetails({bool probe = false}) async {
    if (!mounted || _request == _DetailRequest.loading) return;
    setState(() => _request = _DetailRequest.loading);
    try {
      if (probe) {
        final connectivity = ref.read(connectivityStatusProvider.notifier);
        await connectivity.checkConnectivity(immediate: true);
        await connectivity.waitForProbe();
        if (!mounted) return;
      }
      await ref.read(providerInstance.notifier).fetchDetails(widget.item);
    } catch (_) {
      // The empty state below offers retry without displaying private errors.
    } finally {
      if (mounted) setState(() => _request = _DetailRequest.finished);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cinematic = OverviewHeader.useCinematic(context, ref);
    final strings = context.localized;
    final details = ref.watch(providerInstance);
    final wrapAlignment = AdaptiveLayout.viewSizeOf(context) != ViewSize.phone
        ? WrapAlignment.start
        : WrapAlignment.center;

    return DetailScaffold(
      label: widget.item.name,
      item: details,
      actions: (context) => details?.generateActions(
        context,
        ref,
        exclude: {
          ItemActions.play,
          ItemActions.playFromStart,
          ItemActions.details,
        },
        onDeleteSuccesFully: (item) {
          if (context.mounted) {
            context.router.popBack();
          }
        },
      ),
      onRefresh: _refreshDetails,
      backDrops: details?.images,
      content: (detailsContext, padding) => [
        if (details != null)
          Padding(
              padding: const EdgeInsets.only(bottom: 64),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OverviewHeader(
                    cinematic: cinematic,
                    hasBackdrop: details.images?.hasBackdrop == true,
                    name: details.name,
                    image: details.images,
                    padding: padding,
                    mainButton: MediaPlayButton(
                      cinematic: cinematic,
                      item: details,
                      onLongPressed: (restart) async {
                        await details.play(
                          detailsContext,
                          ref,
                          showPlaybackOption: true,
                          startPosition: restart ? Duration.zero : null,
                        );
                        if (mounted && ref.read(providerInstance)?.id == details.id) await _refreshDetails();
                      },
                      onPressed: (restart) async {
                        await details.play(
                          detailsContext,
                          ref,
                          startPosition: restart ? Duration.zero : null,
                        );
                        if (mounted && ref.read(providerInstance)?.id == details.id) await _refreshDetails();
                      },
                    ),
                    centerButtons: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: wrapAlignment,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SyncPlayItemButton(item: details),
                        RemotePlayButton(item: details),
                        PlaybackPlanButton(item: details),
                        Tooltip(
                          message: details.userData.isFavourite ? strings.removeAsFavorite : strings.addAsFavorite,
                          child: SelectableIconButton(
                            onPressed: () async {
                              await ref.read(userProvider.notifier).setAsFavorite(
                                  !details.userData.isFavourite, details.id);
                            },
                            selected: details.userData.isFavourite,
                            selectedIcon: IconsaxPlusBold.heart,
                            icon: IconsaxPlusLinear.heart,
                          ),
                        ),
                        Tooltip(
                          message: details.userData.played ? strings.markAsUnwatched : strings.markAsWatched,
                          child: SelectableIconButton(
                            onPressed: () async {
                              await ref.read(userProvider.notifier).markAsPlayed(
                                  !details.userData.played, details.id);
                            },
                            selected: details.userData.played,
                            selectedIcon: IconsaxPlusBold.tick_circle,
                            icon: IconsaxPlusLinear.tick_circle,
                          ),
                        ),
                        Tooltip(
                          message: strings.moreOptions,
                          child: SelectableIconButton(
                            refreshOnEnd: false,
                            onPressed: () async {
                              await showBottomSheetPill(
                                context: detailsContext,
                                content: (context, scrollController) => ListView(
                                  controller: scrollController,
                                  shrinkWrap: true,
                                  children: details
                                      .generateActions(detailsContext, ref)
                                      .listTileItems(context, useIcons: true),
                                ),
                              );
                            },
                            selected: false,
                            icon: IconsaxPlusLinear.more,
                          ),
                        ),
                      ],
                    ),
                    originalTitle: details.originalTitle,
                    productionYear: details.premiereDate.year.toString(),
                    runTime: details.overview.runTime,
                    genres: details.overview.genreItems,
                    onGenreClicked: (genre) {
                      final itemViewId = details.parentId ?? "";
                      LibrarySearchRoute(
                        parentId: [itemViewId],
                        genres: {genre.name: true},
                      ).push(context);
                    },
                    studios: details.overview.studios,
                    officialRating: details.overview.parentalRating,
                    communityRating: details.overview.communityRating,
                    mediaStreamHelper: details.mediaStreams.versionStreams.isNotEmpty
                        ? MediaStreamHelper(
                            mediaStream: details.mediaStreams,
                            onItemChanged: (changed) {
                              if (!mounted || !identical(ref.read(providerInstance)?.mediaStreams, details.mediaStreams)) {
                                return;
                              }
                              ref.read(providerInstance.notifier).setMediaStreamHelper(changed);
                            },
                          )
                        : null,
                  ),
                  if (details.overview.summary.isNotEmpty == true)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: cinematic ? 680 : double.infinity),
                        child: ExpandingText(
                          showTitle: !cinematic,
                          text: details.overview.summary,
                        ),
                      ),
                    ).padding(padding),
                  if (details.chapters.isNotEmpty)
                    ChapterRow(
                      chapters: details.chapters,
                      contentPadding: padding,
                      onPressed: (chapter) {
                        details.play(
                          detailsContext,
                          ref,
                          startPosition: chapter.startPosition,
                        );
                      },
                    ),
                  if (details.overview.people.isNotEmpty)
                    PeopleRow(
                      people: details.overview.people,
                      contentPadding: padding,
                    ),
                  if (details.specialFeatures.isNotEmpty)
                    SpecialFeaturesRow(
                        contentPadding: padding,
                        label: detailsContext.localized
                            .specialFeature(details.specialFeatures.length),
                        specialFeatures: details.specialFeatures),
                  if (details.related.isNotEmpty)
                    PosterRow(
                      adaptiveCinematic: cinematic,
                      posters: details.related,
                      contentPadding: padding,
                      label: detailsContext.localized.related,
                    ),
                  if (details.seerrRecommended.isNotEmpty)
                    SeerrPosterRow(
                      posters: details.seerrRecommended,
                      label:
                          "${detailsContext.localized.discover} ${detailsContext.localized.recommended.toLowerCase()}",
                      contentPadding: padding,
                    ),
                  if (details.seerrRelated.isNotEmpty)
                    SeerrPosterRow(
                      posters: details.seerrRelated,
                      label:
                          "${detailsContext.localized.discover} ${detailsContext.localized.related.toLowerCase()}",
                      contentPadding: padding,
                    ),
                  if (details.overview.externalUrls?.isNotEmpty == true)
                    Padding(
                      padding: padding,
                      child: ExternalUrlsRow(
                        urls: details.overview.externalUrls,
                      ),
                    )
                ].addPadding(const EdgeInsets.symmetric(vertical: 16)),
              ),
            )
        else
          Padding(
              padding: padding,
              child: DetailLoadState(
                loading: _request != _DetailRequest.finished,
                onRetry: () => _refreshDetails(probe: true),
                onBack: () => context.router.popBack(),
              ),
            ),
      ],
    );
  }
}
