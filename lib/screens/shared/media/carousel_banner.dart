import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jms/util/interface_motion.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/shared/media/banner_play_button.dart';
import 'package:jms/screens/shared/media/components/media_play_button.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/humanize_duration.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/widgets/shared/animated_visibility.dart';
import 'package:jms/widgets/shared/ensure_visible.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';

bool _desktopSpotlight(BuildContext context) {
  final layout = AdaptiveLayout.of(context);
  return layout.isDesktop && !layout.controllerMode && layout.viewSize != ViewSize.television;
}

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
  final _cards = FocusNode();
  FocusNode? _beforeShelf;
  PageController get _pageController => widget.controller ?? _pages;
  late int _page = _pageController.initialPage;
  final _showControls = ValueNotifier(false);
  late Duration _pageDuration;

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
    _showControls.dispose();
    carouselController.dispose();
    _cards.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _pageBy(double distance) {
    final position = carouselController.position;
    final target = (position.pixels + distance).clamp(position.minScrollExtent, position.maxScrollExtent);
    if (_pageDuration == Duration.zero) {
      position.jumpTo(target);
    } else {
      position.animateTo(target, duration: _pageDuration, curve: InterfaceMotion.curve);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    _pageDuration = ref.watch(lowResourceModeProvider) ? Duration.zero : InterfaceMotion.of(context);
    if (!widget.useClassicStyle) {
      final controller = widget.cinematic && AdaptiveLayout.of(context).controllerMode;
      return Focus(
        canRequestFocus: false,
        onKeyEvent: controller ? _pageShortcut : null,
        onFocusChange: (focused) {
          if (!focused || !controller) return;
          final previous = _beforeShelf;
          _beforeShelf = null;
          if (previous != null && _cards.traversalDescendants.contains(previous)) previous.requestFocus();
          Scrollable.ensureVisible(
            context,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
            duration: _pageDuration,
            curve: Curves.easeOutCubic,
          );
        },
        child: LayoutBuilder(builder: (context, bounds) => _buildSpotlight(context, bounds.maxWidth)),
      );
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
            onEnter: (_) => _showControls.value = true,
            onExit: (_) => _showControls.value = false,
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
                  if (canPage)
                    ValueListenableBuilder(
                      valueListenable: _showControls,
                      builder: (context, visible, child) => AnimatedVisibility(
                        visible: visible,
                        duration: _pageDuration == Duration.zero ? Duration.zero : InterfaceMotion.feedback,
                        child: child,
                      ),
                      child: Align(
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
    if (_pageDuration == Duration.zero) {
      _pageController.jumpToPage(index);
    } else {
      _pageController.animateToPage(index, duration: _pageDuration, curve: InterfaceMotion.curve);
    }
  }

  KeyEventResult _pageShortcut(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _beforeShelf = FocusManager.instance.primaryFocus;
    }
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.gameButtonLeft1 || LogicalKeyboardKey.pageUp => -1,
      LogicalKeyboardKey.gameButtonRight1 || LogicalKeyboardKey.pageDown => 1,
      _ => 0,
    };
    if (step == 0 || widget.items.length < 2) return KeyEventResult.ignored;
    final target = _page + step;
    if (event is KeyDownEvent && target >= 0 && target < widget.items.length) _goToPage(target);
    return KeyEventResult.handled;
  }

  void _onPageChanged(int page) {
    final action = _cards.hasFocus && AdaptiveLayout.of(context).controllerMode
        ? _cards.traversalDescendants.toList().indexWhere((n) => n.hasPrimaryFocus)
        : -1;
    setState(() => _page = page);
    widget.onSelect?.call(widget.items[page]);
    if (action < 0) return;
    // Only the current page participates in traversal after ExcludeFocus updates.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || page != _page || !FocusProvider.canAutoFocus(context)) return;
      final focus = FocusManager.instance.primaryFocus;
      if (!_cards.hasFocus && focus != null && focus is! FocusScopeNode) return;
      final targets = _cards.traversalDescendants;
      (targets.elementAtOrNull(action) ?? targets.firstOrNull)?.requestFocus();
    });
  }

  Widget _buildSpotlight(BuildContext context, double width) {
    final strings = MaterialLocalizations.of(context);
    final count = widget.items.length;
    final current = _page.clamp(0, count - 1);
    final next = current + 1 < count ? widget.items[current + 1] : null;
    final cinematic = widget.cinematic;
    final contentWidth = width - AdaptiveLayout.of(context).sideBarWidth;
    final inlinePager = cinematic && AdaptiveLayout.of(context).controllerMode && contentWidth >= 720;
    final viewport = MediaQuery.sizeOf(context);
    final extraText = (MediaQuery.textScalerOf(context).scale(84) - 84).clamp(0.0, 220.0);
    final phone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    // Keep the laptop layout, but leave space for the shelves on larger monitors.
    final wideLimit = _desktopSpotlight(context) ? (viewport.height * .5).clamp(532.0, 800.0) : 800.0;
    final preferredHeight = contentWidth >= 720
        ? (viewport.height * .665).clamp(370.0, wideLimit) + extraText
        : (viewport.height * .71).clamp(345.0, 665.0) + extraText;
    // In landscape, reserve space for the phone dock and keep the actions
    // reachable even when large text would normally grow the banner.
    final height = !cinematic
        ? widget.maxHeight - 6
        : phone && viewport.width > viewport.height
        ? (viewport.height * .71 + extraText).clamp(244.0, math.max(244.0, viewport.height - 56)).toDouble()
        : math.min(preferredHeight, math.max(300.0, viewport.height));
    return Padding(
      padding: cinematic ? EdgeInsets.zero : const EdgeInsetsDirectional.fromSTEB(10, 6, 10, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: cinematic ? height.roundToDouble() : height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Focus(
                  focusNode: _cards,
                  canRequestFocus: false,
                  child: PageView.builder(
                    controller: _pageController,
                    allowImplicitScrolling: true,
                    onPageChanged: _onPageChanged,
                    itemCount: count,
                    itemBuilder: (context, index) =>
                        ExcludeFocus(excluding: index != current, child: _buildCard(widget.items[index])),
                  ),
                ),
                if (cinematic && count > 1)
                  Align(
                    alignment: inlinePager ? AlignmentDirectional.bottomEnd : Alignment.bottomCenter,
                    child: Padding(
                      padding: inlinePager
                          ? EdgeInsetsDirectional.only(end: JmsCinematicStyle.contentInset(contentWidth), bottom: 53)
                          : AdaptiveLayout.adaptivePadding(context, horizontalPadding: 0),
                      child: _pageControls(strings, current, count),
                    ),
                  ),
              ],
            ),
          ),
          if (!cinematic && count > 1)
            Padding(
              padding: const EdgeInsets.only(top: 4),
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

  Widget _pageControls(MaterialLocalizations strings, int current, int count) {
    final controller = AdaptiveLayout.of(context).controllerMode;
    final visible = math.min(count, 7);
    final start = (current - visible ~/ 2).clamp(0, count - visible);
    final duration = _pageDuration;
    final style = IconButton.styleFrom(
      minimumSize: const Size.square(48),
      visualDensity: VisualDensity.standard,
      foregroundColor: Colors.white70,
      disabledForegroundColor: Colors.white24,
      iconSize: 19,
    );
    Widget pageButton(bool previous) {
      final target = current + (previous ? -1 : 1);
      final enabled = target >= 0 && target < count;
      final arrow = Icon(previous ? Icons.chevron_left_rounded : Icons.chevron_right_rounded);
      return ExcludeFocus(
        excluding: !enabled,
        child: IconButton(
          style: style,
          tooltip: previous ? strings.previousPageTooltip : strings.nextPageTooltip,
          onPressed: enabled ? () => _goToPage(target) : null,
          icon: !controller
              ? arrow
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (previous) arrow,
                    Text(
                      previous ? 'L1' : 'R1',
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                    if (!previous) arrow,
                  ],
                ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        pageButton(true),
        Flexible(
          child: Semantics(
            label: strings.tabLabel(tabIndex: current + 1, tabCount: count),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                spacing: 7,
                children: [
                  for (var index = start; index < start + visible; index++)
                    AnimatedContainer(
                      duration: duration,
                      curve: InterfaceMotion.curve,
                      width: index == current ? 17 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: index == current ? Colors.white : Colors.white38,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        pageButton(false),
      ],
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
            final wide = constraints.maxWidth - (cinematic ? AdaptiveLayout.of(context).sideBarWidth : 0) >= 720;
            final text = Theme.of(context).textTheme;
            final label = item.label(context.localized);
            final subtitle = label == null || label.isEmpty || label == item.title ? item.subText : label;
            final input = AdaptiveLayout.inputDeviceOf(context);
            final portraitPhone =
                cinematic &&
                AdaptiveLayout.viewSizeOf(context) == ViewSize.phone &&
                MediaQuery.orientationOf(context) == Orientation.portrait;
            final ratio = item.primaryRatio ?? 0;
            final poster = portraitPhone && ratio >= .5 && ratio < 1 ? item.images?.primary : null;
            final next = !classic && widget.items.elementAtOrNull(_page)?.id == item.id
                ? widget.items.elementAtOrNull(_page + 1)
                : null;
            final nextRatio = next?.primaryRatio ?? 0;
            final nextPortrait = portraitPhone && nextRatio >= .5 && nextRatio < 1 ? next?.images?.primary : null;
            final preload = cinematic ? nextPortrait ?? next?.tvPosterLarge : next?.bannerImage;
            // A landscape backdrop filling a tall hero loses most of its frame.
            // Fade a centered square into the caption area instead.
            final wideArt =
                portraitPhone &&
                poster == null &&
                (item.getPosters?.backDrop?.isNotEmpty == true ||
                    ratio >= 1 ||
                    (item.type == FladderItemType.episode && item.images?.primary != null));
            final artFraction = wideArt ? math.min(1.0, constraints.biggest.aspectRatio) : 1.0;
            // A very wide cover crop cuts off the top and bottom of episode stills.
            // Let the caption end of the banner fade into the canvas instead.
            final artStart = cinematic && wide && _desktopSpotlight(context)
                ? (1 - 2.45 / constraints.biggest.aspectRatio).clamp(0.0, .28)
                : 0.0;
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
                    PositionedDirectional(
                      start: constraints.maxWidth * artStart,
                      end: 0,
                      top: 0,
                      bottom: constraints.maxHeight * (1 - artFraction),
                      child: JmsImage(
                        image: cinematic ? poster ?? item.tvPosterLarge : item.bannerImage,
                        preload: preload,
                        alignment: portraitPhone
                            ? Alignment.center
                            : cinematic
                            ? Alignment(wide ? 0 : .51, -.12)
                            : null,
                        frameBuilder: cinematic && MediaQuery.disableAnimationsOf(context)
                            ? (_, child, _, _) => child
                            : null,
                      ),
                    )
                  else
                    PositionedDirectional(
                      start: constraints.maxWidth * 0.32,
                      end: 0,
                      top: 0,
                      bottom: 0,
                      child: JmsImage(image: item.bannerImage, preload: preload),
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
                          : artStart > 0
                          ? LinearGradient(
                              begin: AlignmentDirectional.centerStart,
                              end: AlignmentDirectional.centerEnd,
                              colors: const [JmsCinematicStyle.canvasColor, Color(0x7508090B), Colors.transparent],
                              stops: [artStart, artStart + (1 - artStart) * .3, artStart + (1 - artStart) * .68],
                            )
                          : cinematic && wide
                          ? const LinearGradient(
                              begin: AlignmentDirectional.centerStart,
                              end: AlignmentDirectional.centerEnd,
                              colors: [Color(0xB308090B), Color(0x7508090B), Colors.transparent],
                              stops: [0, .35, .74],
                            )
                          : cinematic
                          ? LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: const [
                                Color(0x60000000),
                                Colors.transparent,
                                Color(0xAA08090B),
                                JmsCinematicStyle.canvasColor,
                              ],
                              stops: [0, .25 * artFraction, .7 * artFraction, artFraction],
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
                          colors: [
                            Color(0x4408090B),
                            Colors.transparent,
                            Color(0x4608090B),
                            JmsCinematicStyle.canvasColor,
                          ],
                          stops: [0, .23, .63, 1],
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
                ExcludeFocus(
                  excluding: cinematic && AdaptiveLayout.of(context).controllerMode,
                  child: MergeSemantics(child: details),
                ),
                _SpotlightCaption(
                  item: item,
                  subtitle: subtitle,
                  wide: wide,
                  size: constraints.biggest,
                  cinematic: cinematic,
                  hasPager: cinematic && widget.items.length > 1,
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
    required this.hasPager,
  });

  final ItemBaseModel item;
  final String? subtitle;
  final Size size;
  final bool wide;
  final bool cinematic;
  final bool hasPager;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    final compact = cinematic && !wide;
    final shortBanner = cinematic && size.height < 345 + math.max(0, scaler.scale(64) - 64);
    final phone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final width = size.width - (cinematic ? AdaptiveLayout.of(context).sideBarWidth : 0);
    final inset = cinematic ? JmsCinematicStyle.contentInset(width) : (wide ? 32.0 : 18.0);
    final headingSize = shortBanner
        ? 28.0
        : cinematic && wide && _desktopSpotlight(context)
        ? (width * .042).clamp(32.0, 60.0)
        : cinematic
        ? (width * (wide ? .057 : .093)).clamp(32.0, wide ? 86.0 : 46.0)
        : wide
        ? (size.width * 0.042).clamp(32.0, 48.0)
        : 28.0;
    final info = item.overview;
    final year = info.productionYear ?? info.yearAired;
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
        wide &&
        summary.isNotEmpty &&
        size.height >= 2 * inset + scaler.scale(headingSize) * 2.2 + scaler.scale(16) * 5 + 80;
    final headingStyle = (text.headlineMedium ?? const TextStyle()).copyWith(
      fontSize: headingSize,
      fontWeight: cinematic ? FontWeight.w800 : FontWeight.w700,
      letterSpacing: cinematic ? -headingSize * .025 : null,
      height: 1.15,
      color: Colors.white,
    );
    final titleAlign = compact ? TextAlign.center : TextAlign.start;
    final title = cinematic
        ? _SpotlightTitle(
            title: item.title,
            style: headingStyle,
            align: titleAlign,
            maxLines: phone && !shortBanner ? 3 : 2,
          )
        : Text(
            item.title,
            textAlign: titleAlign,
            maxLines: shortBanner ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: headingStyle,
          );
    final logo = cinematic ? item.tvPosterLogo : null;
    Widget heading = title;
    if (logo != null) {
      Widget logoBox(Widget child) => SizedBox(width: wide ? 385 : 228, height: wide ? 118 : 76, child: child);
      // The server can provide a logo URL even when the image is missing.
      // Only constrain the decoded image. Loading and error text need the full caption area.
      heading = JmsImage(
        image: logo,
        fit: BoxFit.contain,
        stackFit: StackFit.loose,
        alignment: compact ? Alignment.bottomCenter : AlignmentDirectional.bottomStart,
        disableBlur: true,
        frameBuilder: (_, child, frame, _) => frame == null ? title : logoBox(child),
        imageErrorBuilder: (_, _, _) => title,
      );
    }
    final canPlay =
        !cinematic ||
        (item.playAble &&
            ref.watch(
              userProvider.select(
                (account) => account?.policy?.enableMediaPlayback != false && account?.policy?.isDisabled != true,
              ),
            ));
    final autofocus =
        cinematic &&
        AdaptiveLayout.of(context).controllerMode &&
        FocusProvider.canAutoFocus(context) &&
        FocusScope.of(context).focusedChild == null;
    Widget actions(List<Widget> buttons) {
      if (shortBanner) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            if (canPlay) Flexible(child: buttons.first),
            ...buttons.skip(canPlay ? 1 : 0),
          ],
        );
      }
      return Wrap(
        alignment: compact ? WrapAlignment.center : WrapAlignment.start,
        spacing: 12,
        runSpacing: 8,
        children: buttons,
      );
    }

    return Padding(
      padding: cinematic
          ? AdaptiveLayout.adaptivePadding(
              context,
              horizontalPadding: inset,
            ).copyWith(top: MediaQuery.paddingOf(context).top + (phone ? 64 : 78), bottom: hasPager ? 52 : 28)
          : EdgeInsets.all(inset),
      child: Align(
        alignment: compact
            ? Alignment.bottomCenter
            : cinematic || !wide
            ? AlignmentDirectional.bottomStart
            : AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: !wide
                ? width
                : cinematic
                ? (width * .53).clamp(450.0, 770.0)
                : math.min(size.width * .49, 620) - inset * 2,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            children: [
              if (!cinematic) ...[
                IgnorePointer(
                  child: Text(
                    metadata,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelLarge?.copyWith(color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Flexible(child: IgnorePointer(child: heading)),
              if (cinematic && !shortBanner)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: IgnorePointer(
                    child: Text(
                      metadata,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: .83),
                        fontWeight: FontWeight.w600,
                      ),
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
                      style: text.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: .88), height: 1.45),
                    ),
                  ),
                ),
              SizedBox(height: shortBanner ? 8 : wide ? 23 : 17),
              actions([
                if (canPlay)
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
                        autofocusOnDpad: autofocus,
                        cinematic: cinematic,
                        showRestartOption: false,
                        onPressed: (_) => item.play(context, ref),
                      ),
                    ),
                  ),
                if (cinematic) ...[
                  if (width > 338 && scaler.scale(16) < 21) _SpotlightFavorite(key: ValueKey(item.id), item: item),
                  IconButton.filled(
                    autofocus: autofocus && !canPlay,
                    tooltip: context.localized.showDetails,
                    style: _spotlightStyle,
                    onPressed: () => item.navigateTo(context, ref: ref),
                    icon: const Icon(Icons.info_outline_rounded),
                  ),
                ],
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpotlightTitle extends StatelessWidget {
  const _SpotlightTitle({required this.title, required this.style, required this.align, required this.maxLines});

  final String title;
  final TextStyle style;
  final TextAlign align;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, bounds) {
        final scaler = MediaQuery.textScalerOf(context);
        const minSize = 18.0;
        // Keep the font's natural outer bounds even when the two lines use tighter leading.
        final behavior = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone
            ? null
            : const TextHeightBehavior(applyHeightToFirstAscent: false, applyHeightToLastDescent: false);
        final lines = (bounds.maxHeight / (scaler.scale(minSize) * style.height!)).floor().clamp(1, maxLines);
        final measure = TextPainter(
          textHeightBehavior: behavior,
          textDirection: Directionality.of(context),
          textScaler: scaler,
          locale: Localizations.maybeLocaleOf(context),
          maxLines: lines,
        );
        var fitted = style;
        while (fitted.fontSize! > minSize) {
          measure.text = TextSpan(text: title, style: fitted);
          measure.layout(maxWidth: bounds.maxWidth);
          if (!measure.didExceedMaxLines && measure.height <= bounds.maxHeight) break;
          final smaller = math.max(minSize, fitted.fontSize! * .9);
          fitted = style.copyWith(fontSize: smaller, letterSpacing: -smaller * .025);
        }
        measure.dispose();
        return Text(
          title,
          style: fitted,
          textAlign: align,
          textHeightBehavior: behavior,
          maxLines: lines,
          overflow: TextOverflow.ellipsis,
        );
      },
    );
  }
}

final _spotlightStyle =
    IconButton.styleFrom(
      minimumSize: const Size.square(50),
      shape: const CircleBorder(),
      backgroundColor: const Color(0x9925292F),
      foregroundColor: Colors.white,
    ).copyWith(
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? const BorderSide(color: Colors.white, width: 2)
            : const BorderSide(color: Colors.white24),
      ),
    );

class _SpotlightFavorite extends ConsumerStatefulWidget {
  const _SpotlightFavorite({required this.item, super.key});
  final ItemBaseModel item;
  @override
  ConsumerState<_SpotlightFavorite> createState() => _SpotlightFavoriteState();
}

class _SpotlightFavoriteState extends ConsumerState<_SpotlightFavorite> {
  bool saving = false;
  bool? saved;
  @override
  void didUpdateWidget(_SpotlightFavorite oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.item.userData.isFavourite != oldWidget.item.userData.isFavourite) saved = null;
  }

  Future<void> _save(bool value) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final response = await ref.read(userProvider.notifier).setAsFavorite(value, widget.item.id);
      if (!mounted) return;
      if (response == null || !response.isSuccessful) throw StateError('Favorite update failed');
      saved = response.body?.isFavourite ?? value;
    } catch (_) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.localized.error)));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = saved ?? widget.item.userData.isFavourite;
    return IconButton.filled(
      tooltip: active ? context.localized.removeAsFavorite : context.localized.addAsFavorite,
      style: _spotlightStyle,
      icon: Icon(active ? Icons.check_rounded : Icons.add_rounded),
      onPressed: () => _save(!active),
    );
  }
}
