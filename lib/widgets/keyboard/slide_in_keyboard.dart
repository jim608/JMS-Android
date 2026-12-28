import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/screens/shared/animated_fade_size.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/keyboard/alpha_numeric_keyboard.dart';

ValueNotifier<bool> isKeyboardOpen = ValueNotifier<bool>(false);

const double keyboardWidthFactor = 0.25;

class CustomKeyboardWrapper extends StatelessWidget {
  final Widget child;
  const CustomKeyboardWrapper({
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surface,
      child: ValueListenableBuilder(
        valueListenable: isKeyboardOpen,
        builder: (context, value, _) {
          return AnimatedFractionallySizedBox(
            duration: InterfaceMotion.of(context),
            curve: Curves.easeInOutCubic,
            widthFactor: value ? 1.0 - keyboardWidthFactor : 1.0,
            heightFactor: 1.0,
            alignment: Alignment.centerRight,
            child: child,
          );
        },
      ),
    );
  }
}

Future<T?> openKeyboard<T>(
  BuildContext context,
  TextEditingController controller, {
  TextInputType? inputType,
  TextInputAction? inputAction,
  FutureOr<List<String>> Function(String query)? searchQuery,
  VoidCallback? onChanged,
}) async {
  isKeyboardOpen.value = true;
  await showGeneralDialog(
    context: context,
    transitionDuration: InterfaceMotion.of(context),
    barrierDismissible: true,
    barrierColor: Colors.transparent,
    barrierLabel: 'Custom keyboard',
    useRootNavigator: true,
    fullscreenDialog: true,
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      return SlideTransition(
        // The route spans the viewport, but only the keyboard width moves.
        position: Tween(begin: const Offset(-keyboardWidthFactor, 0), end: Offset.zero).animate(
          animation.drive(CurveTween(curve: Curves.easeInOutCubic)),
        ),
        child: child,
      );
    },
    pageBuilder: (context, animation1, animation2) {
      return Align(
        alignment: Alignment.centerLeft,
        child: _SlideInKeyboard(
          controller: controller,
          onChanged: onChanged ?? () {},
          onClose: () {
            context.router.pop();
            isKeyboardOpen.value = false;
            return null;
          },
          inputType: inputType,
          inputAction: inputAction,
          searchQuery: searchQuery,
        ),
      );
    },
  );
  isKeyboardOpen.value = false;
  return null;
}

class _SlideInKeyboard extends StatefulWidget {
  final TextEditingController controller;
  final Function() onChanged;
  final Function() onClose;
  final TextInputType? inputType;
  final TextInputAction? inputAction;
  final FutureOr<List<String>> Function(String query)? searchQuery;
  const _SlideInKeyboard({
    required this.controller,
    required this.onChanged,
    required this.onClose,
    this.inputType,
    this.inputAction,
    this.searchQuery,
  });

  @override
  State<_SlideInKeyboard> createState() => __SlideInKeyboardState();
}

class __SlideInKeyboardState extends State<_SlideInKeyboard> {
  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width * keyboardWidthFactor;
    return FractionallySizedBox(
      widthFactor: keyboardWidthFactor,
      heightFactor: 1.0,
      child: Padding(
        padding: padding.copyWith(left: (padding.left - width).clamp(0, padding.left)),
        child: Container(
          height: double.infinity,
          color: Theme.of(context).colorScheme.surface,
          child: _CustomKeyboardView(
            controller: widget.controller,
            onChanged: widget.onChanged,
            onClose: widget.onClose,
            keyboardType: widget.inputType,
            keyboardActionType: widget.inputAction,
            searchQuery: widget.searchQuery,
          ),
        ),
      ),
    );
  }
}

class _CustomKeyboardView extends StatefulWidget {
  final TextEditingController controller;
  final TextInputAction? keyboardActionType;
  final TextInputType? keyboardType;

  final VoidCallback onChanged;
  final VoidCallback onClose;
  final FutureOr<List<String>> Function(String query)? searchQuery;

  const _CustomKeyboardView({
    required this.controller,
    required this.onChanged,
    required this.onClose,
    this.keyboardActionType,
    this.keyboardType,
    this.searchQuery,
  });

  @override
  State<_CustomKeyboardView> createState() => _CustomKeyboardViewState();
}

class _CustomKeyboardViewState extends State<_CustomKeyboardView> {
  final FocusScopeNode scope = FocusScopeNode();

  final searchQueryResults = ValueNotifier<List<String>>(const []);
  int _searchRevision = 0;

  final FocusNode internalTextField = FocusNode();
  final FocusNode keyboardOpenFocusNode = FocusNode();

  Timer? _debounce;
  String? _lastTerm;

  void _updateSuggestions() {
    final search = widget.searchQuery;
    if (search == null) return;
    final input = widget.controller.value;
    final text = input.composing.isCollapsed ? input.text.trim() : '';
    if (_lastTerm == text) return;
    _lastTerm = text;
    final revision = ++_searchRevision;
    _debounce?.cancel();
    searchQueryResults.value = const [];
    if (text.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 180), () async {
      if (!mounted || revision != _searchRevision || ModalRoute.isCurrentOf(context) == false) return;
      try {
        final values = await search(text);
        if (mounted && revision == _searchRevision) searchQueryResults.value = values;
      } catch (_) {
        // Suggestions are optional. Keep the keyboard and manual submission usable.
        if (mounted && revision == _searchRevision) _lastTerm = null;
      }
    });
  }

  void _replaceInput(String value) {
    widget.controller.text = value;
    widget.onChanged();
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_updateSuggestions);
    _updateSuggestions();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_updateSuggestions);
    scope.dispose();
    internalTextField.dispose();
    keyboardOpenFocusNode.dispose();
    searchQueryResults.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!scope.hasFocus) {
      scope.requestFocus();
    }
    return FocusScope(
      node: scope,
      autofocus: true,
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Row(
              children: [
                Expanded(
                  child: ExcludeFocusTraversal(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: TextField(
                          focusNode: internalTextField,
                          controller: widget.controller,
                          showCursor: true,
                          keyboardType: widget.keyboardType,
                          textInputAction: widget.keyboardActionType,
                          obscureText: widget.keyboardType == TextInputType.visiblePassword,
                          onChanged: (_) => widget.onChanged(),
                          onSubmitted: (_) {
                            internalTextField.unfocus();
                            keyboardOpenFocusNode.requestFocus();
                            widget.onChanged();
                            _updateSuggestions();
                          },
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  focusNode: keyboardOpenFocusNode,
                  onPressed: () => internalTextField.requestFocus(),
                  tooltip: context.localized.openImeKeyboard,
                  icon: const Icon(
                    IconsaxPlusBold.keyboard_open,
                  ),
                )
              ],
            ),
            if (widget.searchQuery != null)
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: searchQueryResults,
                  builder: (context, values, child) => _SearchResults(
                    results: values,
                    query: widget.controller.text,
                    onTap: (value) {
                      widget.controller.text = value;
                      widget.onClose();
                    },
                  ),
                ),
              ),
            Flexible(
              flex: 2,
              child: AlphaNumericKeyboard(
                onCharacter: (value) => _replaceInput(widget.controller.text + value),
                keyboardType: widget.keyboardType ?? TextInputType.name,
                keyboardActionType: widget.keyboardActionType ?? TextInputAction.done,
                onBackspace: () {
                  final text = widget.controller.text;
                  if (text.isNotEmpty) {
                    _replaceInput(text.characters.skipLast(1).toString());
                  }
                },
                onClear: () => _replaceInput(''),
                onDone: widget.onClose,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchResults extends StatelessWidget {
  final List<String> results;
  final String query;
  final Function(String value) onTap;
  const _SearchResults({
    required this.results,
    required this.query,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedFadeSize(
      alignment: Alignment.topCenter,
      child: results.isNotEmpty && query.isNotEmpty
          ? SingleChildScrollView(
              primary: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  ...results.map(
                    (result) => FocusButton(
                      onTap: () => onTap(result),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Row(
                            mainAxisSize: MainAxisSize.max,
                            spacing: 8,
                            children: [
                              const Icon(IconsaxPlusLinear.arrow_right),
                              Flexible(
                                child: Text(
                                  result,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          : Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 8,
                children: [
                  const Icon(IconsaxPlusLinear.search_status_1),
                  Flexible(
                    child: Text(
                      context.localized.noResults,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
