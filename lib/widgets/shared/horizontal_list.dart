import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/screens/shared/media/poster_widget.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/jms_smooth_scroll.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/sticky_header_text.dart';
import 'package:jms/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:jms/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';
import 'package:jms/widgets/shared/focus_row.dart';

class HorizontalList<T> extends ConsumerStatefulWidget {
  static const double itemSpacing = 8;
  static const double cinematicSpacing = 14;
  final bool cinematicShelf;
  final bool autoFocus;
  final String? label;
  final List<Widget> titleActions;
  final VerticalDirection? titleActionsPosition;
  final Function()? onLabelClick;
  final String? subtext;
  final List<T> items;
  final int? startIndex;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final Function(int index)? onFocused;
  final bool scrollToEnd;
  final EdgeInsets contentPadding;
  final double? dominantRatio;
  final double? height;
  final bool shrinkWrap;
  final double Function(int index)? itemWidthBuilder;
  final ValueChanged<bool>? onFocusChange;
  final BuildContext? revealContext;
  final double trailingSpace;
  final double revealAlignment;

  const HorizontalList({
    this.autoFocus = false,
    this.cinematicShelf = false,
    required this.items,
    required this.itemBuilder,
    this.onFocused,
    this.startIndex,
    this.height,
    this.label,
    this.titleActions = const [],
    this.titleActionsPosition = VerticalDirection.up,
    this.onLabelClick,
    this.scrollToEnd = false,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 16),
    this.subtext,
    this.shrinkWrap = false,
    this.dominantRatio,
    this.itemWidthBuilder,
    this.onFocusChange,
    this.revealContext,
    this.trailingSpace = 0,
    this.revealAlignment = 0.5,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _HorizontalListState();
}

class _HorizontalListState extends ConsumerState<HorizontalList> with TickerProviderStateMixin {
  final FocusNode parentNode = RailFocusNode();
  FocusNode? lastFocused;
  final GlobalKey _firstItemKey = GlobalKey();
  final GlobalKey _listViewKey = GlobalKey();
  final ScrollController _scrollController = JmsSmoothScrollController();
  double get contentPadding => widget.cinematicShelf ? HorizontalList.cinematicSpacing : HorizontalList.itemSpacing;
  double? get _cinematicStride => widget.cinematicShelf && widget.itemWidthBuilder != null && widget.items.isNotEmpty
      ? widget.itemWidthBuilder!(0) + contentPadding
      : null;
  double? contentWidth;
  double? _firstItemWidth;
  bool hasFocus = false;
  bool _hasOverflow = false;
  static _HorizontalListState? _lastRevealed;

  AnimationController? _scrollAnimation;

  @override
  void initState() {
    super.initState();
    _measureFirstItem();
  }

  @override
  void didUpdateWidget(covariant HorizontalList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.height != widget.height) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _measureFirstItem();
      });
    }
  }

  @override
  void dispose() {
    if (_lastRevealed == this) _lastRevealed = null;
    _disposeScrollAnimation();
    parentNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _disposeScrollAnimation() {
    final controller = _scrollAnimation;
    _scrollAnimation = null;
    controller?.dispose();
  }

  void _revealVertically(Duration duration) {
    final previous = _lastRevealed;
    _lastRevealed = this;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !hasFocus) return;
      final revealContext = widget.revealContext ?? context;
      final box = revealContext.findRenderObject();
      if (box is! RenderBox || !box.attached) return;
      final scrollable = Scrollable.maybeOf(revealContext, axis: Axis.vertical);
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (scrollable == null || viewport == null) return;
      final collapse = previous != null && previous != this && previous.mounted ? previous._pendingCollapse(box) : 0.0;
      final position = scrollable.position;
      final target = viewport.getOffsetToReveal(box, widget.revealAlignment).offset - collapse;
      position.moveTo(
        target.clamp(position.minScrollExtent, math.max(position.minScrollExtent, position.maxScrollExtent - collapse)),
        duration: InterfaceMotion.resolve(context, duration),
        curve: Curves.fastOutSlowIn,
      );
    });
  }

  double _pendingCollapse(RenderBox below) {
    final revealBox = widget.revealContext?.findRenderObject();
    final railBox = context.findRenderObject();
    if (revealBox is! RenderBox || railBox is! RenderBox || !revealBox.attached || !railBox.attached) return 0;
    if (revealBox.localToGlobal(Offset.zero).dy >= below.localToGlobal(Offset.zero).dy) return 0;
    return math.max(0, revealBox.size.height - railBox.size.height);
  }

  void _measureFirstItem() {
    if (!mounted || _firstItemWidth != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final itemContext = _firstItemKey.currentContext;
      if (itemContext != null) {
        final box = itemContext.findRenderObject() as RenderBox;
        _firstItemWidth = box.size.width;
        _scrollToPosition(widget.startIndex ?? 0);
      }

      if ((FocusProvider.autoFocusOf(context) || widget.autoFocus) &&
          AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) {
        final nodesOnSameRow = _nodesInRow(parentNode);
        final initialNode = _nodeForItemIndex(context, nodesOnSameRow, widget.startIndex ?? 0);
        initialNode?.requestFocus();
      }
    });
  }

  final Duration scrollMinDuration = const Duration(milliseconds: 75);
  final Duration scrollMaxDuration = const Duration(milliseconds: 275);

  Duration _durationForInterval(int? intervalMillis) {
    if (intervalMillis == null) return scrollMaxDuration;

    const minInterval = 50;
    const maxInterval = 300;

    final clamped = intervalMillis.clamp(minInterval, maxInterval);
    final t = (clamped - minInterval) / (maxInterval - minInterval);
    final minMs = scrollMinDuration.inMilliseconds;
    final maxMs = scrollMaxDuration.inMilliseconds;
    final ms = (minMs + t * (maxMs - minMs)).round();
    return Duration(milliseconds: ms);
  }

  double _cumulativeOffset(int index) {
    final widthBuilder = widget.itemWidthBuilder;
    if (widthBuilder == null) {
      return index * ((_firstItemWidth ?? 0) + contentPadding);
    }
    double offset = 0;
    for (var i = 0; i < index; i++) {
      offset += widthBuilder(i) + contentPadding;
    }
    return offset;
  }

  Future<void> _scrollToPosition(int index, {Duration? duration, bool instant = false}) async {
    if (!mounted || _firstItemWidth == null || !_scrollController.hasClients) return;

    final target = _cumulativeOffset(index).clamp(0, _scrollController.position.maxScrollExtent);

    _disposeScrollAnimation();
    if (_scrollController.offset == target) return;

    if (instant || MediaQuery.disableAnimationsOf(context)) {
      if (_scrollController.hasClients) _scrollController.jumpTo(target.toDouble());
      return;
    }

    final controller = AnimationController(
      vsync: this,
      duration: duration ?? scrollMaxDuration,
    );

    _scrollAnimation = controller;

    final tween = Tween<double>(
      begin: _scrollController.offset,
      end: target.toDouble(),
    );

    final animation = CurvedAnimation(
      parent: controller,
      curve: Curves.fastOutSlowIn,
    );

    controller.addListener(() {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(tween.evaluate(animation));
      }
    });

    try {
      await controller.forward().orCancel;
    } on TickerCanceled {
      // Replaced scrolls and route disposal cancel the pending animation.
    } finally {
      animation.dispose();
      if (identical(_scrollAnimation, controller)) {
        _scrollAnimation = null;
        controller.dispose();
      }
    }
  }

  void _page(int direction, {bool toEdge = false}) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    var end = position.maxScrollExtent;
    var target = position.pixels + direction * MediaQuery.sizeOf(context).width / 1.75;
    final stride = _cinematicStride;
    if (stride != null) {
      // The cinematic shelf has uniform cards. Keep a partly visible card
      // after a trackpad swipe and page by the number of whole cards that fit.
      final available = position.viewportDimension - widget.contentPadding.horizontal + contentPadding;
      final count = math.max(1, ((available + .01) / stride).floor());
      final start = direction > 0
          ? ((position.pixels + .01) / stride).floor()
          : ((position.pixels - .01) / stride).ceil();
      target = (start + direction * count) * stride;
      // ListView.separated estimates the remaining extent from a mix of
      // narrow gaps and wide cards, which can cut the last page short.
      end = math.max(0, widget.items.length * stride - available + widget.trailingSpace);
    }
    if (toEdge) target = direction > 0 ? end : position.minScrollExtent;
    _disposeScrollAnimation();
    position.moveTo(
      target.clamp(position.minScrollExtent, end),
      clamp: false,
      duration: InterfaceMotion.of(context),
      curve: Curves.easeInOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = AdaptiveLayout.of(context);
    final input = layout.inputDevice;
    // Desktop arrow keys change the active input but keep the mouse controls
    // available. Removing them would resize every shelf on each switch.
    final hasPointer = input == InputDevice.pointer ||
        (widget.cinematicShelf && layout.useDesktopCinematicLayout && input == InputDevice.dPad);
    // Held directions can advance three cards during a single reveal.
    // Traversal needs their FocusNodes mounted before the next repeat.
    final stride = _cinematicStride;
    final prefetch = input == InputDevice.dPad && stride != null;
    final cache = prefetch && hasFocus ? 3.0 * stride : _firstItemWidth ?? 250.0;
    final classic = ref.watch(classicInterfaceProvider);
    final canPage = hasPointer && (classic || _hasOverflow);
    final canReturnToCurrent = widget.startIndex != null && _hasOverflow;
    final titleBarWidget = Padding(
      padding: widget.contentPadding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.label != null)
                  Flexible(
                    child: ExcludeFocus(
                      child: StickyHeaderText(
                        label: widget.label ?? "",
                        onClick: input == InputDevice.dPad ? null : widget.onLabelClick,
                      ),
                    ),
                  ),
                if (widget.subtext != null)
                  Flexible(
                    child: ExcludeFocus(
                      child: Text(
                        widget.subtext!,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                            ),
                      ),
                    ),
                  ),
                ...widget.titleActions
              ],
            ),
          ),
          if (widget.items.length > 1 && (canPage || canReturnToCurrent))
            ExcludeFocus(
              child: Card(
                elevation: classic ? 5 : 0,
                color: widget.cinematicShelf
                    ? Colors.transparent
                    : classic ? Theme.of(context).colorScheme.surface : Theme.of(context).colorScheme.surfaceContainerHigh,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (canPage)
                      GestureDetector(
                        onLongPress: () => _page(-1, toEdge: true),
                        child: IconButton(
                            tooltip: MaterialLocalizations.of(context).previousPageTooltip,
                            onPressed: () => _page(-1),
                            icon: Icon(
                              classic ? IconsaxPlusLinear.arrow_left_1 : Icons.chevron_left,
                              size: widget.cinematicShelf ? 26 : 20,
                            )),
                      ),
                    if (canReturnToCurrent)
                      IconButton(
                          tooltip: context.localized.scrollToCurrentItem,
                          onPressed: () => _scrollToPosition(widget.startIndex!),
                          icon: const Icon(
                            Icons.circle,
                            size: 16,
                          )),
                    if (canPage)
                      GestureDetector(
                        onLongPress: () => _page(1, toEdge: true),
                        child: IconButton(
                            tooltip: MaterialLocalizations.of(context).nextPageTooltip,
                            onPressed: () => _page(1),
                            icon: Icon(
                              classic ? IconsaxPlusLinear.arrow_right_3 : Icons.chevron_right,
                              size: widget.cinematicShelf ? 26 : 20,
                            )),
                      ),
                  ],
                ),
              ),
            ),
        ].addPadding(const EdgeInsets.symmetric(horizontal: 6)),
      ),
    );
    final hasLabel = widget.label != null || widget.titleActions.isNotEmpty;
    final rail = RepaintBoundary(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (hasLabel && widget.titleActionsPosition == VerticalDirection.up) titleBarWidget,
          FocusRow(
            focusNode: parentNode,
            traversalPolicy: HorizontalRailFocus(
              parentNode: parentNode,
              scrollController: _scrollController,
              firstItemWidth: _firstItemWidth ?? 250,
              onFocused: (node, {int? intervalMillis}) {
                lastFocused = node;
                final correctIndex = _getCorrectIndexForNode(node);
                if (correctIndex != -1) {
                  widget.onFocused?.call(correctIndex);
                  // Cinematic posters use FocusButton's keep-visible behavior.
                  // A second scroll would pull each card to the leading edge.
                  if (!widget.cinematicShelf) {
                    _scrollToPosition(correctIndex, duration: _durationForInterval(intervalMillis));
                  }
                }
              },
            ),
            onFocusChange: (value) {
              widget.onFocusChange?.call(value);
              if (value == hasFocus) return;
              if (prefetch) {
                setState(() => hasFocus = value);
              } else {
                hasFocus = value;
              }
              if (value) {
                final nodesOnSameRow = _nodesInRow(parentNode);
                final currentNode = nodesOnSameRow.contains(lastFocused)
                    ? lastFocused
                    : _firstFullyVisibleNode(context, nodesOnSameRow);

                if (currentNode != null) {
                  lastFocused = currentNode;
                  final correctIndex = _getCorrectIndexForNode(currentNode);

                  if (widget.onFocused != null) {
                    if (correctIndex != -1) {
                      widget.onFocused!(correctIndex);
                    }
                  }
                  currentNode.requestFocus();
                  _revealVertically(_durationForInterval(null));
                }
              }
            },
            onGroupFocused: (groupNode) {
              final nodesOnSameRow = _nodesInRow(parentNode);
              final currentNode =
                  nodesOnSameRow.contains(lastFocused) ? lastFocused : _firstFullyVisibleNode(context, nodesOnSameRow);

              if (currentNode != null) {
                lastFocused = currentNode;
                final correctIndex = _getCorrectIndexForNode(currentNode);
                if (widget.onFocused != null) {
                  if (correctIndex != -1) widget.onFocused!(correctIndex);
                }
                currentNode.requestFocus();
                _revealVertically(_durationForInterval(null));
              }
            },
            child: SizedBox(
              height: widget.height ??
                  ((AdaptiveLayout.poster(context).size *
                              ref.watch(clientSettingsProvider.select((value) => value.posterSize))) /
                          math.pow((widget.dominantRatio ?? 1.0), 0.55)) *
                      0.72,
              child: ListView.separated(
                key: _listViewKey,
                controller: _scrollController,
                clipBehavior: widget.cinematicShelf && layout.useDesktopCinematicLayout ? Clip.hardEdge : Clip.none,
                scrollDirection: Axis.horizontal,
                padding: widget.contentPadding.add(EdgeInsetsDirectional.only(end: widget.trailingSpace)),
                scrollCacheExtent: ScrollCacheExtent.pixels(cache),
                itemBuilder: (context, index) => index == widget.items.length
                    ? PosterPlaceHolder(
                        onTap: widget.onLabelClick ?? () {},
                        aspectRatio: widget.dominantRatio ?? AdaptiveLayout.poster(context).ratio,
                      )
                    : Container(
                        key: index == 0 ? _firstItemKey : null,
                        child: widget.itemBuilder(context, index),
                      ),
                separatorBuilder: (context, index) => SizedBox(width: contentPadding),
                itemCount: widget.onLabelClick != null && input == InputDevice.dPad
                    ? widget.items.length + 1
                    : widget.items.length,
              ),
            ),
          ),
          if (hasLabel && widget.titleActionsPosition == VerticalDirection.down) titleBarWidget,
        ],
      ),
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (event) {
        if (event.depth == 0 && event.metrics.axis == Axis.horizontal) {
          final overflow = event.metrics.maxScrollExtent > event.metrics.minScrollExtent;
          if (_hasOverflow != overflow) setState(() => _hasOverflow = overflow);
        }
        return false;
      },
      // Web normally scrolls with arrows. Keep directional traversal local
      // to the focused shelf so text fields and the rest of the page are unaffected.
      child: kIsWeb && widget.cinematicShelf && layout.useDesktopCinematicLayout
          ? Shortcuts(shortcuts: ControllerNavigation.directionalShortcuts, child: rail)
          : rail,
    );
  }

  int _getCorrectIndexForNode(FocusNode node) {
    if (!mounted || _firstItemWidth == null || !_scrollController.hasClients || node.context == null) return -1;

    final scrollableContext = _listViewKey.currentContext;
    if (scrollableContext == null || !scrollableContext.mounted) return -1;

    final scrollableBox = scrollableContext.findRenderObject() as RenderBox?;
    final itemBox = node.context!.findRenderObject() as RenderBox?;
    if (scrollableBox == null || itemBox == null) return -1;

    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final itemTopLeft = itemBox.localToGlobal(Offset.zero, ancestor: scrollableBox);
    final itemTopRight = itemBox.localToGlobal(Offset(itemBox.size.width, 0), ancestor: scrollableBox);
    final viewportWidth = scrollableBox.size.width;
    final startPadding = isRtl ? widget.contentPadding.right : widget.contentPadding.left;
    final leadingInViewport = isRtl ? (viewportWidth - itemTopRight.dx) : itemTopLeft.dx;
    final offset = leadingInViewport + _scrollController.offset - startPadding;

    if (widget.itemWidthBuilder != null) {
      double cumulative = 0;
      for (var i = 0; i < widget.items.length; i++) {
        final w = widget.itemWidthBuilder!(i);
        if (offset < cumulative + w + contentPadding / 2) return i;
        cumulative += w + contentPadding;
      }
      return widget.items.length - 1;
    }

    final totalItemWidth = _firstItemWidth! + contentPadding;
    final index = ((offset + totalItemWidth / 2) ~/ totalItemWidth).clamp(0, widget.items.length - 1);

    return index;
  }
}

FocusNode? _firstFullyVisibleNode(
  BuildContext context,
  List<FocusNode> nodes,
) {
  if (nodes.isEmpty) return null;
  final isRtl = Directionality.of(context) == TextDirection.rtl;

  final scrollable = Scrollable.of(context);

  final viewportBox = scrollable.context.findRenderObject() as RenderBox;
  final viewportSize = viewportBox.size;

  for (final node in isRtl ? nodes.reversed : nodes) {
    final renderObj = node.context?.findRenderObject();
    if (renderObj is RenderBox) {
      final topLeft = renderObj.localToGlobal(Offset.zero, ancestor: viewportBox);
      final bottomRight = renderObj.localToGlobal(renderObj.size.bottomRight(Offset.zero), ancestor: viewportBox);

      final nodeRect = Rect.fromPoints(topLeft, bottomRight);

      final fullyVisible = nodeRect.left >= 0 &&
          nodeRect.right <= viewportSize.width &&
          nodeRect.top >= 0 &&
          nodeRect.bottom <= viewportSize.height;

      if (fullyVisible) {
        return node;
      }
    }
  }

  return isRtl ? nodes.lastOrNull : nodes.firstOrNull;
}

FocusNode? _nodeForItemIndex(BuildContext context, List<FocusNode> nodes, int index) {
  if (nodes.isEmpty) return null;

  final maxIndex = nodes.length - 1;
  final clampedIndex = index.clamp(0, maxIndex);
  final isRtl = Directionality.of(context) == TextDirection.rtl;
  final visualIndex = isRtl ? nodes.length - 1 - clampedIndex : clampedIndex;

  return nodes[visualIndex];
}

List<FocusNode> _nodesInRow(FocusNode parentNode) {
  return parentNode.descendants.where((n) => n.canRequestFocus && n.context != null).toList()
    ..sort((a, b) => a.rect.center.dx.compareTo(b.rect.center.dx));
}

class RailFocusNode extends FocusNode {
  bool get isCinematic => context?.findAncestorStateOfType<_HorizontalListState>()?.widget.cinematicShelf ?? false;
}

void railAwareRequestFocus(
  FocusNode node, {
  ScrollPositionAlignmentPolicy? alignmentPolicy,
  double? alignment,
  Duration? duration,
  Curve? curve,
}) {
  if (node is RailFocusNode || node.ancestors.any((n) => n is RailFocusNode)) {
    node.requestFocus();
    return;
  }
  FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
    node,
    alignmentPolicy: alignmentPolicy,
    alignment: alignment,
    duration: duration,
    curve: curve,
  );
}

class HorizontalRailFocus extends WidgetOrderTraversalPolicy {
  final FocusNode parentNode;
  final void Function(FocusNode node, {int? intervalMillis}) onFocused;
  final ScrollController scrollController;
  final double firstItemWidth;
  static DateTime? _lastMoveTime;
  static TraversalDirection? _lastDirection;

  HorizontalRailFocus({
    required this.parentNode,
    required this.onFocused,
    required this.scrollController,
    required this.firstItemWidth,
  }) : super(requestFocusCallback: railAwareRequestFocus);

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final isRtl = Directionality.of(currentNode.context!) == TextDirection.rtl;
    final towardsSidebar = isRtl ? TraversalDirection.right : TraversalDirection.left;
    final rowNodes = _nodesInRow(parentNode);
    final index = rowNodes.indexOf(currentNode);
    if (index == -1) return false;

    if (direction == TraversalDirection.left) {
      if (index == 0) {
        if (direction == towardsSidebar &&
            scrollController.hasClients &&
            scrollController.offset > firstItemWidth * 0.5) {
          if (scrollController.hasClients) scrollController.jumpTo(0);
          return true;
        }

        if (direction == towardsSidebar) {
          if (NavigationBody.focusNavigationFrom(currentNode)) return true;
          lastMainFocus = currentNode;
          if (navBarNode.canRequestFocus && navBarNode.context?.mounted == true) {
            navBarNode.requestFocus();
            return true;
          }
        }
        return false;
      }

      final target = rowNodes[index - 1];
      final now = DateTime.now();
      final interval = _lastMoveTime == null || _lastDirection != TraversalDirection.left
          ? null
          : now.difference(_lastMoveTime!).inMilliseconds;
      _lastMoveTime = now;
      _lastDirection = TraversalDirection.left;

      target.requestFocus();
      onFocused(target, intervalMillis: interval);
      return true;
    }

    if (direction == TraversalDirection.right) {
      if (index < rowNodes.length - 1) {
        final target = rowNodes[index + 1];
        final now = DateTime.now();
        final interval = _lastMoveTime == null || _lastDirection != TraversalDirection.right
            ? null
            : now.difference(_lastMoveTime!).inMilliseconds;
        _lastMoveTime = now;
        _lastDirection = TraversalDirection.right;

        target.requestFocus();
        onFocused(target, intervalMillis: interval);
      } else if (direction == towardsSidebar) {
        if (NavigationBody.focusNavigationFrom(currentNode)) return true;
          lastMainFocus = currentNode;
        if (navBarNode.canRequestFocus && navBarNode.context?.mounted == true) {
          navBarNode.requestFocus();
          return true;
        }
      }
      return true;
    }

    parentNode.requestFocus();
    return super.inDirection(currentNode, direction);
  }
}
