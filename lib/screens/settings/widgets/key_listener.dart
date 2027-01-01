import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/settings/key_combinations.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/ensure_visible.dart';

// Only use for actively checking if a shortcut is being changed
bool changingShortCut = false;

class KeyCombinationWidget extends StatelessWidget {
  final String label;
  final KeyCombination? currentKey;
  final KeyCombination defaultKey;
  final Function(KeyCombination value) onChanged;

  const KeyCombinationWidget({
    required this.label,
    required this.currentKey,
    required this.defaultKey,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final comboKey = currentKey ?? defaultKey;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 6,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleMedium),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            KeyListenerWidget(
              currentKey: comboKey,
              onChanged: (value) => onChanged(comboKey.setKeys(value?.key, modifier: value?.modifier)),
            ),
            if (comboKey.key != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  const Opacity(opacity: 0.6, child: Text("alt")),
                  Flexible(
                    child: KeyListenerWidget(
                      currentKey: comboKey.altSet,
                      onChanged: (value) =>
                          onChanged(comboKey.setKeys(value?.key, modifier: value?.modifier, alt: true)),
                    ),
                  ),
                ],
              ),
            IconButton(
              tooltip: context.localized.defaultLabel,
              onPressed: currentKey == defaultKey || currentKey == null ? null : () => onChanged(defaultKey),
              iconSize: 24,
              icon: const Icon(IconsaxPlusBold.broom),
            ),
          ],
        ),
      ],
    );
  }
}

class KeyListenerWidget extends ConsumerStatefulWidget {
  final KeyCombination? currentKey;
  final Function(KeyCombination? value) onChanged;

  KeyListenerWidget({
    required this.currentKey,
    required this.onChanged,
    super.key,
  });

  @override
  KeyListenerWidgetState createState() => KeyListenerWidgetState();
}

class KeyListenerWidgetState extends ConsumerState<KeyListenerWidget> {
  final focusNode = FocusNode();
  final buttonFocus = FocusNode();
  bool _isListening = false;
  bool _showClearButton = false;
  LogicalKeyboardKey? _pressedKey;
  LogicalKeyboardKey? _pressedModifier;

  bool _isFocused = false;

  void setIsListening(bool value) {
    changingShortCut = value;
    _isListening = value;
    if (value) {
      focusNode.requestFocus();
    }
  }

  @override
  void dispose() {
    if (_isListening) changingShortCut = false;
    focusNode.dispose();
    buttonFocus.dispose();
    super.dispose();
  }

  void _startListening() {
    if (changingShortCut) return;
    setState(() {
      setIsListening(true);
      _pressedKey = null;
      _pressedModifier = null;
    });
  }

  void _stopListening() {
    setState(() {
      setIsListening(false);
      if (_pressedKey != null) {
        final newKeyComb = KeyCombination(
          key: _pressedKey!,
          modifier: _pressedModifier,
        );
        widget.onChanged(newKeyComb);
      }
      _pressedKey = null;
      _pressedModifier = null;
      buttonFocus.requestFocus();
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final videoHotKeys = ref.read(videoPlayerSettingsProvider.select((value) => value.currentShortcuts)).values;
    final clientHotKeys = ref.read(clientSettingsProvider.select((value) => value.currentShortcuts)).values;
    final activeHotKeys = [...videoHotKeys, ...clientHotKeys].toList();

    if (_isListening) {
      node.requestFocus();
      setState(() {
        if (event is KeyDownEvent) {
          if (KeyCombination.modifierKeys.contains(event.logicalKey)) {
            _pressedModifier = event.logicalKey;
          } else {
            final currentHotKey = KeyCombination(key: event.logicalKey, modifier: _pressedModifier);
            bool isExistingHotkey = activeHotKeys.any((element) {
              return element.containsSameSet(currentHotKey) && currentHotKey != widget.currentKey;
            });

            if (!isExistingHotkey) {
              _pressedKey = event.logicalKey;
              _stopListening();
            } else {
              if (context.mounted) {
                JmsSnack.show(context.localized.shortCutAlreadyAssigned(currentHotKey.label), context: context);
              }
              _stopListening();
            }
          }
        } else if (event is KeyUpEvent) {
          if (KeyCombination.modifierKeys.contains(event.logicalKey) && _pressedModifier == event.logicalKey) {
            _pressedModifier = null;
          } else if (_pressedKey == event.logicalKey) {
            _pressedKey = null;
          }
        }
      });
      return KeyEventResult.handled;
    } else {
      _pressedKey = null;
      _pressedModifier = null;
      return KeyEventResult.ignored;
    }
  }

  void showClearButton(bool value) {
    setState(() {
      _showClearButton = value;
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentModifier = _pressedModifier ?? (widget.currentKey?.modifier);
    final currentKey = _pressedKey ?? widget.currentKey?.key;
    final currentHotKey = currentKey == null ? null : KeyCombination(key: currentKey, modifier: currentModifier);
    return Focus(
      focusNode: focusNode,
      onKeyEvent: _handleKeyEvent,
      onFocusChange: (value) {
        if (!mounted) return;
        setState(() {
          _isFocused = value;
          if (!value && _isListening) {
            setIsListening(false);
            _pressedKey = null;
            _pressedModifier = null;
          }
        });
        if (value) {
          context.ensureVisible();
        }
      },
      child: MouseRegion(
        onEnter: (event) => showClearButton(true),
        onExit: (event) => showClearButton(false),
        child: ClipRRect(
          borderRadius: JmsTheme.smallShape.borderRadius,
          child: InkWell(
            focusNode: buttonFocus,
            canRequestFocus: false,
            onTap: _isListening ? _stopListening : _startListening,
            onSecondaryTap: () {
              setState(() {
                setIsListening(false);
                widget.onChanged(null);
              });
            },
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: JmsTheme.smallShape.borderRadius,
                border: BoxBorder.all(
                  width: 2.0,
                  strokeAlign: BorderSide.strokeAlignInside,
                  color: Theme.of(context).colorScheme.onPrimaryContainer.withValues(alpha: _isFocused ? 1.0 : 0.0),
                ),
              ),
              child: InterfaceMotion.resize(
                duration: InterfaceMotion.of(context, quick: true),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          if (_showClearButton && currentHotKey != null)
                            GestureDetector(
                              onTap: () {
                                setIsListening(false);
                                widget.onChanged(null);
                              },
                              child: const Icon(
                                IconsaxPlusLinear.trash,
                                size: 17,
                              ),
                            ),
                          Flexible(
                            child: Text(
                              currentHotKey?.label ?? "+",
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_isListening)
                      const Positioned.fill(
                        child: Opacity(
                          opacity: 0.25,
                          child: LinearProgressIndicator(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
