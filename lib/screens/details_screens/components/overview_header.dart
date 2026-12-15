import 'package:fladder/widgets/shared/jms_cinematic_style.dart';
import 'package:material_ui/material_ui.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:fladder/models/items/images_models.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/models/items/watched_state.dart';
import 'package:fladder/screens/details_screens/components/media_stream_information.dart';
import 'package:fladder/screens/shared/media/components/media_header.dart';
import 'package:fladder/screens/shared/media/components/small_detail_widgets.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/humanize_duration.dart';
import 'package:fladder/util/list_padding.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/position_provider.dart';
import 'package:fladder/widgets/shared/ensure_visible.dart';
import 'package:fladder/widgets/shared/enum_selection.dart';
import 'package:fladder/widgets/shared/focus_row.dart';
import 'package:fladder/widgets/shared/item_actions.dart';

class OverviewHeader extends ConsumerWidget {
  final String name;
  final bool cinematic;
  final double? minHeight;
  final bool hasBackdrop;
  final bool disableheader;
  final ImagesData? image;
  final Widget? mainButton;
  final Widget? poster;
  final Widget? centerButtons;
  final EdgeInsets? padding;
  final String? subTitle;
  final String? originalTitle;
  final Alignment logoAlignment;
  final Function()? onTitleClicked;
  final List<SimpleLabel> additionalLabels;
  final String? productionYear;
  final Widget? summary;
  final Duration? runTime;
  final String? officialRating;
  final double? communityRating;
  final List<Studio> studios;
  final List<GenreItems> genres;
  final Function(GenreItems value)? onGenreClicked;
  final MediaStreamHelper? mediaStreamHelper;
  const OverviewHeader({
    required this.name,
    this.cinematic = false,
    this.minHeight,
    this.hasBackdrop = true,
    this.disableheader = false,
    this.image,
    this.mainButton,
    this.poster,
    this.centerButtons,
    this.padding,
    this.subTitle,
    this.originalTitle,
    this.logoAlignment = Alignment.bottomCenter,
    this.onTitleClicked,
    this.additionalLabels = const [],
    this.productionYear,
    this.summary,
    this.runTime,
    this.officialRating,
    this.communityRating,
    this.genres = const [],
    this.studios = const [],
    this.mediaStreamHelper,
    this.onGenreClicked,
    super.key,
  });

  static bool useCinematic(BuildContext context, WidgetRef ref) =>
      ref.watch(adaptiveCinematicInterfaceProvider) && Theme.brightnessOf(context) == Brightness.dark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mainStyle = Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold);
    final subStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontSize: cinematic ? 14 : 18,
      letterSpacing: cinematic ? 1.6 : null,
      fontWeight: cinematic ? FontWeight.w600 : null,
      color: cinematic ? Colors.white70 : null,
    );

    final fullHeight = (MediaQuery.sizeOf(context).height - (MediaQuery.paddingOf(context).top + 50))
        .clamp(50, 1250)
        .toDouble();

    final isPhone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final classic = ref.watch(classicInterfaceProvider);
    final alignTitleStart = !classic && !isPhone && logoAlignment == Alignment.bottomCenter;
    final compactHeader = !classic && !hasBackdrop;
    final headerPadding = padding ?? EdgeInsets.zero;

    final crossAlignment = !isPhone ? CrossAxisAlignment.start : CrossAxisAlignment.stretch;

    final streamOptions = mediaStreamHelper == null
        ? null
        : _StreamOptions(helper: mediaStreamHelper!, cinematic: cinematic);
    final heroHeight = cinematic ? MediaQuery.sizeOf(context).height * (isPhone ? .72 : .78) : fullHeight;

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight ?? (compactHeader ? 0 : heroHeight)),
      child: Padding(
        padding: compactHeader || minHeight == null
            ? headerPadding +
                  EdgeInsets.only(
                    top:
                        MediaQuery.paddingOf(context).top +
                        AdaptiveLayout.of(context).topBarHeight +
                        kToolbarHeight +
                        24,
                    bottom: compactHeader ? 16 : 0,
                  )
            : headerPadding,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: crossAlignment,
          mainAxisSize: MainAxisSize.min,
          spacing: cinematic ? 8 : 12,
          children: [
            if (!isPhone)
              Flexible(
                child: Row(
                  spacing: 16,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ?poster,
                    Flexible(
                      child: ExcludeFocus(
                        child: Align(
                          alignment: alignTitleStart ? AlignmentDirectional.centerStart : Alignment.center,
                          child: MediaHeader(
                            cinematic: cinematic,
                            name: name,
                            logo: image?.logo,
                            onTap: onTitleClicked,
                            alignment: alignTitleStart
                                ? AlignmentDirectional.bottomStart.resolve(Directionality.of(context))
                                : logoAlignment,
                            textAlign: alignTitleStart ? TextAlign.start : TextAlign.center,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Column(
                spacing: 16,
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ?poster,
                  ExcludeFocus(
                    child: Center(
                      child: MediaHeader(
                        cinematic: cinematic,
                        name: name,
                        logo: image?.logo,
                        onTap: onTitleClicked,
                        alignment: logoAlignment,
                      ),
                    ),
                  ),
                ],
              ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: crossAlignment,
              children: [
                if (subTitle != null && name.toLowerCase() != subTitle!.toLowerCase())
                  Flexible(
                    child: SelectableText(subTitle ?? "", textAlign: TextAlign.center, style: mainStyle),
                  ),
                if (name.toLowerCase() != originalTitle?.toLowerCase() && originalTitle != null)
                  SelectableText(originalTitle.toString(), textAlign: TextAlign.center, style: subStyle),
              ].addInBetween(const SizedBox(height: 4)),
            ),
            if (cinematic)
              _cinematicMetadata(context, isPhone)
            else
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: crossAlignment,
                spacing: 10,
                children: [
                  MetadataLabels(
                    officialRating: officialRating,
                    productionYear: productionYear,
                    runTime: runTime,
                    communityRating: communityRating,
                  ),
                  if (genres.isNotEmpty) Genres(genres: genres.take(6).toList(), onGenreClicked: onGenreClicked),
                  if (additionalLabels.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      direction: Axis.horizontal,
                      alignment: WrapAlignment.center,
                      runAlignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: additionalLabels,
                    ),
                ],
              ),
            ?summary,
            if (cinematic) ...[
              if (mainButton != null || centerButtons != null)
                FocusRow(
                  ensureVisibleAlignment: 1.0,
                  child: Wrap(
                    alignment: isPhone ? WrapAlignment.center : WrapAlignment.start,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      ?mainButton,
                      if (centerButtons != null)
                        Theme(
                          data: Theme.of(context).copyWith(
                            colorScheme: Theme.of(
                              context,
                            ).colorScheme.copyWith(surfaceContainerLow: const Color(0x2EFFFFFF)),
                            elevatedButtonTheme: ElevatedButtonThemeData(
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size.square(48),
                                shape: const CircleBorder(),
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ),
                          child: centerButtons!,
                        ),
                    ],
                  ),
                ),
              ?streamOptions,
            ] else if (AdaptiveLayout.viewSizeOf(context) <= ViewSize.phone)
              Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [?mainButton, ?streamOptions, ?centerButtons].addInBetween(
                  Center(
                    child: Container(
                      width: 12,
                      height: 2,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.onSurface.withAlpha(64),
                        borderRadius: FladderTheme.smallShape.borderRadius,
                      ),
                    ),
                  ),
                ),
              )
            else
              Flexible(
                child: FocusRow(
                  ensureVisibleAlignment: 1.0,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [mainButton, streamOptions, centerButtons].nonNulls.toList().addInBetween(
                      Container(
                        width: 4,
                        height: 12,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.onSurface.withAlpha(64),
                          borderRadius: FladderTheme.smallShape.borderRadius,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cinematicMetadata(BuildContext context, bool phone) {
    final facts = [
      if (productionYear?.isNotEmpty == true) productionYear!,
      if ((runTime?.inSeconds ?? 0) > 1) runTime.humanize,
      if (officialRating?.isNotEmpty == true) officialRating!,
      if ((communityRating ?? 0) > 0) '★ ${communityRating!.toStringAsFixed(1)}',
    ];
    final style = Theme.of(
      context,
    ).textTheme.titleSmall?.copyWith(fontSize: phone ? 14 : 16, color: Colors.white.withValues(alpha: .85));
    return Wrap(
      spacing: 14,
      alignment: phone ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final genre in genres.take(6))
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(0, 40), padding: EdgeInsets.zero),
            onPressed: onGenreClicked == null ? null : () => onGenreClicked!(genre),
            child: Text(genre.name, style: style),
          ),
        if (facts.isNotEmpty)
          SelectableText(facts.join('   ·   '), style: style, textAlign: phone ? TextAlign.center : TextAlign.start),
        ...additionalLabels,
      ],
    );
  }
}

class _StreamOptions extends ConsumerWidget {
  const _StreamOptions({required this.helper, required this.cinematic});

  final bool cinematic;

  final MediaStreamHelper helper;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final classic = ref.watch(classicInterfaceProvider);
    final phone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final streams = helper.mediaStream;
    final strings = context.localized;
    final version = streams.currentVersionStream;
    final audio = streams.currentAudioStream;
    final subtitles = streams.currentSubStream;
    final color = Theme.of(context).colorScheme.onPrimaryContainer;
    final versionName = version?.name.trim() ?? '';
    final showVersionName =
        !classic && versionName.isNotEmpty && (streams.versionStreams.length > 1 || streams.videoStreams.isEmpty);
    final resolution = !classic && streams.videoStreams.isEmpty
        ? strings.unknown
        : version?.detailedResolutionLabel ?? '';
    final subtitleLabel = subtitles == null || subtitles.index == -1
        ? strings.off
        : cinematic && subtitles.displayTitle.trim().isNotEmpty
        ? subtitles.displayTitle
        : subtitles.shortTitle;

    Widget option(IconData icon, String label, String value, List<ItemAction> items) {
      final box = EnumBox(
        borderless: cinematic,
        menuTitle: cinematic ? label : null,
        onFocusChanged: (focused) {
          if (focused) context.ensureVisible(alignment: 1.0);
        },
        currentWidget: cinematic
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  spacing: 10,
                  children: [
                    Icon(icon, size: 21, color: Colors.white),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        value,
                        textAlign: TextAlign.end,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white70),
                      ),
                    ),
                  ],
                ),
              )
            : classic
            ? Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Icon(icon, color: color),
                  Flexible(child: Text(value)),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color)),
                  Text(value, maxLines: 2, overflow: TextOverflow.ellipsis),
                ],
              ),
        itemBuilder: (_) => items,
      );
      return MergeSemantics(
        child: Semantics(
          label: null,
          button: items.length > 1,
          child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48, minWidth: 48), child: box),
        ),
      );
    }

    final choices = <Widget>[
      if (classic || streams.versionStreams.isNotEmpty)
        option(IconsaxPlusLinear.video_square, strings.version, showVersionName ? versionName : resolution, [
          for (final stream in streams.versionStreams)
            ItemActionButton(
              selected: version?.index == stream.index,
              label: Text(stream.name),
              action: () => helper.onItemChanged?.call(streams.copyWith(versionStreamIndex: stream.index)),
            ),
        ]),
      if (classic || streams.audioStreams.isNotEmpty)
        option(
          IconsaxPlusLinear.audio_square,
          strings.audio(1),
          !classic && audio?.index == -1 ? strings.off : audio?.shortTitle ?? '',
          [
            for (final track in [AudioStreamModel.no(), ...streams.audioStreams])
              ItemActionButton(
                selected: audio?.index == track.index,
                label: Text(track.index == -1 ? strings.off : track.displayTitle),
                action: () => helper.onItemChanged?.call(streams.copyWith(defaultAudioStreamIndex: track.index)),
              ),
          ],
        ),
      if (classic || streams.subStreams.isNotEmpty)
        option(
          IconsaxPlusLinear.subtitle,
          strings.subtitles,
          classic ? (subtitles?.shortTitle ?? strings.off).toUpperCase() : subtitleLabel,
          [
            for (final track in [SubStreamModel.no(), ...streams.subStreams])
              ItemActionButton(
                selected: subtitles?.index == track.index,
                label: Text(track.index == -1 ? strings.off : track.displayTitle),
                action: () => helper.onItemChanged?.call(streams.copyWith(defaultSubStreamIndex: track.index)),
              ),
          ],
        ),
    ];
    if (cinematic) {
      if (choices.isEmpty) return const SizedBox.shrink();
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 490),
        child: DecoratedBox(
          decoration: JmsCinematicStyle.surface(context),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, choice) in choices.indexed) ...[
                  if (index > 0) const Divider(height: 1, indent: 44, endIndent: 12),
                  choice,
                ],
              ],
            ),
          ),
        ),
      );
    }
    return Wrap(
      spacing: classic ? 4 : 8,
      runSpacing: 8,
      alignment: phone ? WrapAlignment.center : WrapAlignment.start,
      children: classic ? choices.withPositionProvider(context: context) : choices,
    );
  }
}

class MetadataLabels extends StatelessWidget {
  final bool? favourite;
  final String? officialRating;
  final String? productionYear;
  final Duration? runTime;
  final double? communityRating;
  final WatchedState? playLabel;
  final List<Widget> additionalLabels;

  const MetadataLabels({
    this.favourite,
    this.officialRating,
    this.productionYear,
    this.runTime,
    this.communityRating,
    this.playLabel,
    this.additionalLabels = const [],
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final playState = playLabel;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      direction: Axis.horizontal,
      alignment: WrapAlignment.center,
      runAlignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (officialRating != null) SimpleLabel(icon: null, label: Text(officialRating.toString())),
        if (productionYear != null)
          SimpleLabel(
            icon: IconsaxPlusBold.calendar,
            color: Theme.of(context).colorScheme.surfaceBright,
            label: SelectableText(productionYear.toString(), textAlign: TextAlign.center),
          ),
        if (runTime != null && (runTime?.inSeconds ?? 0) > 1)
          SimpleLabel(
            icon: IconsaxPlusBold.timer,
            color: Theme.of(context).colorScheme.surfaceBright,
            iconColor: Theme.of(context).colorScheme.onSurface,
            label: SelectableText(runTime.humanize.toString(), textAlign: TextAlign.center),
          ),
        if (communityRating != null && communityRating != 0.0)
          SimpleLabel(
            icon: IconsaxPlusBold.star_1,
            color: Theme.of(context).colorScheme.tertiaryContainer,
            iconColor: Theme.of(context).colorScheme.onTertiaryContainer,
            label: Text(communityRating?.toStringAsFixed(2) ?? ""),
          ),
        if (favourite != null)
          SimpleLabel(
            icon: favourite == true ? IconsaxPlusBold.heart : IconsaxPlusLinear.heart,
            color: Theme.of(context).colorScheme.error,
            iconColor: Theme.of(context).colorScheme.onError,
          ),
        if (playState case PartiallyPlayed(:final label))
          SimpleLabel(
            color: Theme.of(context).colorScheme.onPrimary,
            iconColor: Theme.of(context).colorScheme.primary,
            label: Text(label),
          )
        else if (playState case Played())
          SimpleLabel(
            icon: Icons.check_rounded,
            color: Theme.of(context).colorScheme.onPrimary,
            iconColor: Theme.of(context).colorScheme.primary,
          ),
        ...additionalLabels,
      ].addInBetween(CircleAvatar(radius: 3, backgroundColor: Theme.of(context).colorScheme.onSurface)),
    );
  }
}

class SimpleLabel extends StatelessWidget {
  final IconData? icon;
  final Widget? iconWidget;
  final Widget? label;
  final Color? color;
  final Color? iconColor;
  const SimpleLabel({this.icon, this.iconWidget, this.label, this.color, this.iconColor, super.key});

  @override
  Widget build(BuildContext context) {
    final backgroundColor = (color ?? Theme.of(context).colorScheme.surfaceBright).harmonizeWith(
      Theme.of(context).colorScheme.primaryContainer,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: FladderTheme.smallShape.borderRadius,
        color: backgroundColor.withAlpha(200),
        border: Border.all(color: backgroundColor.withAlpha(255)),
      ),
      child: DefaultTextStyle(
        style: Theme.of(
          context,
        ).textTheme.bodyMedium!.copyWith(color: iconColor ?? Theme.of(context).colorScheme.onSurface),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (icon != null) Icon(icon, size: 21, color: iconColor ?? Theme.of(context).colorScheme.onSurface),
            ?iconWidget,
            ?label,
          ],
        ),
      ),
    );
  }
}
