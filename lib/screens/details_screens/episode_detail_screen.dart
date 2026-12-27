import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/items/episode_details_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/details_screens/components/media_stream_information.dart';
import 'package:jms/screens/details_screens/components/overview_header.dart';
import 'package:jms/screens/shared/detail_scaffold.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/media/chapter_row.dart';
import 'package:jms/screens/shared/media/components/media_play_button.dart';
import 'package:jms/screens/shared/media/episode_posters.dart';
import 'package:jms/screens/shared/media/expanding_text.dart';
import 'package:jms/screens/shared/media/external_urls.dart';
import 'package:jms/screens/shared/media/people_row.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/people_extension.dart';
import 'package:jms/util/router_extension.dart';
import 'package:jms/util/widget_extensions.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';
import 'package:jms/widgets/shared/remote_control_entry.dart';
import 'package:jms/widgets/shared/playback_plan_button.dart';
import 'package:jms/widgets/shared/selectable_icon_button.dart';
import 'package:jms/widgets/shared/syncplay_item_button.dart';

class EpisodeDetailScreen extends ConsumerStatefulWidget {
  final ItemBaseModel item;
  const EpisodeDetailScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends ConsumerState<EpisodeDetailScreen> {
  StateNotifierProvider<EpisodeDetailsProvider, EpisodeDetailModel> get providerInstance =>
      episodeDetailsProvider(widget.item.id);

  @override
  Widget build(BuildContext context) {
    final cinematic = OverviewHeader.useCinematic(context, ref);
    final strings = context.localized;
    final details = ref.watch(providerInstance);
    final seasonDetails = details.series;
    final episodeDetails = details.episode;
    final wrapAlignment =
        AdaptiveLayout.viewSizeOf(context) != ViewSize.phone ? WrapAlignment.start : WrapAlignment.center;

    final actors = details.episode?.overview.people ?? [];
    final backdropImages = details.episode?.images ?? details.series?.images;

    void refreshAfterPlayback() {
      if (mounted && ref.read(providerInstance).episode?.id == episodeDetails?.id) {
        ref.read(providerInstance.notifier).fetchDetails(widget.item);
      }
    }

    return DetailScaffold(
      label: widget.item.name,
      windowTitle: widget.item.windowTitle(context.localized),
      item: details.episode,
      actions: (context) => details.episode?.generateActions(
        context,
        ref,
        exclude: {
          if (details.series == null) ItemActions.openShow,
          ItemActions.details,
        },
        onDeleteSuccesFully: (item) {
          if (context.mounted) {
            context.router.popBack();
          }
        },
      ),
      onRefresh: () async => await ref.read(providerInstance.notifier).fetchDetails(widget.item),
      backDrops: backdropImages,
      content: (detailsContext, padding) => seasonDetails != null && episodeDetails != null
          ? [
              OverviewHeader(
                cinematic: cinematic,
                hasBackdrop: backdropImages?.hasBackdrop == true,
                name: details.series?.name ?? "",
                image: seasonDetails.images,
                mainButton: episodeDetails.playAble
                    ? MediaPlayButton(
                        cinematic: cinematic,
                        wrapLabel: true,
                        item: episodeDetails,
                        onPressed: (restart) async {
                          await details.episode.play(
                            detailsContext,
                            ref,
                            startPosition: restart ? Duration.zero : null,
                          );
                          refreshAfterPlayback();
                        },
                        onLongPressed: (restart) async {
                          await details.episode.play(
                            detailsContext,
                            ref,
                            showPlaybackOption: true,
                            startPosition: restart ? Duration.zero : null,
                          );
                          refreshAfterPlayback();
                        },
                      )
                    : null,
                centerButtons: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: wrapAlignment,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SyncPlayItemButton(item: episodeDetails),
                    RemotePlayButton(item: episodeDetails),
                    PlaybackPlanButton(item: episodeDetails),
                    Tooltip(
                      message: episodeDetails.userData.isFavourite ? strings.removeAsFavorite : strings.addAsFavorite,
                      child: SelectableIconButton(
                        onPressed: () async {
                          await ref
                              .read(userProvider.notifier)
                              .setAsFavorite(!(episodeDetails.userData.isFavourite), episodeDetails.id);
                        },
                        selected: episodeDetails.userData.isFavourite,
                        selectedIcon: IconsaxPlusBold.heart,
                        icon: IconsaxPlusLinear.heart,
                      ),
                    ),
                    Tooltip(
                      message: episodeDetails.userData.played ? strings.markAsUnwatched : strings.markAsWatched,
                      child: SelectableIconButton(
                        onPressed: () async {
                          await ref
                              .read(userProvider.notifier)
                              .markAsPlayed(!(episodeDetails.userData.played), episodeDetails.id);
                        },
                        selected: episodeDetails.userData.played,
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
                              children: episodeDetails
                                  .generateActions(detailsContext, ref)
                                  .listTileItems(context, useIcons: true),
                            ),
                          );
                        },
                        selected: false,
                        icon: IconsaxPlusLinear.more,
                      ),
                    ),
                  ].nonNulls.toList(),
                ),
                padding: padding,
                subTitle: details.episode?.detailedName(detailsContext.localized),
                originalTitle: details.series?.originalTitle,
                onTitleClicked: () => details.series?.navigateTo(detailsContext),
                productionYear: details.episode?.dateAired != null
                    ? DateFormat.yMMMEd(context.localized.localeName).format(details.episode!.dateAired!)
                    : null,
                runTime: details.episode?.overview.runTime,
                studios: details.series?.overview.studios ?? [],
                genres: details.series?.overview.genreItems ?? [],
                onGenreClicked: (genre) {
                  final itemViewId = details.series?.parentId ?? "";
                  LibrarySearchRoute(
                    parentId: [itemViewId],
                    genres: {genre.name: true},
                  ).push(context);
                },
                officialRating: details.episode?.overview.parentalRating,
                communityRating: details.episode?.overview.communityRating,
                mediaStreamHelper: details.episode?.mediaStreams != null
                    ? MediaStreamHelper(
                        mediaStream: details.episode!.mediaStreams,
                        onItemChanged: (changed) {
                          if (!mounted || !identical(ref.read(providerInstance).episode?.mediaStreams, episodeDetails.mediaStreams)) {
                            return;
                          }
                          ref.read(providerInstance.notifier).updateEpisode(episodeDetails.copyWith(mediaStreams: changed));
                        },
                      )
                    : null,
              ),
              if (episodeDetails.overview.summary.isNotEmpty == true)
                ExpandingText(
                  showTitle: !cinematic,
                  text: episodeDetails.overview.summary,
                ).padding(padding),
              if (episodeDetails.chapters.isNotEmpty)
                ChapterRow(
                  chapters: episodeDetails.chapters,
                  contentPadding: padding,
                  onPressed: (chapter) async {
                    await details.episode?.play(detailsContext, ref, startPosition: chapter.startPosition);
                    refreshAfterPlayback();
                  },
                ),
              if (actors.mainCast.isNotEmpty == true)
                PeopleRow(
                  people: actors.mainCast,
                  contentPadding: padding,
                ),
              if (actors.guestActors.isNotEmpty == true)
                PeopleRow(
                  people: actors.guestActors,
                  contentPadding: padding,
                ),
              if (details.episodes.length > 1)
                EpisodePosters(
                  contentPadding: padding,
                  label: detailsContext.localized
                      .moreFrom("${detailsContext.localized.season(1).toLowerCase()} ${episodeDetails.season}"),
                  onEpisodeTap: (action, episodeModel) {
                    if (episodeModel.id == episodeDetails.id) {
                      JmsSnack.show(detailsContext.localized.selectedWith(detailsContext.localized.episode(0)),
                          context: detailsContext);
                    } else {
                      action();
                    }
                  },
                  selectedEpisode: episodeDetails,
                  episodes: details.episodes,
                ),
              if (details.series?.overview.externalUrls?.isNotEmpty == true)
                Padding(
                  padding: padding,
                  child: ExternalUrlsRow(
                    urls: details.series?.overview.externalUrls,
                  ),
                )
            ].addPadding(const EdgeInsets.symmetric(vertical: 16))
          : [],
    );
  }
}
