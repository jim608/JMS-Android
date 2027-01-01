import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:jms/util/input_handler.dart';
import 'package:jms/util/input_detector.dart';

/// Keeps controller navigation separate from the user's playback hotkeys.
///
/// Hidden controls wake before activation, except for a visible prompt.
/// Dialog routes retain their own focus scopes for the invoking control.
class PlayerControllerNavigation extends StatefulWidget {
  const PlayerControllerNavigation({
    required this.enabled,
    required this.controlsVisible,
    required this.primaryControl,
    required this.showControls,
    required this.hideControls,
    required this.exitPlayer,
    required this.child,
    this.dismissOverlay,
    super.key,
  });

  final bool enabled;
  final bool controlsVisible;
  final FocusNode primaryControl;
  final VoidCallback showControls;
  final VoidCallback hideControls;
  final VoidCallback exitPlayer;
  final bool Function()? dismissOverlay;
  final Widget child;

  /// Attach only to the enabled action of a prompt outside the fading controls.
  static FocusNode? promptFocusNodeOf(BuildContext context) =>
      context.findAncestorStateOfType<_PlayerControllerNavigationState>()?._promptFocusNode();

  @override
  State<PlayerControllerNavigation> createState() => _PlayerControllerNavigationState();
}

class _PlayerControllerNavigationState extends State<PlayerControllerNavigation> {
  final _focus = FocusNode(debugLabel: 'Player controller');
  final _prompt = FocusNode(debugLabel: 'Player prompt');
  LogicalKeyboardKey? _acceptKey;
  FocusNode? _acceptTarget;
  static final _navigationKeys = {
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.gameButtonA,
    LogicalKeyboardKey.gameButtonB,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.goBack,
    LogicalKeyboardKey.browserBack,
  };

  // Input mode changes synchronously before the next widget rebuild. The first
  // controller event must not also run a saved seek/volume shortcut.
  bool get _enabledNow => InputDetector.activeControllerMode ?? widget.enabled;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    if (widget.enabled) _focusPrimaryControl();
  }

  @override
  void didUpdateWidget(PlayerControllerNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _clearAccept();
    if (widget.enabled && (!oldWidget.enabled || (!oldWidget.controlsVisible && widget.controlsVisible))) {
      _focusPrimaryControl();
    }
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) _clearAccept();
  }

  void _clearAccept() {
    _acceptKey = null;
    _acceptTarget = null;
  }

  bool get _promptAvailable => _prompt.parent != null && _prompt.canRequestFocus;

  FocusNode? _promptFocusNode() {
    if (!widget.enabled) return null;
    // Offer focus once on attachment. Rebuilds must respect subsequent D-pad
    // navigation, including moving back to play while the prompt is visible.
    if (_prompt.parent == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_enabledNow || !_promptAvailable || ModalRoute.isCurrentOf(context) == false) return;
        final current = FocusManager.instance.primaryFocus;
        if (widget.primaryControl.hasPrimaryFocus ||
            (!widget.controlsVisible && _focus.hasFocus && current?.skipTraversal == true)) {
          _clearAccept();
          _prompt.requestFocus();
        }
      });
    }
    return _prompt;
  }

  void _focusPrimaryControl() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.enabled || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      if (_promptAvailable) {
        _prompt.requestFocus();
      } else if (widget.controlsVisible && widget.primaryControl.canRequestFocus) {
        widget.primaryControl.requestFocus();
      } else {
        _focus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _prompt.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_enabledNow || !(ModalRoute.of(context)?.isCurrent ?? true)) {
      _clearAccept();
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final direction = switch (key) {
      LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
      LogicalKeyboardKey.arrowRight => TraversalDirection.right,
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      LogicalKeyboardKey.arrowDown => TraversalDirection.down,
      _ => null,
    };
    final accept =
        key == LogicalKeyboardKey.gameButtonA || key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter;
    final back = key == LogicalKeyboardKey.gameButtonB ||
        key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack;
    if (direction == null && !accept && !back) return KeyEventResult.ignored;
    if (direction != null && (event is KeyDownEvent || event is KeyRepeatEvent)) {
      if (!widget.controlsVisible) {
        widget.showControls();
        _focusPrimaryControl();
      } else {
        FocusManager.instance.primaryFocus?.focusInDirection(direction);
      }
    } else if (accept && event is KeyDownEvent) {
      _acceptKey = key;
      _acceptTarget = FocusManager.instance.primaryFocus;
    } else if (accept && event is KeyUpEvent) {
      final paired = _acceptKey == key && identical(_acceptTarget, FocusManager.instance.primaryFocus);
      _clearAccept();
      // A dialog may handle the press and close before its release reaches the
      // restored player control. Only activate a press that began here, on the
      // same focused control, and survived without a focus/route change.
      if (!paired) return KeyEventResult.handled;
      if (!widget.controlsVisible && !_prompt.hasPrimaryFocus) {
        widget.showControls();
        _focusPrimaryControl();
      } else {
        final target = FocusManager.instance.primaryFocus?.context;
        if (target != null) Actions.maybeInvoke(target, const ActivateIntent());
      }
    } else if (back && event is KeyDownEvent) {
      _clearAccept();
      if (widget.dismissOverlay?.call() ?? false) {
        return KeyEventResult.handled;
      } else if (widget.controlsVisible) {
        widget.hideControls();
        // Keep a focus target in the player for when the prompt disappears
        // and the hidden play button can no longer receive focus.
        _focus.requestFocus();
        if (_promptAvailable) _focusPrimaryControl();
      } else {
        widget.exitPlayer();
      }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final content = Focus(
      focusNode: _focus,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: widget.child,
      ),
    );
    return PlayerShortcutBoundary(keys: _navigationKeys, isEnabled: () => _enabledNow, child: content);
  }
}
