import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart' as jelly;
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/screens/shared/media/poster_widget.dart';
import 'package:jms/screens/shared/media/tv_poster_row.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/widgets/shared/horizontal_list.dart';

class PosterRow extends ConsumerWidget {
  final List<ItemBaseModel> posters;
  final String label;
  final double? collectionAspectRatio;
  final Function()? onLabelClick;
  final EdgeInsets contentPadding;
  final Function(ItemBaseModel focused)? onFocused;
  final List<jelly.ImageType>? imagePriority;
  final bool tvMode;
  /// Uses the desktop shelf layout for videos, music and books by default.
  final bool? adaptiveCinematic;
  final bool showSyncStatus;
  final double revealAlignment;
  const PosterRow({
    required this.posters,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 16),
    required this.label,
    this.collectionAspectRatio,
    this.onLabelClick,
    this.onFocused,
    this.imagePriority,
    this.tvMode = false,
    this.adaptiveCinematic,
    this.showSyncStatus = false,
    this.revealAlignment = 0.5,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dominantRatio = collectionAspectRatio ?? posters.getMostCommonType.aspectRatio;
    final autoFocus = ref.read(argumentsStateProvider).htpcMode && FocusProvider.autoFocusOf(context);
    if (tvMode) {
      return TVPosterRow(
        posters: posters,
        label: label,
        primaryRatio: dominantRatio,
        contentPadding: contentPadding,
        onLabelClick: onLabelClick,
        onFocused: onFocused,
        autoFocus: autoFocus,
      );
    }

    Widget shelf({
      double? width,
      double? height,
      double? artworkRatio,
      bool insetViewport = false,
      int textLines = 3,
    }) {
      final cardRatio = width != null && height != null ? width / height : dominantRatio;
      final artworkPriority = imagePriority ??
          (artworkRatio != null && artworkRatio > 1
              ? const [jelly.ImageType.backdrop, jelly.ImageType.thumb, jelly.ImageType.primary]
              : null);
      final row = HorizontalList(
        contentPadding: insetViewport ? EdgeInsets.zero : contentPadding,
        cinematicShelf: artworkRatio != null,
        label: label,
        autoFocus: autoFocus,
        onLabelClick: onLabelClick,
        dominantRatio: cardRatio,
        items: posters,
        height: height,
        itemWidthBuilder: width == null ? null : (_) => width,
        revealAlignment: revealAlignment,
        onFocused: (index) => onFocused?.call(posters[index]),
        itemBuilder: (context, index) {
          final poster = posters[index];
          return PosterWidget(
            key: Key(poster.id),
            poster: poster,
            aspectRatio: cardRatio,
            artworkAspectRatio: artworkRatio,
            maxLines: textLines,
            showSyncStatus: showSyncStatus,
            imagePriority: artworkPriority,
          );
        },
      );
      // On desktop the scrollable itself ends at the gutters, so the next
      // card and its title cannot peek into the margin after a full page.
      return insetViewport ? Padding(padding: contentPadding, child: row) : row;
    }

    final layout = AdaptiveLayout.of(context);
    if (adaptiveCinematic == false || layout.viewSize == ViewSize.television) return shelf();
    final prefersLandscape = collectionAspectRatio == null &&
        imagePriority == null &&
        posters.every((poster) => switch (poster.type) {
              FladderItemType.movie ||
              FladderItemType.series ||
              FladderItemType.episode ||
              FladderItemType.season ||
              FladderItemType.video => true,
              _ => false,
            });
    final desktop = layout.useDesktopCinematicLayout;
    double? coverRatio;
    if (desktop && posters.isNotEmpty && collectionAspectRatio == null && imagePriority == null) {
      if (posters.every((item) => FladderItemType.musicPlayable.contains(item.type))) {
        coverRatio = 1;
      } else if (posters.every((item) => item.type == FladderItemType.book)) {
        coverRatio = 2 / 3;
      }
    }
    final useCinematic = adaptiveCinematic ?? (desktop && (prefersLandscape || coverRatio != null));
    if (!useCinematic || !ref.watch(adaptiveCinematicInterfaceProvider)) return shelf();

    final posterSize = ref.watch(clientSettingsProvider.select((value) => value.posterSize));
    // A series title can wrap without displacing either the episode name
    // or the season/episode number. Keep all artwork in a row aligned.
    final episodeRow = desktop && posters.any((item) => item.type == FladderItemType.episode);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth) return shelf();
        final available = constraints.maxWidth - contentPadding.horizontal;
        const spacing = HorizontalList.cinematicSpacing;
        var cards = available >= 720 ? 4.0 : (available >= 500 ? 2.6 : (prefersLandscape ? 1.65 : 2.4));
        final artworkRatio = prefersLandscape ? 16 / 9 : coverRatio ?? dominantRatio;
        if (desktop) {
          // Apply the same limits to every shelf before user zoom. Explicit
          // portrait artwork needs a height limit as well as a width limit.
          final maxWidth = math.min(coverRatio == null ? 400.0 : 240.0, artworkRatio * 320);
          cards = math.max(cards, ((available + spacing) / (maxWidth + spacing)).ceilToDouble());
        }
        final width = math.max(1.0, (available - spacing * (cards - 1)) / cards * posterSize);
        final text = Theme.of(context).textTheme;
        final scale = MediaQuery.textScalerOf(context);
        final title = scale.scale(text.titleMedium?.fontSize ?? 16) * 1.22;
        final caption = scale.scale(text.bodyMedium?.fontSize ?? 14) * 1.35;
        final textHeight = episodeRow ? 2 * (title + caption) : math.max(2 * title + caption, title + 2 * caption);
        return shelf(
          width: width,
          height: width / artworkRatio + 11 + textHeight,
          artworkRatio: artworkRatio,
          insetViewport: desktop,
          textLines: episodeRow ? 4 : 3,
        );
      },
    );
  }
}
