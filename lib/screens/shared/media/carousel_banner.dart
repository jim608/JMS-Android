import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/movie_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/screens/shared/media/banner_play_button.dart';
import 'package:fladder/screens/shared/media/components/media_play_button.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/fladder_image.dart';
import 'package:fladder/util/focus_provider.dart';
import 'package:fladder/util/humanize_duration.dart';
import 'package:fladder/util/item_base_model/item_base_model_extensions.dart';
import 'package:fladder/util/item_base_model/play_item_helpers.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/themes_data.dart';
import 'package:fladder/widgets/shared/ensure_visible.dart';
import 'package:fladder/widgets/shared/item_actions.dart';
import 'package:fladder/widgets/shared/jms_cinematic_style.dart';
import 'package:fladder/widgets/shared/modal_bottom_sheet.dart';

class CarouselBanner extends ConsumerStatefulWidget {
  final PageController? controller;
  final List<ItemBaseModel> items;
  final double maxHeight;
  final bool useClassicStyle;
  final bool cinematic;
  final ValueChanged<ItemBaseModel>? onSelect;
  const CarouselBanner({
    this.controller,
    required this.items,
    this.maxHeight = 250,
    this.useClassicStyle = false,
    this.cinematic = false,
    this.onSelect,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _CarouselBannerState();
}

class _CarouselBannerState extends ConsumerState<CarouselBanner> {
  final carouselController = CarouselController();
  final _pages = PageController(keepPage: false);
  PageController get _pageController => widget.controller ?? _pages;
  late int _page = _pageController.initialPage;
  bool showControls = false;

  @override
  void didUpdateWidget(CarouselBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller || oldWidget.useClassicStyle != widget.useClassicStyle) {
      _page = _pageController.initialPage;
    }
    _page = _page.clamp(0, math.max(0, widget.items.length - 1));
  }

  @override
  void dispose() {
    carouselController.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _pageBy(double distance) {
    final position = carouselController.position;
    final target = (position.pixels + distance).clamp(position.minScrollExtent, position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(target);
    } else {
      position.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    if (!widget.useClassicStyle) {
      return LayoutBuilder(builder: (context, bounds) => _buildSpotlight(context, bounds.maxWidth));
    }
    final pointer = AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          if (width <= 0 || constraints.maxHeight <= 0) return const SizedBox.shrink();
          final cardWidth = (constraints.maxHeight * 2.1)
              .clamp(250.0, math.max(251.0, MediaQuery.sizeOf(context).shortestSide * 0.75))
              .toDouble();
          final extent = widget.items.length == 1 ? width : math.min(width, cardWidth);
          final canPage = pointer && widget.items.length > 1 && widget.items.length * extent > width;
          return MouseRegion(
            onEnter: (_) => setState(() => showControls = true),
            onExit: (_) {
              if (showControls) setState(() => showControls = false);
            },
            child: Padding(
              padding: EdgeInsets.only(top: AdaptiveLayout.of(context).isDesktop ? 6 : 10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CarouselView.builder(
                    controller: carouselController,
                    itemExtent: extent,
                    itemCount: widget.items.length,
                    itemBuilder: (context, index) => _buildCard(widget.items[index], cardWidth),
                  ),
                  if (canPage && showControls)
                    Align(
                      alignment: Alignment.center,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          mainAxisSize: MainAxisSize.max,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          spacing: 4,
                          children: [
                            IconButton.filledTonal(
                              tooltip: MaterialLocalizations.of(context).previousPageTooltip,
                              onPressed: () => _pageBy(-extent),
                              icon: const Icon(Icons.chevron_left),
                            ),
                            IconButton.filledTonal(
                              tooltip: MaterialLocalizations.of(context).nextPageTooltip,
                              onPressed: () => _pageBy(extent),
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _goToPage(int index) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(index);
    } else {
      _pageController.animateToPage(index, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    }
  }

  Widget _buildSpotlight(BuildContext context, double width) {
    final strings = MaterialLocalizations.of(context);
    final count = widget.items.length;
    final current = _page.clamp(0, count - 1);
    final next = current + 1 < count ? widget.items[current + 1] : null;
    final cinematic = widget.cinematic;
    final spacing = cinematic ? JmsCinematicStyle.contentInset(width) : 0.0;
    final viewport = MediaQuery.sizeOf(context);
    final extraText = (MediaQuery.textScalerOf(context).scale(84) - 84).clamp(0.0, 220.0);
    final height = !cinematic
        ? widget.maxHeight - 6
        : width >= 720
        ? (viewport.height * .618).clamp(360.0, 760.0) + extraText
        : (width * 1.12).clamp(315.0, 460.0) + extraText;
    return Padding(
      padding: cinematic ? EdgeInsets.zero : const EdgeInsetsDirectional.fromSTEB(10, 6, 10, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: height,
            child: PageView.builder(
              controller: _pageController,
              allowImplicitScrolling: true,
              onPageChanged: (page) {
                setState(() => _page = page);
                widget.onSelect?.call(widget.items[page]);
              },
              itemCount: count,
              itemBuilder: (context, index) =>
                  ExcludeFocus(excluding: index != current, child: _buildCard(widget.items[index])),
            ),
          ),
          if (count > 1)
            Padding(
              padding: EdgeInsets.fromLTRB(spacing, 4, spacing, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: strings.previousPageTooltip,
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      visualDensity: VisualDensity.standard,
                    ),
                    onPressed: current == 0 ? null : () => _goToPage(current - 1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    '${strings.formatDecimal(current + 1)} / ${strings.formatDecimal(count)}',
                    textDirection: TextDirection.ltr,
                    semanticsLabel: strings.tabLabel(tabIndex: current + 1, tabCount: count),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Tooltip(
                        message: strings.nextPageTooltip,
                        child: TextButton.icon(
                          onPressed: next == null ? null : () => _goToPage(current + 1),
                          style: TextButton.styleFrom(
                            minimumSize: const Size.square(48),
                            visualDensity: VisualDensity.standard,
                          ),
                          iconAlignment: IconAlignment.end,
                          icon: const Icon(Icons.chevron_right),
                          label: next == null
                              ? const SizedBox.shrink()
                              : Text(next.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCard(ItemBaseModel item, [double? classicWidth]) {
    final classic = classicWidth != null;
    final cinematic = !classic && widget.cinematic;
    final border = BorderRadius.circular(
      cinematic
          ? 0
          : classic
          ? 18
          : 20,
    );
    return Padding(
      padding: classic ? const EdgeInsets.symmetric(horizontal: 6) : EdgeInsets.zero,
      child: Material(
        color: cinematic ? JmsCinematicStyle.canvasColor : Theme.of(context).colorScheme.surfaceContainerHigh,
        elevation: classic ? 3 : 0,
        shape: RoundedRectangleBorder(
          borderRadius: border,
          side: classic ? const BorderSide(color: Color(0x1AFFFFFF)) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showCaption = constraints.maxWidth >= 156;
            final wide = constraints.maxWidth >= 720;
            final text = Theme.of(context).textTheme;
            final label = item.label(context.localized);
            final subtitle = label == null || label.isEmpty || label == item.title ? item.subText : label;
            final input = AdaptiveLayout.inputDeviceOf(context);
            final details = FocusButton(
              borderRadius: border,
              onTap: () => item.navigateTo(context),
              onFocusChanged: (focused) {
                if (focused) this.context.ensureVisible();
              },
              onLongPress: input == InputDevice.pointer
                  ? null
                  : () => showBottomSheetPill(
                      context: context,
                      item: item,
                      content: (scrollContext, scrollController) => ListView(
                        shrinkWrap: true,
                        controller: scrollController,
                        children: item.generateActions(context, ref).listTileItems(scrollContext, useIcons: true),
                      ),
                    ),
              onSecondaryTapDown: input == InputDevice.touch
                  ? null
                  : (details) {
                      final offset = details.globalPosition;
                      showMenu(
                        context: context,
                        position: RelativeRect.fromLTRB(offset.dx, offset.dy, offset.dx, offset.dy),
                        items: item.generateActions(context, ref).popupMenuItems(useIcons: true),
                      );
                    },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (classic || !wide || cinematic)
                    FladderImage(
                      image: cinematic ? item.tvPosterLarge : item.bannerImage,
                      alignment: cinematic ? const Alignment(0, -.12) : null,
                      frameBuilder: cinematic && MediaQuery.disableAnimationsOf(context)
                          ? (_, child, _, _) => child
                          : null,
                    )
                  else
                    PositionedDirectional(
                      start: constraints.maxWidth * 0.32,
                      end: 0,
                      top: 0,
                      bottom: 0,
                      child: FladderImage(image: item.bannerImage),
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: classic
                          ? LinearGradient(
                              begin: AlignmentDirectional.bottomStart,
                              end: Alignment.topCenter,
                              colors: [
                                ThemesData.of(context).dark.colorScheme.primaryContainer.withValues(
                                  alpha: (constraints.maxWidth / classicWidth).clamp(0, 1),
                                ),
                                Colors.transparent,
                              ],
                            )
                          : cinematic && wide
                          ? const LinearGradient(
                              begin: AlignmentDirectional.centerStart,
                              end: AlignmentDirectional.centerEnd,
                              colors: [Color(0xEB040A0B), Color(0xA5040A0B), Colors.transparent],
                              stops: [0, .38, .76],
                            )
                          : wide
                          ? const LinearGradient(
                              begin: AlignmentDirectional.centerStart,
                              end: AlignmentDirectional.centerEnd,
                              stops: [0.32, 0.46, 0.65],
                              colors: [Color(0xFF14171D), Color(0xEA14171D), Color(0x0014171D)],
                            )
                          : const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: [0.16, 0.49, 0.78],
                              colors: [Color(0x0014171D), Color(0xB314171D), Color(0xFF14171D)],
                            ),
                    ),
                  ),
                  if (cinematic && wide)
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.transparent, JmsCinematicStyle.canvasColor],
                          stops: [0, .56, 1],
                        ),
                      ),
                    ),
                  if (classic && showCaption)
                    Align(
                      alignment: AlignmentDirectional.bottomStart,
                      child: Padding(
                        padding: EdgeInsetsDirectional.fromSTEB(16, 8, math.max(76.0, constraints.maxWidth * 0.2), 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Flexible(
                              child: Text(
                                item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: text.headlineMedium?.copyWith(color: Colors.white),
                              ),
                            ),
                            if (subtitle != null && subtitle.isNotEmpty && subtitle != item.title)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.titleMedium?.copyWith(color: Colors.white),
                                ),
                              ),
                          ],
                        ),
                      ),
                    )
                  else
                    Semantics(label: item.title),
                ],
              ),
              overlays: [
                if (classic && showCaption) ExcludeFocus(child: BannerPlayButton(item: item, useClassicStyle: true)),
              ],
            );
            if (classic) return details;
            return Stack(
              fit: StackFit.expand,
              children: [
                MergeSemantics(child: details),
                _SpotlightCaption(
                  item: item,
                  subtitle: subtitle,
                  wide: wide,
                  size: constraints.biggest,
                  cinematic: cinematic,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SpotlightCaption extends ConsumerWidget {
  const _SpotlightCaption({
    required this.item,
    required this.subtitle,
    required this.size,
    required this.wide,
    required this.cinematic,
  });

  final ItemBaseModel item;
  final String? subtitle;
  final Size size;
  final bool wide;
  final bool cinematic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    final inset = cinematic
        ? JmsCinematicStyle.contentInset(size.width)
        : wide
        ? 32.0
        : 18.0;
    final headingSize = cinematic
        ? (size.width * .0645).clamp(32.0, 100.0)
        : wide
        ? (size.width * 0.042).clamp(32.0, 48.0)
        : 28.0;
    final info = item.overview;
    final year = info.productionYear ?? info.yearAired;
    final original = switch (item) {
      MovieModel(:final originalTitle) || SeriesModel(:final originalTitle) => originalTitle.trim(),
      _ => '',
    };
    final metadata = <String>{
      if (cinematic && year != null) year.toString(),
      item.type.label(context.localized),
      if (cinematic) ...info.genres.where((genre) => genre.isNotEmpty).take(2),
      if (subtitle != null && subtitle!.isNotEmpty && subtitle != item.title && !cinematic) subtitle!,
      if (item.overview.runTime.humanize case final String duration) duration,
      if (cinematic && info.parentalRating?.isNotEmpty == true) info.parentalRating!,
    }.join('  ·  ');
    final summary = item.overview.summary.trim();
    final showSummary =
        (wide || (cinematic && size.width >= 360 && scaler.scale(16) <= 20)) &&
        summary.isNotEmpty &&
        size.height >= 2 * inset + scaler.scale(headingSize) * 2.2 + scaler.scale(16) * 5 + 80;
    return Align(
      alignment: wide && !cinematic ? AlignmentDirectional.centerStart : AlignmentDirectional.bottomStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: wide
              ? cinematic
                    ? size.width * .75
                    : math.min(size.width * 0.49, 620)
              : size.width,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            inset,
            cinematic ? 8 : inset,
            inset,
            cinematic ? (size.height * .055).clamp(14.0, 32.0) : inset,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cinematic)
                IgnorePointer(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(width: 23, height: 2, child: ColoredBox(color: JmsCinematicStyle.accentColor)),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          context.localized.recommended,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelLarge?.copyWith(color: const Color(0xFFD1EFE4), fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                )
              else
                IgnorePointer(
                  child: Text(
                    metadata,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelLarge?.copyWith(color: Colors.white70),
                  ),
                ),
              const SizedBox(height: 6),
              Flexible(
                child: IgnorePointer(
                  child: Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.headlineMedium?.copyWith(
                      fontSize: headingSize,
                      fontWeight: cinematic ? FontWeight.w800 : FontWeight.w700,
                      fontFamily: cinematic && wide ? 'serif' : null,
                      fontFamilyFallback: cinematic && wide ? const ['NotoSansTC'] : null,
                      letterSpacing: cinematic ? headingSize * (wide ? .045 : .012) : null,
                      height: 1.12,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              if (cinematic && original.isNotEmpty && original != item.title && scaler.scale(16) <= 22)
                IgnorePointer(
                  child: Text(
                    original,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelMedium?.copyWith(color: const Color(0xFFE4EEE9), letterSpacing: 2.4),
                  ),
                ),
              if (cinematic)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: IgnorePointer(
                    child: Text(
                      metadata,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(color: const Color(0xFFD9DFDC)),
                    ),
                  ),
                ),
              if (showSummary)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: IgnorePointer(
                    child: Text(
                      summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(color: Colors.white70),
                    ),
                  ),
                ),
              SizedBox(height: wide ? 20 : 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (!cinematic ||
                      (item.playAble &&
                          ref.watch(userProvider.select((account) => account?.policy?.enableMediaPlayback != false))))
                    Theme(
                      data: cinematic
                          ? Theme.of(context).copyWith(
                              colorScheme: Theme.of(context).colorScheme.copyWith(
                                primary: const Color(0xFFF8FAF8),
                                onPrimary: JmsCinematicStyle.canvasColor,
                              ),
                            )
                          : Theme.of(context),
                      child: MergeSemantics(
                        child: MediaPlayButton(
                          item: item,
                          autofocusOnDpad: false,
                          showRestartOption: false,
                          onPressed: (_) => item.play(context, ref),
                        ),
                      ),
                    ),
                  if (cinematic)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: const Color(0xB8263132),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(48, 48),
                        visualDensity: VisualDensity.standard,
                        side: const BorderSide(color: Colors.white30),
                      ),
                      onPressed: () => item.navigateTo(context, ref: ref),
                      icon: const Icon(Icons.info_outline_rounded),
                      label: Text(context.localized.showDetails),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
