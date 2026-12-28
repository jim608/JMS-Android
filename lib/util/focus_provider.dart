import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:jms/screens/shared/flat_button.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/widgets/navigation_scaffold/components/navigation_body.dart';

final acceptKeys = {
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.accept,
  LogicalKeyboardKey.select,
  LogicalKeyboardKey.gameButtonA,
  LogicalKeyboardKey.space,
};

class FocusProvider extends InheritedWidget {
  final bool hasFocus;
  final bool autoFocus;
  final bool revealChild;

  const FocusProvider({
    super.key,
    this.hasFocus = false,
    this.revealChild = false,
    this.autoFocus = false,
    required super.child,
  });

  static BuildContext revealTargetOf(BuildContext context) {
    final scope = context.getElementForInheritedWidgetOfExactType<FocusProvider>();
    return scope != null && (scope.widget as FocusProvider).revealChild ? scope : context;
  }

  static bool of(BuildContext context) {
    final widget = context.dependOnInheritedWidgetOfExactType<FocusProvider>();
    return widget?.hasFocus ?? false;
  }

  static bool canAutoFocus(BuildContext context) =>
      TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);

  static bool autoFocusOf(BuildContext context) {
    final widget = context.dependOnInheritedWidgetOfExactType<FocusProvider>();
    return widget?.autoFocus ?? false;
  }

  @override
  bool updateShouldNotify(FocusProvider oldWidget) {
    return oldWidget.hasFocus != hasFocus;
  }
}

class FocusButton extends StatefulWidget {
  final Widget? child;
  final bool autoFocus;
  final FocusNode? focusNode;
  final List<Widget> focusedOverlays;
  final List<Widget> overlays;
  final Function(bool value)? onHover;
  final Function()? onTap;
  final Function()? onLongPress;
  final Function(TapDownDetails)? onSecondaryTapDown;
  final bool darkOverlay;
  final bool visualizeFocus;
  final bool forceFocusOutline;
  final Color? focusBorderColor;
  final Function(bool focus)? onFocusChanged;
  final BorderRadiusGeometry? borderRadius;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;

  const FocusButton({
    this.child,
    this.autoFocus = false,
    this.focusNode,
    this.focusedOverlays = const [],
    this.overlays = const [],
    this.onHover,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.darkOverlay = true,
    this.visualizeFocus = true,
    this.forceFocusOutline = false,
    this.focusBorderColor,
    this.onFocusChanged,
    this.borderRadius,
    this.onKeyEvent,
    super.key,
  });

  @override
  State<FocusButton> createState() => FocusButtonState();
}

class FocusButtonState extends State<FocusButton> {
  late FocusNode focusNode = widget.focusNode ?? FocusNode();
  final _feedback = ValueNotifier((hovered: false, focused: false, pressed: false));
  Timer? _longPressTimer;
  bool _longPressTriggered = false;
  LogicalKeyboardKey? _activeAcceptKey;

  static const Duration _kLongPressTimeout = Duration(milliseconds: 500);

  // Focus and a stationary pointer can belong to different cards.
  void _syncFeedback({bool? hovered}) {
    _feedback.value = (
      hovered: hovered ?? _feedback.value.hovered,
      focused: focusNode.hasFocus,
      pressed: _activeAcceptKey != null,
    );
  }

  void _hover(bool value) {
    _syncFeedback(hovered: value);
    widget.onHover?.call(value);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!node.hasFocus) return KeyEventResult.ignored;

    if (widget.onKeyEvent != null) {
      final result = widget.onKeyEvent!(node, event);
      if (result != KeyEventResult.ignored) return result;
    }

    if (acceptKeys.contains(event.logicalKey)) {
      if (event is KeyDownEvent) {
        if (_activeAcceptKey != null) return KeyEventResult.handled;
        _activeAcceptKey = event.logicalKey;
        _syncFeedback();
        if (widget.onLongPress != null) _startLongPressTimer();
      } else if (event is KeyUpEvent) {
        if (_activeAcceptKey == event.logicalKey) {
          final shouldTap = !_longPressTriggered;
          _resetKeyState();
          _syncFeedback();
          if (shouldTap) widget.onTap?.call();
        }
      }
      // Consume repeats and releases too: parent/player shortcuts must not
      // activate a second action for the same physical press.
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _startLongPressTimer() {
    _longPressTriggered = false;
    _longPressTimer?.cancel();
    _longPressTimer = Timer(_kLongPressTimeout, () {
      if (!mounted || !focusNode.hasFocus) return;
      _longPressTriggered = true;
      widget.onLongPress?.call();
    });
  }

  void _cancelLongPressTimer() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
  }

  void _resetKeyState() {
    _cancelLongPressTimer();
    _activeAcceptKey = null;
    _longPressTriggered = false;
  }

  @override
  void dispose() {
    _resetKeyState();
    _feedback.dispose();
    if (lastMainFocus == focusNode) {
      lastMainFocus = null;
    }
    if (widget.focusNode == null) {
      focusNode.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoFocus && !focusNode.hasFocus && FocusProvider.canAutoFocus(context)) {
        focusNode.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null && widget.onLongPress == null && widget.onSecondaryTapDown == null) {
      return widget.child ?? const SizedBox.shrink();
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => _hover(true),
      onExit: (_) => _hover(false),
      child: Focus(
        focusNode: focusNode,
        autofocus: widget.autoFocus && FocusProvider.canAutoFocus(context),
        canRequestFocus: widget.onTap != null || widget.onLongPress != null || widget.onSecondaryTapDown != null,
        skipTraversal: widget.onTap == null && widget.onLongPress == null && widget.onSecondaryTapDown != null,
        onFocusChange: (value) {
          if (!value) _resetKeyState();
          widget.onFocusChanged?.call(value);
          if (value) {
            lastMainFocus = focusNode;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (mounted && focusNode.hasFocus) {
                final duration = InterfaceMotion.of(context, quick: true);
                // A grid tile can include a caption below its focusable artwork.
                final target = FocusProvider.revealTargetOf(context);
                await Scrollable.ensureVisible(
                  target,
                  duration: duration,
                  alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                );
                if (!mounted || !target.mounted || !focusNode.hasFocus) return;
                // The complementary policy reveals earlier cards. Both leave
                // already visible controls at their existing scroll position.
                await Scrollable.ensureVisible(
                  target,
                  duration: duration,
                  alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
                );
              }
            });
          }
          _syncFeedback();
        },
        onKeyEvent: _handleKey,
        child: ExcludeFocus(
          child: ValueListenableBuilder(
            valueListenable: _feedback,
            builder: (context, state, child) {
              final focused = widget.forceFocusOutline || state.focused;
              final hasFocus = focused || state.hovered;
              final duration = InterfaceMotion.of(context, quick: true);
              final tint = state.pressed ? .20 : (hasFocus ? .10 : 0.0);
              return AnimatedContainer(
                // D-pad navigation needs a ring on the first frame.
                duration: focused && !state.pressed ? Duration.zero : duration,
                curve: Curves.easeOutCubic,
                clipBehavior: Clip.hardEdge,
                decoration: BoxDecoration(
                  borderRadius: widget.borderRadius ?? JmsTheme.smallShape.borderRadius,
                  boxShadow: hasFocus && widget.focusBorderColor != null && widget.visualizeFocus
                      ? [BoxShadow(color: Theme.of(context).colorScheme.primary, spreadRadius: 2)]
                      : null,
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: widget.borderRadius ?? JmsTheme.smallShape.borderRadius,
                  color: widget.darkOverlay && widget.visualizeFocus
                      ? Theme.of(context).colorScheme.primaryFixedDim.withValues(alpha: tint)
                      : null,
                  border: widget.visualizeFocus
                      ? Border.all(
                          width: focused ? 3.5 : 2,
                          color: (widget.focusBorderColor ?? Theme.of(context).colorScheme.primary).withValues(
                            alpha: hasFocus ? 1 : 0.0,
                          ),
                        )
                      : null,
                ),
                child: FlatButton(
                  onTap: widget.onTap,
                  onSecondaryTapDown: widget.onSecondaryTapDown,
                  onLongPress: widget.onLongPress,
                  child: widget.child,
                  overlays: [
                    if (widget.overlays.isNotEmpty) ...widget.overlays,
                    if (widget.focusedOverlays.isNotEmpty)
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: !hasFocus,
                          child: AnimatedOpacity(
                            opacity: hasFocus ? 1 : 0,
                            duration: duration,
                            curve: Curves.easeOutCubic,
                            child: Stack(children: widget.focusedOverlays),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
