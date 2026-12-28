import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/jms_smooth_scroll.dart';

class HideOnScroll extends ConsumerStatefulWidget {
  final Widget? child;
  final ScrollController? controller;
  final double height;
  final Widget? Function(bool visible)? visibleBuilder;
  final Duration duration;
  final bool canHide;
  final bool forceHide;

  // NEW: The distance in pixels the user must scroll before the state changes
  final double scrollThreshold;

  const HideOnScroll({
    this.child,
    this.controller,
    this.height = kBottomNavigationBarHeight,
    this.visibleBuilder,
    this.duration = const Duration(milliseconds: 200),
    this.canHide = true,
    this.forceHide = false,
    this.scrollThreshold = 50.0, // Defaults to 50 pixels of travel
    super.key,
  }) : assert(child != null || visibleBuilder != null);

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _HideOnScrollState();
}

class _HideOnScrollState extends ConsumerState<HideOnScroll> {
  late ScrollController scrollController = widget.controller ?? JmsSmoothScrollController();
  bool isVisible = true;

  double _lastOffset = 0.0;
  double _accumulatedDelta = 0.0;
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    scrollController.removeListener(_onScroll);
    if (widget.controller == null) {
      scrollController.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant HideOnScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      scrollController.removeListener(_onScroll);
      if (oldWidget.controller == null) scrollController.dispose();
      _accumulatedDelta = 0;
      _isInitialized = false;
      isVisible = true;
      scrollController = widget.controller ?? JmsSmoothScrollController();
      scrollController.addListener(_onScroll);
    }
  }

  void _onScroll() {
    if (scrollController.positions.length != 1) return;

    if (!_isInitialized) {
      _lastOffset = scrollController.position.pixels;
      _isInitialized = true;
    }

    if (!widget.canHide) {
      if (!isVisible) {
        setState(() => isVisible = true);
      }
      return;
    }

    final position = scrollController.position;
    final currentOffset = position.pixels;
    final delta = currentOffset - _lastOffset;
    _lastOffset = currentOffset;

    if ((delta > 0 && _accumulatedDelta < 0) || (delta < 0 && _accumulatedDelta > 0)) {
      _accumulatedDelta = 0;
    }

    _accumulatedDelta += delta;

    bool newVisible = isVisible;

    if (position.atEdge && position.pixels >= position.maxScrollExtent) {
      // Always show when scrolled to absolute bottom
      newVisible = true;
    } else if (position.atEdge && position.pixels <= position.minScrollExtent) {
      // Always show when at absolute top
      newVisible = true;
    } else {
      if (_accumulatedDelta > widget.scrollThreshold) {
        newVisible = false;
      } else if (_accumulatedDelta < -widget.scrollThreshold) {
        newVisible = true;
      }
    }

    if (newVisible != isVisible) {
      setState(() => isVisible = newVisible);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.visibleBuilder != null) {
      return widget.visibleBuilder!(isVisible) ?? const SizedBox();
    }

    if (widget.child == null) return const SizedBox();

    if (AdaptiveLayout.viewSizeOf(context) == ViewSize.desktop) {
      return widget.child!;
    }

    final hidden = widget.forceHide || (!isVisible && widget.canHide);
    return ClipRect(
      child: AnimatedAlign(
        alignment: Alignment.topCenter,
        heightFactor: hidden ? 0 : 1,
        duration: InterfaceMotion.resolve(context, widget.duration),
        curve: InterfaceMotion.curve,
        child: ExcludeFocus(
          excluding: hidden,
          child: IgnorePointer(ignoring: hidden, child: Wrap(children: [widget.child!])),
        ),
      ),
    );
  }
}
