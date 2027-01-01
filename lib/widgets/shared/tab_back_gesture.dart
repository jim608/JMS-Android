import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:jms/util/back_gesture_arbiter.dart';
import 'package:jms/util/frontmost_route.dart';

/// Keep the menu mounted for scroll restoration and the predictive back preview.
/// Only the current layer can receive events, focus or accessibility actions.
class SinglePaneTabs extends StatelessWidget {
  const SinglePaneTabs({
    required this.showDetail,
    required this.onBack,
    required this.menu,
    required this.detail,
    super.key,
  });

  final bool showDetail;
  final VoidCallback onBack;
  final Widget menu;
  final Widget detail;

  Widget _layer({required bool active, required Widget child}) => IgnorePointer(
    ignoring: !active,
    child: ExcludeFocus(
      excluding: !active,
      child: ExcludeSemantics(excluding: !active, child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        _layer(active: !showDetail, child: menu),
        _layer(
          active: showDetail,
          child: TabBackGesture(enabled: showDetail, onBack: onBack, child: detail),
        ),
      ],
    );
  }
}

class TabBackGesture extends StatefulWidget {
  final bool enabled;
  final VoidCallback onBack;
  final Widget child;
  const TabBackGesture({
    required this.enabled,
    required this.onBack,
    required this.child,
    super.key,
  });

  @override
  State<TabBackGesture> createState() => _TabBackGestureState();
}

class _TabBackGestureState extends State<TabBackGesture>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, BackGestureProgressState {
  SwipeEdge _edge = SwipeEdge.left;
  double? _commitStart;

  @override
  bool get canHandleBackGesture => widget.enabled && isFrontmostRoute(context);

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final accepts = super.handleStartBackGesture(backEvent);
    if (accepts) _edge = backEvent.swipeEdge;
    return accepts;
  }

  @override
  void handleCommitBackGesture() {
    _commitStart = backProgress.value;
    unawaited(
      backProgress.animateTo(1).then((_) {
        if (!mounted) return;
        widget.onBack();
        _commitStart = null;
        backProgress.value = 0;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: backProgress,
      builder: (context, child) {
        final eased = Curves.easeOut.transform(backProgress.value);
        final direction = _edge == SwipeEdge.left ? 1 : -1;
        final commitStart = _commitStart;
        final opacity = commitStart == null || commitStart >= 1
            ? 1.0
            : ((1 - backProgress.value) / (1 - commitStart)).clamp(0.0, 1.0);
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(direction * eased * math.min(32, MediaQuery.sizeOf(context).width * 0.08), 0),
            child: Transform.scale(
              scale: 1 - 0.1 * eased,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(32 * eased),
                clipBehavior: eased == 0 ? Clip.none : Clip.antiAlias,
                child: child,
              ),
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}
