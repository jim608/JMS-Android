import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/season_model.dart';
import 'package:jms/providers/items/season_details_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/widgets/shared/rewatch_controls.dart';
import 'package:jms/screens/details_screens/components/overview_header.dart';
import 'package:jms/screens/shared/detail_scaffold.dart';
import 'package:jms/screens/shared/media/episode_details_list.dart';
import 'package:jms/screens/shared/media/components/media_play_button.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/screens/shared/media/expanding_text.dart';
import 'package:jms/screens/shared/media/external_urls.dart';
import 'package:jms/screens/shared/media/people_row.dart';
import 'package:jms/screens/shared/media/person_list_.dart';
import 'package:jms/screens/shared/media/special_features_row.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/people_extension.dart';
import 'package:jms/util/widget_extensions.dart';
import 'package:jms/widgets/shared/selectable_icon_button.dart';

class SeasonDetailScreen extends ConsumerStatefulWidget {
  final ItemBaseModel item;
  const SeasonDetailScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SeasonDetailScreenState();
}

class _SeasonDetailScreenState extends ConsumerState<SeasonDetailScreen> {
  Set<EpisodeDetailsViewType> viewOptions = {EpisodeDetailsViewType.grid};
  StateNotifierProvider<SeasonDetailsNotifier, SeasonModel?> get providerId => seasonDetailsProvider(widget.item.id);

  @override
  Widget build(BuildContext context) {
    final cinematic = OverviewHeader.useCinematic(context, ref);
    final details = ref.watch(providerId);
    final canPlay = ref.watch(
      userProvider.select((u) => u?.policy?.enableMediaPlayback != false && u?.policy?.isDisabled != true),
    );
    final replay = rewatchEpisode(ref, details);

    return DetailScaffold(
      label: details?.localizedName(context.localized) ?? "",
      windowTitle: details?.windowTitle(context.localized),
      item: details,
      actions: (context) => details?.generateActions(context, ref, exclude: {ItemActions.details}),
      onRefresh: () async {
        await ref.read(providerId.notifier).fetchDetails(widget.item.id);
      },
      backDrops: details?.parentImages,
      content: (context, padding) => details != null
          ? [
              OverviewHeader(
                cinematic: cinematic,
                hasBackdrop: details.parentImages?.hasBackdrop == true,
                name: details.seriesName,
                mainButton: !canPlay || replay == null
                    ? null
                    : MediaPlayButton(
                        item: replay,
                        cinematic: cinematic,
                        wrapLabel: true,
                        onPressed: (restart) async {
                          await replay.play(context, ref, startPosition: restart ? Duration.zero : null);
                          if (mounted && ref.read(providerId)?.id == details.id) {
                            await ref.read(providerId.notifier).fetchDetails(widget.item.id);
                          }
                        },
                      ),
                centerButtons: RewatchButton(item: details),
                image: details.parentImages,
                padding: padding,
                subTitle: details.localizedName(context.localized),
                onTitleClicked: () => details.parentBaseModel.navigateTo(context),
                originalTitle: details.seriesName,
                productionYear: details.overview.productionYear?.toString(),
                runTime: details.overview.runTime,
                studios: details.overview.studios,
                officialRating: details.overview.parentalRating,
                genres: details.overview.genreItems,
                communityRating: details.overview.communityRating,
              ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Tooltip(
                        message: details.userData.isFavourite
                            ? context.localized.removeAsFavorite
                            : context.localized.addAsFavorite,
                        child: SelectableIconButton(
                          onPressed: () =>
                              ref.read(userProvider.notifier).setAsFavorite(!details.userData.isFavourite, details.id),
                          selected: details.userData.isFavourite,
                          selectedIcon: IconsaxPlusBold.heart,
                          icon: IconsaxPlusLinear.heart,
                        ),
                      ),
                      Tooltip(
                        message: details.userData.played
                            ? context.localized.markAsUnwatched
                            : context.localized.markAsWatched,
                        child: SelectableIconButton(
                          onPressed: () =>
                              ref.read(userProvider.notifier).markAsPlayed(!details.userData.played, details.id),
                          selected: details.userData.played,
                          selectedIcon: IconsaxPlusBold.tick_circle,
                          icon: IconsaxPlusLinear.tick_circle,
                        ),
                      ),
                    ],
                  ),
                  SegmentedButton<EpisodeDetailsViewType>(
                    segments: [
                      for (final type in EpisodeDetailsViewType.values)
                        ButtonSegment(
                          value: type,
                          icon: Icon(type.icon),
                          label: Text(type.label(context), textAlign: TextAlign.center),
                        ),
                    ],
                    selected: viewOptions,
                    onSelectionChanged: (value) => setState(() => viewOptions = value),
                  ),
                ],
              ).padding(padding),
              if (details.overview.summary.isNotEmpty)
                ExpandingText(showTitle: !cinematic, text: details.overview.summary).padding(padding),
              if (details.overview.directors.isNotEmpty)
                PersonList(label: context.localized.director(2), people: details.overview.directors).padding(padding),
              if (details.overview.writers.isNotEmpty)
                PersonList(label: context.localized.writer(2), people: details.overview.writers).padding(padding),
            ].addPadding(const EdgeInsets.symmetric(vertical: 16))
          : [],
      trailingSlivers: details == null
          ? null
          : (context, padding) => [
              if (details.episodes.isNotEmpty)
                EpisodeDetailsList(
                  viewType: viewOptions.first,
                  episodes: details.episodes,
                  padding: padding.copyWith(top: 32, bottom: 32),
                ),
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (details.overview.people.mainCast.isNotEmpty)
                      PeopleRow(people: details.overview.people.mainCast, contentPadding: padding),
                    if (details.overview.people.guestActors.isNotEmpty)
                      PeopleRow(people: details.overview.people.guestActors, contentPadding: padding),
                    if (details.specialFeatures.isNotEmpty)
                      SpecialFeaturesRow(
                        contentPadding: padding,
                        label: context.localized.specialFeature(details.specialFeatures.length),
                        specialFeatures: details.specialFeatures,
                      ),
                    if (details.overview.externalUrls?.isNotEmpty == true)
                      Padding(
                        padding: padding,
                        child: ExternalUrlsRow(urls: details.overview.externalUrls),
                      ),
                  ].addPadding(const EdgeInsets.symmetric(vertical: 16)),
                ),
              ),
            ],
    );
  }
}
